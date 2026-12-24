import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/theme/theme.dart';
import '../../core/platform/system_settings.dart';
import '../../l10n/app_localizations.dart';
import 'reminders.dart';

/// Whether reminders can actually arrive on this phone: notifications
/// switched off, makers that stop closed apps' alarms, the last scheduling
/// error, and a test that sends one now and one a little later. Checked
/// again when the user comes back from the phone's settings.
class ReminderHealth extends StatefulWidget {
  const ReminderHealth({super.key, required this.active});

  /// A reminder is switched on.
  final bool active;

  @override
  State<ReminderHealth> createState() => _ReminderHealthState();
}

class _ReminderHealthState extends State<ReminderHealth> {
  late final AppLifecycleListener _lifecycle;
  bool? _enabled;
  String _maker = '';
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () => unawaited(_check()));
    unawaited(_check());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    final enabled = await ReminderService.instance.notificationsEnabled();
    final maker = await SystemSettings.manufacturer();
    if (mounted) {
      setState(() {
        _enabled = enabled;
        _maker = maker;
      });
    }
  }

  bool get _strictMaker {
    final m = _maker.toLowerCase();
    return SystemSettings.strictMakers.any(m.contains);
  }

  Future<void> _test() async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _sending = true);
    final ok = await ReminderService.instance.sendTest(
      channel: l10n.notifChannel,
      now: (title: l10n.notifTestNowTitle, body: l10n.notifTestNowBody),
      later: (title: l10n.notifTestLaterTitle, body: l10n.notifTestLaterBody),
      at: DateTime.now(),
    );
    if (!mounted) return;
    setState(() => _sending = false);
    messenger.showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 8),
        content: Text(ok ? l10n.reminderTestSent : l10n.reminderDenied),
      ),
    );
    unawaited(_check());
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.colors;
    final note = AppType.caption.copyWith(color: c.inkMuted);
    final warn = AppType.caption.copyWith(color: c.expense);

    return ValueListenableBuilder<String?>(
      valueListenable: ReminderService.instance.lastError,
      builder: (context, error, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.active && _enabled == false) ...[
            const SizedBox(height: Space.sm),
            Text(l10n.reminderOff, style: warn),
            TextButton.icon(
              style: TextButton.styleFrom(padding: EdgeInsets.zero),
              onPressed: () =>
                  unawaited(SystemSettings.openNotificationSettings()),
              icon: const Icon(Icons.notifications_off_outlined, size: 18),
              label: Text(l10n.reminderOpenSettings),
            ),
          ],
          if (widget.active && _strictMaker) ...[
            const SizedBox(height: Space.sm),
            Text(l10n.reminderStrictPhone(_brand(_maker)), style: note),
            Wrap(
              spacing: Space.sm,
              children: [
                TextButton.icon(
                  onPressed: () => unawaited(SystemSettings.openAutostart()),
                  icon: const Icon(Icons.play_circle_outline_rounded, size: 18),
                  label: Text(l10n.reminderAutostart),
                ),
                TextButton.icon(
                  onPressed: () => unawaited(SystemSettings.openAppSettings()),
                  icon: const Icon(Icons.battery_saver_outlined, size: 18),
                  label: Text(l10n.reminderBattery),
                ),
              ],
            ),
          ],
          if (error != null && widget.active) ...[
            const SizedBox(height: Space.sm),
            SelectableText(l10n.reminderError(error), style: warn),
          ],
          const SizedBox(height: Space.sm),
          OutlinedButton.icon(
            onPressed: _sending ? null : () => unawaited(_test()),
            icon: const Icon(Icons.notifications_active_outlined, size: 20),
            label: Text(l10n.reminderTest),
          ),
        ],
      ),
    );
  }

  static String _brand(String maker) => maker.isEmpty
      ? maker
      : maker[0].toUpperCase() + maker.substring(1).toLowerCase();
}
