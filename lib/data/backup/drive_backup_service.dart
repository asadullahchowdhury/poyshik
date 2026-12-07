import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:google_sign_in_platform_interface/google_sign_in_platform_interface.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';

import '../db/app_database.dart';
import '../settings_repository.dart';
import 'backup_service.dart';
import 'cloud_envelope.dart';
import 'drive_auth.dart';
import 'drive_client.dart';

/// Why the last automatic backup failed, for the Backup screen.
enum DriveError {
  /// Google needs the user to sign in again (access removed or expired).
  signIn,

  /// No connection, or Drive didn't answer.
  network,

  /// Anything else.
  other;

  static DriveError? fromName(String? name) =>
      values.where((e) => e.name == name).firstOrNull;
}

/// Where Google Drive backup stands on this phone.
typedef DriveStatus = ({
  String? email,
  bool encrypted,
  DateTime? lastSuccess,
  DriveError? lastError,
  DateTime? lastErrorAt,
});

/// Automatic backups to the user's Google Drive.
///
/// Each backup is the same JSON as a manual backup, packed by
/// [CloudEnvelope] (optionally encrypted) into Drive's hidden app data
/// folder. The newest [keep] are kept. Works without Riverpod so the
/// background task can use it.
class DriveBackupService {
  DriveBackupService(
    this._db, {
    required this._auth,
    this._keys = const SecureKeyStore(),
    http.Client Function()? httpClient,
    DateTime Function()? clock,
    this._kdfIterations = CloudEnvelope.defaultIterations,
  }) : _httpClient = httpClient ?? http.Client.new,
       _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final DriveAuth _auth;
  final KeyStore _keys;
  final http.Client Function() _httpClient;
  final DateTime Function() _clock;
  final int _kdfIterations;

  static const keep = 3;

  /// A backup is due this long after the last good one: a day, less a few
  /// hours so Android's loose timing doesn't push it to every other day.
  static const interval = Duration(hours: 20);

  SettingsRepository get _settings => SettingsRepository(_db);

  Future<DriveStatus> status() async {
    final all = await _settings.getAll();
    DateTime? date(String key) => DateTime.tryParse(all[key] ?? '');
    return (
      email: all[SettingKeys.driveEmail],
      encrypted: BackupKey.fromJson(await _keys.read()) != null,
      lastSuccess: date(SettingKeys.driveLastSuccess),
      lastError: DriveError.fromName(all[SettingKeys.driveLastError]),
      lastErrorAt: date(SettingKeys.driveLastErrorAt),
    );
  }

  /// Signs in and turns automatic backups on. Returns false if the user
  /// backed out of Google's screens.
  Future<bool> connect() async {
    final email = await _auth.signIn();
    if (email == null) return false;
    await _settings.set(SettingKeys.driveEmail, email);
    await _settings.remove(SettingKeys.driveLastError);
    await _settings.remove(SettingKeys.driveLastErrorAt);
    return true;
  }

  /// Turns automatic backups off. Backups already in Drive stay there.
  Future<void> disconnect() async {
    for (final key in [
      SettingKeys.driveEmail,
      SettingKeys.driveLastSuccess,
      SettingKeys.driveLastError,
      SettingKeys.driveLastErrorAt,
    ]) {
      await _settings.remove(key);
    }
    await _keys.delete();
    try {
      await _auth.signOut();
    } on Object {
      // Signed out of Poyshik's side either way.
    }
  }

  /// Sets the password for future backups; null or empty removes it.
  /// Older backups keep the password they were made with.
  Future<void> setPassword(String? password) async {
    if (password == null || password.isEmpty) {
      await _keys.delete();
    } else {
      final key = await CloudEnvelope.deriveKey(
        password,
        iterations: _kdfIterations,
      );
      await _keys.write(jsonEncode(key.toJson()));
    }
  }

  Future<bool> isDue() async {
    final s = await status();
    if (s.email == null) return false;
    final last = s.lastSuccess;
    return last == null || _clock().difference(last) >= interval;
  }

  /// Runs [action] with a Drive client, getting a new token once if Drive
  /// refuses the first.
  Future<T> _withDrive<T>(
    String email,
    Future<T> Function(DriveClient drive) action, {
    required bool interactive,
  }) async {
    final client = _httpClient();
    try {
      for (var attempt = 0; ; attempt++) {
        final token = await _auth.token(email, interactive: interactive);
        if (token == null) {
          throw const DriveException('Sign in again', unauthorized: true);
        }
        try {
          return await action(DriveClient(client, token));
        } on DriveException catch (e) {
          if (!e.unauthorized || attempt > 0) rethrow;
          await _auth.forget(token);
        }
      }
    } finally {
      client.close();
    }
  }

  Future<String> _email() async {
    final email = await _settings.get(SettingKeys.driveEmail);
    if (email == null) throw StateError('Google Drive backup is off');
    return email;
  }

  /// Backs up now and records the result for the Backup screen. With
  /// [interactive] false (automatic runs) nothing is shown; errors are
  /// recorded and rethrown.
  Future<void> backupNow({bool interactive = false}) async {
    final email = await _email();
    try {
      final key = BackupKey.fromJson(await _keys.read());
      final now = _clock();
      final json = await BackupService(_db).exportJson(now: now);
      final bytes = await CloudEnvelope.seal(json, key: key, now: now);
      final name = 'poyshik-${DateFormat('yyyyMMdd-HHmmss').format(now)}.json';
      await _withDrive(email, interactive: interactive, (drive) async {
        await drive.create(name, bytes, encrypted: key != null);
        // Prune only after the new one is safely up.
        final files = await drive.list();
        for (final old in files.skip(keep)) {
          await drive.delete(old.id);
        }
      });
      await _settings.set(SettingKeys.driveLastSuccess, now.toIso8601String());
      await _settings.remove(SettingKeys.driveLastError);
      await _settings.remove(SettingKeys.driveLastErrorAt);
    } on Object catch (e) {
      await _settings.set(SettingKeys.driveLastError, _classify(e).name);
      await _settings.set(
        SettingKeys.driveLastErrorAt,
        _clock().toIso8601String(),
      );
      rethrow;
    }
  }

  /// Backs up if one is due. True if a backup was made.
  Future<bool> backupIfDue() async {
    if (!await isDue()) return false;
    await backupNow();
    return true;
  }

  static DriveError _classify(Object e) => switch (e) {
    DriveException(unauthorized: true) => DriveError.signIn,
    DriveException() ||
    http.ClientException() ||
    SocketException() ||
    TimeoutException() => DriveError.network,
    GoogleSignInException() => DriveError.signIn,
    _ => DriveError.other,
  };

  /// The backups in Drive, newest first. [email] is for a fresh install
  /// restoring before automatic backup is turned on.
  Future<List<DriveFile>> list({String? email}) async => _withDrive(
    email ?? await _email(),
    interactive: true,
    (drive) => drive.list(),
  );

  /// Downloads and opens [file] without changing anything, so the user can
  /// confirm. Throws [PasswordNeededException] or [WrongPasswordException]
  /// for an encrypted backup without the right password.
  Future<({String json, BackupInfo info})> open(
    DriveFile file, {
    String? email,
    String? password,
  }) async {
    final bytes = await _withDrive(
      email ?? await _email(),
      interactive: true,
      (drive) => drive.download(file.id),
    );
    final json = await CloudEnvelope.open(
      bytes,
      password: password,
      key: BackupKey.fromJson(await _keys.read()),
    );
    return (json: json, info: BackupService(_db).inspect(json).info);
  }
}
