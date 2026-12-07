import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/app.dart';
import 'app/startup_error.dart';
import 'data/backup/drive_backup_scheduler.dart';
import 'data/db/app_database.dart';
import 'data/db/database_provider.dart';
import 'data/settings_repository.dart';
import 'features/onboarding/onboarding_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Draw behind the status and navigation bars; widgets pad themselves.
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);

  // Open the database once and decide startup state before the first frame:
  // no theme flash, and no flicker between setup and Home.
  final db = AppDatabase();
  final bool needsSetup;
  final Map<String, String> settings;
  try {
    needsSetup = await OnboardingService(db).needsOnboarding();
    settings = await SettingsRepository(db).getAll();
  } on Object catch (e) {
    // Never a blank screen: explain, and keep the data untouched. The usual
    // cause is an older Poyshik installed over data a newer one upgraded
    // (the database refuses to downgrade rather than lose anything).
    final text = '$e';
    runApp(
      StartupErrorApp(
        newerData: text.contains('downgrade'),
        detail: text.length > 300 ? text.substring(0, 300) : text,
      ),
    );
    return;
  }

  // Google Drive auto-backup, if on: catch up after the first frame.
  WidgetsBinding.instance.addPostFrameCallback(
    (_) => unawaited(DriveBackupScheduler.onLaunch(db)),
  );

  runApp(
    ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        initialSettingsProvider.overrideWithValue(settings),
        startupNeedsOnboardingProvider.overrideWithValue(needsSetup),
      ],
      child: const PoyshikApp(),
    ),
  );
}
