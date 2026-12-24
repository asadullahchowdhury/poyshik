import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:poyshik/features/reminders/reminders.dart';

/// What is handed to Android for each reminder.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  Future<List<Map<Object?, Object?>>> schedule({required bool exact}) async {
    final sent = <Map<Object?, Object?>>[];
    FlutterLocalNotificationsPlatform.instance =
        AndroidFlutterLocalNotificationsPlugin();
    messenger
      ..setMockMethodCallHandler(
        const MethodChannel('flutter_timezone'),
        (_) async => {'identifier': 'Asia/Dhaka'},
      )
      ..setMockMethodCallHandler(
        const MethodChannel('dexterous.com/flutter/local_notifications'),
        (call) async {
          switch (call.method) {
            case 'zonedSchedule':
              sent.add(call.arguments as Map<Object?, Object?>);
              return null;
            case 'canScheduleExactNotifications':
              return exact;
            case 'pendingNotificationRequests':
              return <Object?>[];
            default:
              return true;
          }
        },
      );
    final now = DateTime(2030, 1, 10, 18);
    await ReminderService.instance.sync(
      settings: (daily: const TimeOfDay(hour: 21, minute: 0), bills: true),
      texts: (dailyTitle: 'd', dailyBody: 'b', channel: 'c'),
      bills: [(due: DateTime(2030, 1, 11), title: 'Rent', body: '900')],
      loggedToday: false,
      now: now,
    );
    expect(ReminderService.instance.lastError.value, isNull);
    return sent;
  }

  String mode(Map<Object?, Object?> n) =>
      (n['platformSpecifics']! as Map)['scheduleMode'] as String;

  test('reminders are set for the exact time', () async {
    final sent = await schedule(exact: true);
    expect(sent, hasLength(15)); // 14 days and one bill
    expect(sent.map(mode).toSet(), {'exactAllowWhileIdle'});
    expect(sent.first['scheduledDateTime'], '2030-01-10T21:00:00');
    expect(sent.last['scheduledDateTime'], '2030-01-11T10:00:00');
  });

  test('and still set when the phone refuses exact times', () async {
    final sent = await schedule(exact: false);
    expect(sent, hasLength(15));
    expect(sent.map(mode).toSet(), {'inexactAllowWhileIdle'});
  });
}
