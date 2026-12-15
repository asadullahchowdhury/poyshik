import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:poyshik/app/theme/theme.dart';
import 'package:poyshik/core/platform/system_settings.dart';
import 'package:poyshik/features/reminders/reminder_health.dart';
import 'package:poyshik/l10n/app_localizations.dart';

const _channel = MethodChannel('poyshik/system');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(_channel, null));

  /// Fakes MainActivity: [maker] as the manufacturer; records calls.
  List<String> fakePhone(String maker) {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call.method);
      return call.method == 'manufacturer' ? maker : true;
    });
    return calls;
  }

  test('without the Android side, shortcuts report nothing', () async {
    expect(await SystemSettings.manufacturer(), '');
    expect(await SystemSettings.openAutostart(), isFalse);
    expect(await SystemSettings.openAppSettings(), isFalse);
  });

  Future<void> pump(WidgetTester tester, {required bool active}) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: ReminderHealth(active: active)),
      ),
    );
    // The plugin check (missing in tests) settles on real async time.
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
  }

  testWidgets('Xiaomi phones get Autostart and battery help', (tester) async {
    final calls = fakePhone('Xiaomi');
    await pump(tester, active: true);

    expect(find.textContaining('Xiaomi phones often stop'), findsOneWidget);
    await tester.tap(find.text('Autostart'));
    await tester.tap(find.text('Battery'));
    await tester.pump();
    expect(calls, containsAll(['openAutostart', 'openAppSettings']));
    expect(find.text('Test reminders'), findsOneWidget);
  });

  testWidgets('no maker help while reminders are off', (tester) async {
    fakePhone('Xiaomi');
    await pump(tester, active: false);
    expect(find.textContaining('phones often stop'), findsNothing);
    expect(find.text('Test reminders'), findsOneWidget);
  });

  testWidgets('no maker help on phones that keep alarms', (tester) async {
    fakePhone('Google');
    await pump(tester, active: true);
    expect(find.textContaining('phones often stop'), findsNothing);
  });
}
