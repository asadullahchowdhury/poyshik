import 'dart:async';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:poyshik/app/theme/theme.dart';
import 'package:poyshik/data/backup/drive_auth.dart';
import 'package:poyshik/data/backup/drive_backup_scheduler.dart';
import 'package:poyshik/data/backup/drive_backup_service.dart';
import 'package:poyshik/data/db/app_database.dart';
import 'package:poyshik/data/db/database_provider.dart';
import 'package:poyshik/features/settings/backup_screen.dart';
import 'package:poyshik/l10n/app_localizations.dart';

/// Google's sign-in screens, held open until the test lets them finish.
class _SlowAuth implements DriveAuth {
  final signInDone = Completer<String?>();

  @override
  Future<String?> signIn() => signInDone.future;
  @override
  Future<String?> token(String email, {required bool interactive}) async =>
      'token';
  @override
  Future<void> forget(String token) async {}
  @override
  Future<void> signOut() async {}
}

class _NoKeys implements KeyStore {
  @override
  Future<String?> read() async => null;
  @override
  Future<void> write(String value) async {}
  @override
  Future<void> delete() async {}
}

void main() {
  testWidgets(
    'turning on Drive backup survives the screen rebuilding during sign-in',
    (tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      final auth = _SlowAuth();
      var uploads = 0;
      final drive = MockClient((req) async {
        if (req.method == 'POST') {
          uploads++;
          return http.Response('{"id":"f1"}', 200);
        }
        return http.Response(jsonEncode({'files': <Object>[]}), 200);
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            driveAuthProvider.overrideWithValue(auth),
            driveBackupServiceProvider.overrideWith(
              (ref) => DriveBackupService(
                db,
                auth: auth,
                keys: _NoKeys(),
                httpClient: () => drive,
              ),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.light,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            home: const BackupScreen(),
          ),
        ),
      );
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Back up to Google Drive'));
      await tester.pump(); // busy: the progress bar shows while Google asks
      expect(find.byType(LinearProgressIndicator), findsOneWidget);

      auth.signInDone.complete('someone@example.com');
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();

      expect(find.textContaining('Something went wrong'), findsNothing);
      expect(uploads, 1);
      expect(find.text('Daily backup to someone@example.com'), findsOneWidget);
      expect(find.textContaining('Last backed up'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await db.close();
    },
  );
}
