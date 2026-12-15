import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_info.dart';
import '../../app/theme/theme.dart';
import '../../app/theme/theme_mode_provider.dart';
import '../../core/dates/week_start_provider.dart';
import '../../core/locale/language_provider.dart';
import '../../core/money/currency_provider.dart';
import '../../core/widgets/poyshik_card.dart';
import '../../l10n/app_localizations.dart';
import '../reminders/reminder_health.dart';
import '../reminders/reminders.dart';
import '../updates/update_section.dart';
import 'currency_picker.dart';
import 'maker_note.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  /// Localized weekday name (2026-11-16 is a Monday, weekday 1).
  static String _weekday(int day) =>
      DateFormat.EEEE().format(DateTime(2026, 11, 15 + day));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final c = context.colors;
    final theme = ref.watch(themeModeProvider);
    final weekStart = ref.watch(weekStartProvider);
    final currency = ref.watch(currencyProvider);
    final language = ref.watch(languageProvider);

    Widget section(String title, List<Widget> children) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.xs, Space.xxl, 0, Space.md),
          child: Text(
            title.toUpperCase(),
            style: AppType.overline.copyWith(color: c.inkMuted),
          ),
        ),
        PoyshikCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: children,
          ),
        ),
      ],
    );
    Widget label(String text) => Padding(
      padding: const EdgeInsets.only(bottom: Space.md),
      child: Text(text, style: AppType.bodyStrong.copyWith(color: c.ink)),
    );

    return Scaffold(
      appBar: AppBar(title: Text(l10n.settingsTitle)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          Space.screen,
          0,
          Space.screen,
          Space.huge,
        ),
        children: [
          section(l10n.settingsAppearance, [
            label(l10n.settingsTheme),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<ThemeMode>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(
                    value: ThemeMode.system,
                    icon: const Icon(Icons.brightness_auto_rounded),
                    label: Text(l10n.settingsThemeSystem),
                  ),
                  ButtonSegment(
                    value: ThemeMode.light,
                    icon: const Icon(Icons.light_mode_rounded),
                    label: Text(l10n.settingsThemeLight),
                  ),
                  ButtonSegment(
                    value: ThemeMode.dark,
                    icon: const Icon(Icons.dark_mode_rounded),
                    label: Text(l10n.settingsThemeDark),
                  ),
                ],
                selected: {theme},
                onSelectionChanged: (s) =>
                    ref.read(themeModeProvider.notifier).set(s.first),
              ),
            ),
          ]),
          section(l10n.settingsLanguage, [
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<AppLanguage>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(
                    value: AppLanguage.system,
                    label: Text(l10n.settingsLanguageSystem),
                  ),
                  ButtonSegment(
                    value: AppLanguage.en,
                    label: Text(l10n.settingsLanguageEnglish),
                  ),
                  ButtonSegment(
                    value: AppLanguage.bn,
                    label: Text(l10n.settingsLanguageBangla),
                  ),
                ],
                selected: {language},
                onSelectionChanged: (s) =>
                    ref.read(languageProvider.notifier).set(s.first),
              ),
            ),
            const SizedBox(height: Space.sm),
            Text(
              l10n.settingsLanguageHelp,
              style: AppType.caption.copyWith(color: c.inkMuted),
            ),
          ]),
          section(l10n.remindersTitle, [const _RemindersSettings()]),
          section(l10n.settingsMoney, [
            label(l10n.settingsCurrency),
            Material(
              color: c.surfaceRaised,
              borderRadius: BorderRadius.circular(Radii.md),
              child: InkWell(
                borderRadius: BorderRadius.circular(Radii.md),
                onTap: () => showCurrencyPicker(context),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: Space.lg,
                    vertical: Space.md,
                  ),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 36,
                        child: Text(
                          currency.symbol,
                          style: AppType.titleMedium.copyWith(color: c.ink),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          '${currencyName(l10n, currency)} · ${currency.code}',
                          style: AppType.bodyStrong.copyWith(color: c.ink),
                        ),
                      ),
                      Icon(Icons.expand_more_rounded, color: c.inkSubtle),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: Space.sm),
            Text(
              l10n.settingsCurrencyHelp,
              style: AppType.caption.copyWith(color: c.inkMuted),
            ),
          ]),
          section(l10n.settingsCalendar, [
            label(l10n.settingsWeekStart),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<int>(
                showSelectedIcon: false,
                segments: [
                  for (final d in const [
                    DateTime.saturday,
                    DateTime.sunday,
                    DateTime.monday,
                  ])
                    ButtonSegment(value: d, label: Text(_weekday(d))),
                ],
                selected: {weekStart},
                onSelectionChanged: (s) =>
                    ref.read(weekStartProvider.notifier).set(s.first),
              ),
            ),
            const SizedBox(height: Space.sm),
            Text(
              l10n.settingsWeekStartHelp,
              style: AppType.caption.copyWith(color: c.inkMuted),
            ),
          ]),
          section(l10n.settingsAbout, [
            Text(
              '${l10n.appTitle} · ${l10n.settingsVersion(kAppVersion)}',
              style: AppType.bodyStrong.copyWith(color: c.ink),
            ),
            const SizedBox(height: Space.sm),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.lock_outline_rounded, size: 18, color: c.income),
                const SizedBox(width: Space.sm),
                Expanded(
                  child: Text(
                    l10n.settingsPrivacy,
                    style: AppType.label.copyWith(color: c.inkMuted),
                  ),
                ),
              ],
            ),
            const Padding(
              padding: EdgeInsets.symmetric(vertical: Space.lg),
              child: Divider(),
            ),
            const UpdateSection(),
            const Padding(
              padding: EdgeInsets.symmetric(vertical: Space.lg),
              child: Divider(),
            ),
            const MakerNote(),
          ]),
        ],
      ),
    );
  }
}

/// Daily nudge (with its time) and bill-due notifications. Switching either
/// on asks for notification permission first.
class _RemindersSettings extends ConsumerWidget {
  const _RemindersSettings();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final c = context.colors;
    final settings = ref.watch(remindersProvider);
    final notifier = ref.read(remindersProvider.notifier);

    Future<bool> allowed() async {
      final messenger = ScaffoldMessenger.of(context);
      final ok = await ReminderService.instance.requestPermission();
      if (!ok) {
        messenger.showSnackBar(SnackBar(content: Text(l10n.reminderDenied)));
      }
      return ok;
    }

    final daily = settings.daily;
    return Column(
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(
            l10n.reminderDaily,
            style: AppType.bodyStrong.copyWith(color: c.ink),
          ),
          subtitle: Text(
            l10n.reminderDailyHelp,
            style: AppType.caption.copyWith(color: c.inkMuted),
          ),
          value: daily != null,
          onChanged: (on) async {
            if (on && !await allowed()) return;
            notifier.setDaily(on ? const TimeOfDay(hour: 21, minute: 0) : null);
          },
        ),
        if (daily != null)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.schedule_rounded),
            title: Text(l10n.reminderTime),
            trailing: Text(
              daily.format(context),
              style: AppType.bodyStrong.copyWith(color: c.brand),
            ),
            onTap: () async {
              final picked = await showTimePicker(
                context: context,
                initialTime: daily,
              );
              if (picked != null) notifier.setDaily(picked);
            },
          ),
        const Divider(),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(
            l10n.reminderBills,
            style: AppType.bodyStrong.copyWith(color: c.ink),
          ),
          subtitle: Text(
            l10n.reminderBillsHelp,
            style: AppType.caption.copyWith(color: c.inkMuted),
          ),
          value: settings.bills,
          onChanged: (on) async {
            if (on && !await allowed()) return;
            notifier.setBills(on: on);
          },
        ),
        ReminderHealth(active: daily != null || settings.bills),
      ],
    );
  }
}
