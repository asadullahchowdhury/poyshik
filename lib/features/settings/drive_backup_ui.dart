import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/sheet.dart';
import '../../app/theme/theme.dart';
import '../../app/theme/theme_mode_provider.dart';
import '../../core/dates/week_start_provider.dart';
import '../../core/locale/language_provider.dart';
import '../../core/money/currency.dart';
import '../../core/money/currency_provider.dart';
import '../../core/widgets/primary_button.dart';
import '../../data/backup/backup_service.dart';
import '../../data/backup/cloud_envelope.dart';
import '../../data/backup/drive_backup_scheduler.dart';
import '../../data/backup/drive_backup_service.dart';
import '../../data/backup/drive_client.dart';
import '../../data/settings_repository.dart';
import '../../l10n/app_localizations.dart';

final _date = DateFormat('d MMM y, h:mm a');

/// Applies restored preferences now rather than on next launch.
///
/// These flows take the [ProviderContainer] (from
/// `ProviderScope.containerOf(context)`) rather than a widget's ref: they
/// outlast sign-in screens and rebuilds, and a widget's ref dies with it.
Future<void> applyRestoredPreferences(ProviderContainer ref) async {
  final settings = await ref.read(settingsRepositoryProvider).getAll();
  final theme = ThemeMode.values
      .where((m) => m.name == settings[SettingKeys.themeMode])
      .firstOrNull;
  if (theme != null) ref.read(themeModeProvider.notifier).set(theme);
  final week = int.tryParse(settings[SettingKeys.weekStart] ?? '');
  if (week != null) ref.read(weekStartProvider.notifier).set(week);
  ref
      .read(currencyProvider.notifier)
      .set(currencyFor(settings[SettingKeys.currency]));
  ref
      .read(languageProvider.notifier)
      .set(AppLanguage.fromSetting(settings[SettingKeys.language]));
}

/// Asks the user to confirm replacing everything with a backup.
Future<bool> confirmRestore(BuildContext context, BackupInfo info) async {
  final l10n = AppLocalizations.of(context);
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(l10n.backupConfirmTitle),
      content: Text(
        l10n.backupConfirmBody(
          _date.format(info.createdAt),
          info.accounts,
          info.categories,
          info.transactions,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l10n.backupCancel),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          style: TextButton.styleFrom(foregroundColor: context.colors.expense),
          child: Text(l10n.backupConfirmAction),
        ),
      ],
    ),
  );
  return ok ?? false;
}

/// Restore from Google Drive: sign in if needed, pick a backup, enter its
/// password if it has one, confirm, replace. Afterwards daily backup to
/// that account is on. Returns the number of restored transactions, or
/// null if the user stopped somewhere along the way.
Future<int?> restoreFromDrive(BuildContext context) async {
  final ref = ProviderScope.containerOf(context, listen: false);
  final l10n = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final service = ref.read(driveBackupServiceProvider);

  var email = (await service.status()).email;
  if (email == null) {
    email = await ref.read(driveAuthProvider).signIn();
    if (email == null) return null;
  }
  final files = await service.list(email: email);
  if (files.isEmpty) {
    messenger.showSnackBar(SnackBar(content: Text(l10n.driveNoBackups)));
    return null;
  }
  if (!context.mounted) return null;
  final file = await showAppSheet<DriveFile>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _BackupPicker(files: files),
  );
  if (file == null || !context.mounted) return null;

  String? password;
  ({String json, BackupInfo info})? opened;
  var wrong = false;
  while (opened == null) {
    try {
      opened = await service.open(file, email: email, password: password);
    } on PasswordNeededException {
      // Asked below.
    } on WrongPasswordException {
      wrong = true;
    }
    if (opened != null) break;
    if (!context.mounted) return null;
    password = await _askPassword(context, wrong: wrong);
    if (password == null) return null;
  }
  if (!context.mounted || !await confirmRestore(context, opened.info)) {
    return null;
  }

  final restored = await ref.read(backupServiceProvider).restore(opened.json);
  await applyRestoredPreferences(ref);
  // Keep backing up to the same account, with the same password.
  final settings = ref.read(settingsRepositoryProvider);
  await settings.set(SettingKeys.driveEmail, email);
  await settings.set(SettingKeys.onboardingDone, 'true');
  if (password != null) await service.setPassword(password);
  try {
    await DriveBackupScheduler.init();
    await DriveBackupScheduler.schedule();
  } on Object {
    // The launch check schedules it next time.
  }
  ref.invalidate(driveStatusProvider);
  return restored.transactions;
}

Future<String?> _askPassword(BuildContext context, {required bool wrong}) {
  final l10n = AppLocalizations.of(context);
  final controller = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(l10n.driveEnterPassword),
      content: TextField(
        controller: controller,
        autofocus: true,
        obscureText: true,
        decoration: InputDecoration(
          labelText: l10n.drivePasswordField,
          errorText: wrong ? l10n.driveWrongPassword : null,
        ),
        onSubmitted: (v) => Navigator.of(context).pop(v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.backupCancel),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(controller.text),
          child: Text(l10n.driveOpen),
        ),
      ],
    ),
  ).whenComplete(controller.dispose);
}

class _BackupPicker extends StatelessWidget {
  const _BackupPicker({required this.files});

  final List<DriveFile> files;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.colors;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(0, 0, 0, Space.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              Space.screen,
              0,
              Space.screen,
              Space.md,
            ),
            child: Text(
              l10n.drivePickTitle,
              style: AppType.titleLarge.copyWith(color: c.ink),
            ),
          ),
          for (final f in files)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: Space.screen,
              ),
              leading: Icon(Icons.cloud_done_rounded, color: c.brand),
              title: Text(
                _date.format(f.createdAt),
                style: AppType.bodyStrong.copyWith(color: c.ink),
              ),
              subtitle: Text(
                [
                  '${(f.size / 1024).ceil()} KB',
                  if (f.encrypted) l10n.driveEncrypted,
                ].join(' · '),
                style: AppType.caption.copyWith(color: c.inkMuted),
              ),
              trailing: f.encrypted
                  ? Icon(Icons.lock_rounded, size: 18, color: c.inkMuted)
                  : null,
              onTap: () => Navigator.of(context).pop(f),
            ),
        ],
      ),
    );
  }
}

/// The Google Drive part of the Backup screen.
class DriveBackupPanel extends ConsumerWidget {
  const DriveBackupPanel({super.key, required this.run});

  /// Runs an action with the screen's busy state and error messages.
  final Future<void> Function(Future<void> Function() action) run;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final c = context.colors;
    final status = ref.watch(driveStatusProvider).value;
    // Actions below await Google's screens; this panel may be rebuilt as a
    // new widget meanwhile, so they use the app's container, not `ref`.
    final container = ProviderScope.containerOf(context, listen: false);
    final service = container.read(driveBackupServiceProvider);
    final messenger = ScaffoldMessenger.of(context);
    void say(String text) =>
        messenger.showSnackBar(SnackBar(content: Text(text)));
    void refresh() => container.invalidate(driveStatusProvider);

    Widget text(String s, {Color? color}) => Padding(
      padding: const EdgeInsets.only(bottom: Space.lg),
      child: Text(s, style: AppType.body.copyWith(color: color ?? c.inkMuted)),
    );

    Future<void> backUp() async {
      try {
        await service.backupNow(interactive: true);
        say(l10n.driveBackedUp);
      } finally {
        refresh();
      }
    }

    Future<void> turnOn() async {
      if (!await service.connect()) return;
      refresh();
      try {
        await DriveBackupScheduler.init();
        await DriveBackupScheduler.schedule();
      } on Object {
        // Retried at every launch.
      }
      await backUp();
      say(l10n.driveTurnedOn);
    }

    if (status == null) return const SizedBox(height: 48);
    final email = status.email;
    if (email == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          text(l10n.driveExplain),
          text(l10n.driveHiddenNote),
          PrimaryButton(
            label: l10n.driveTurnOn,
            icon: Icons.add_to_drive_rounded,
            tone: ButtonTone.accent,
            onPressed: () => unawaited(run(turnOn)),
          ),
        ],
      );
    }

    final last = status.lastSuccess;
    final errorAt = status.lastErrorAt;
    final error = errorAt != null && (last == null || errorAt.isAfter(last))
        ? status.lastError
        : null;
    final stale = last != null && DateTime.now().difference(last).inDays >= 3;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        text(l10n.driveAccount(email), color: c.ink),
        Row(
          children: [
            Icon(
              last == null || error != null || stale
                  ? Icons.error_outline_rounded
                  : Icons.check_circle_outline_rounded,
              size: 18,
              color: last == null || error != null || stale
                  ? c.warning
                  : c.income,
            ),
            const SizedBox(width: Space.sm),
            Expanded(
              child: Text(
                last == null
                    ? l10n.driveNever
                    : l10n.driveLast(_date.format(last)),
                style: AppType.label.copyWith(color: c.ink),
              ),
            ),
          ],
        ),
        const SizedBox(height: Space.md),
        if (error != null)
          text(switch (error) {
            DriveError.signIn => l10n.driveErrorSignIn,
            DriveError.network => l10n.driveErrorNetwork,
            DriveError.other => l10n.driveErrorOther,
          }, color: c.warning)
        else if (stale)
          text(l10n.driveStale, color: c.warning),
        PrimaryButton(
          label: error == DriveError.signIn
              ? l10n.driveSignInAgain
              : l10n.driveBackupNow,
          icon: Icons.cloud_upload_rounded,
          tone: ButtonTone.accent,
          onPressed: () =>
              unawaited(run(error == DriveError.signIn ? turnOn : backUp)),
        ),
        const SizedBox(height: Space.sm),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(
            status.encrypted ? Icons.lock_rounded : Icons.lock_open_rounded,
            color: c.inkMuted,
          ),
          title: Text(
            l10n.drivePassword,
            style: AppType.bodyStrong.copyWith(color: c.ink),
          ),
          subtitle: Text(
            status.encrypted ? l10n.drivePasswordOn : l10n.drivePasswordOff,
            style: AppType.caption.copyWith(color: c.inkMuted),
          ),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () async {
            final changed = await showAppSheet<String>(
              context: context,
              isScrollControlled: true,
              builder: (_) => _PasswordSheet(hasPassword: status.encrypted),
            );
            if (changed == null) return;
            await run(() async {
              await service.setPassword(changed);
              refresh();
              say(
                changed.isEmpty
                    ? l10n.drivePasswordRemoved
                    : l10n.drivePasswordSaved,
              );
            });
          },
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            onPressed: () async {
              final off = await showDialog<bool>(
                context: context,
                builder: (context) => AlertDialog(
                  title: Text(l10n.driveTurnOffTitle),
                  content: Text(l10n.driveTurnOffBody),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(false),
                      child: Text(l10n.backupCancel),
                    ),
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(true),
                      child: Text(l10n.driveTurnOff),
                    ),
                  ],
                ),
              );
              if (off != true) return;
              await run(() async {
                try {
                  await DriveBackupScheduler.cancel();
                } on Object {
                  // The background check does nothing once it's off.
                }
                await service.disconnect();
                refresh();
              });
            },
            child: Text(l10n.driveTurnOff),
          ),
        ),
      ],
    );
  }
}

/// Set or remove the backup password. Pops the new password, or '' to
/// remove it.
class _PasswordSheet extends StatefulWidget {
  const _PasswordSheet({required this.hasPassword});

  final bool hasPassword;

  @override
  State<_PasswordSheet> createState() => _PasswordSheetState();
}

class _PasswordSheetState extends State<_PasswordSheet> {
  final _form = GlobalKey<FormState>();
  final _password = TextEditingController();
  final _repeat = TextEditingController();

  @override
  void dispose() {
    _password.dispose();
    _repeat.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.colors;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          Space.screen,
          0,
          Space.screen,
          Space.xxl,
        ),
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l10n.drivePasswordTitle,
                style: AppType.titleLarge.copyWith(color: c.ink),
              ),
              const SizedBox(height: Space.md),
              Text(
                l10n.drivePasswordHelp,
                style: AppType.body.copyWith(color: c.inkMuted),
              ),
              const SizedBox(height: Space.xl),
              TextFormField(
                controller: _password,
                obscureText: true,
                autofocus: true,
                decoration: InputDecoration(labelText: l10n.drivePasswordField),
                validator: (v) =>
                    (v ?? '').length < 6 ? l10n.drivePasswordShort : null,
              ),
              const SizedBox(height: Space.lg),
              TextFormField(
                controller: _repeat,
                obscureText: true,
                decoration: InputDecoration(
                  labelText: l10n.drivePasswordRepeat,
                ),
                validator: (v) =>
                    v != _password.text ? l10n.drivePasswordMismatch : null,
              ),
              const SizedBox(height: Space.xl),
              PrimaryButton(
                label: l10n.drivePasswordSave,
                tone: ButtonTone.accent,
                onPressed: () {
                  if (_form.currentState!.validate()) {
                    Navigator.of(context).pop(_password.text);
                  }
                },
              ),
              if (widget.hasPassword)
                TextButton(
                  onPressed: () => Navigator.of(context).pop(''),
                  child: Text(l10n.drivePasswordRemove),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
