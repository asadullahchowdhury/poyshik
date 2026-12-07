import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Release builds strip resources that only Dart refers to by name. The
/// notification icon must be listed in keep.xml, or reminders silently stop
/// working in release builds (they did, up to 1.3.0).
void main() {
  test('the notification icon is kept in release builds', () {
    final keep = File('android/app/src/main/res/raw/keep.xml');
    expect(keep.existsSync(), isTrue);
    expect(keep.readAsStringSync(), contains('@drawable/ic_notification'));
    expect(
      File('android/app/src/main/res/drawable/ic_notification.xml')
          .existsSync(),
      isTrue,
    );
    expect(
      File('lib/features/reminders/reminders.dart').readAsStringSync(),
      contains("'ic_notification'"),
    );
  });
}
