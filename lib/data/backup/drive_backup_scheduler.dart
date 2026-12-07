import 'dart:async';
import 'dart:ui';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:workmanager/workmanager.dart';

import '../db/app_database.dart';
import '../db/database_provider.dart';
import 'drive_auth.dart';
import 'drive_backup_service.dart';
import 'drive_client.dart';

const _task = 'poyshik-drive-backup';

/// Android runs this in the background, even when Poyshik is closed. It
/// checks every few hours and backs up when a day has passed.
@pragma('vm:entry-point')
void driveBackupDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    DartPluginRegistrant.ensureInitialized();
    final db = AppDatabase();
    try {
      await DriveBackupService(db, auth: GoogleDriveAuth()).backupIfDue();
      return true;
    } on DriveException catch (e) {
      // Drive or the network hiccuped: let Android try again soon. A
      // refused sign-in won't fix itself, so don't retry that.
      return e.unauthorized;
    } on Object {
      return true; // recorded for the Backup screen; next check retries
    } finally {
      await db.close();
    }
  });
}

abstract final class DriveBackupScheduler {
  /// Once per launch, before [schedule] or [cancel].
  static Future<void> init() => Workmanager().initialize(driveBackupDispatcher);

  static Future<void> schedule() => Workmanager().registerPeriodicTask(
    _task,
    _task,
    frequency: const Duration(hours: 6),
    constraints: Constraints(
      networkType: NetworkType.connected,
      requiresBatteryNotLow: true,
    ),
    existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
  );

  static Future<void> cancel() => Workmanager().cancelByUniqueName(_task);

  /// At launch: keeps the background check registered while backup is on,
  /// and backs up now if the background runs fell behind (some phones
  /// stop background work for apps that aren't opened often).
  static Future<void> onLaunch(AppDatabase db) async {
    try {
      final service = DriveBackupService(db, auth: GoogleDriveAuth());
      if ((await service.status()).email == null) return;
      await init();
      await schedule();
      await service.backupIfDue();
    } on Object {
      // Recorded by the service; shown on the Backup screen.
    }
  }
}

final driveAuthProvider = Provider<DriveAuth>((ref) => GoogleDriveAuth());

final driveBackupServiceProvider = Provider<DriveBackupService>(
  (ref) => DriveBackupService(
    ref.watch(appDatabaseProvider),
    auth: ref.watch(driveAuthProvider),
  ),
);

final driveStatusProvider = FutureProvider<DriveStatus>(
  (ref) => ref.watch(driveBackupServiceProvider).status(),
);
