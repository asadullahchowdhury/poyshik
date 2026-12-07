import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:poyshik/core/money/money.dart';
import 'package:poyshik/data/backup/backup_service.dart';
import 'package:poyshik/data/backup/cloud_envelope.dart';
import 'package:poyshik/data/backup/drive_auth.dart';
import 'package:poyshik/data/backup/drive_backup_service.dart';
import 'package:poyshik/data/backup/drive_client.dart';
import 'package:poyshik/data/db/app_database.dart';
import 'package:poyshik/data/settings_repository.dart';
import 'package:poyshik/features/transactions/transactions_repository.dart';

const _email = 'someone@example.com';

class _FakeAuth implements DriveAuth {
  String? current = 'token-1';
  final forgotten = <String>[];
  var signedOut = false;

  @override
  Future<String?> signIn() async => _email;
  @override
  Future<String?> token(String email, {required bool interactive}) async =>
      current;
  @override
  Future<void> forget(String token) async {
    forgotten.add(token);
    current = 'token-2';
  }

  @override
  Future<void> signOut() async => signedOut = true;
}

class _MemoryKeys implements KeyStore {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String value) async => this.value = value;
  @override
  Future<void> delete() async => value = null;
}

/// A tiny in-memory Drive app data folder.
class _FakeDrive {
  final files = <String, ({Map<String, dynamic> meta, Uint8List body})>{};
  var created = 0;
  var refuse = <String>{}; // tokens answered with 401
  late DateTime Function() clock;

  MockClient client() => MockClient((req) async {
    final token = req.headers['Authorization']?.replaceFirst('Bearer ', '');
    if (refuse.contains(token)) return http.Response('', 401);
    final path = req.url.path;
    if (req.method == 'POST' && path == '/upload/drive/v3/files') {
      final boundary = req.headers['Content-Type']!.split('boundary=').last;
      final parts = latin1.decode(req.bodyBytes).split('--$boundary');
      final meta = jsonDecode(parts[1].split('\r\n\r\n')[1].trim());
      final raw = parts[2].split('\r\n\r\n')[1];
      final body = latin1.encode(raw.substring(0, raw.length - 2));
      final id = 'f${created++}';
      files[id] = (
        meta: {
          ...meta as Map<String, dynamic>,
          'createdTime': clock().toUtc().toIso8601String(),
          'size': '${body.length}',
        },
        body: Uint8List.fromList(body),
      );
      return http.Response(jsonEncode({'id': id}), 200);
    }
    if (req.method == 'GET' && path == '/drive/v3/files') {
      expect(req.url.queryParameters['spaces'], 'appDataFolder');
      final list = [
        for (final e in files.entries) {'id': e.key, ...e.value.meta},
      ]..sort((a, b) => '${b['createdTime']}'.compareTo('${a['createdTime']}'));
      return http.Response(jsonEncode({'files': list}), 200);
    }
    final id = path.split('/').last;
    if (req.method == 'GET' && req.url.queryParameters['alt'] == 'media') {
      final f = files[id];
      return f == null
          ? http.Response('', 404)
          : http.Response.bytes(f.body, 200);
    }
    if (req.method == 'DELETE') {
      return http.Response('', files.remove(id) == null ? 404 : 204);
    }
    return http.Response('unexpected ${req.method} $path', 400);
  });
}

Future<AppDatabase> _withData() async {
  final db = AppDatabase(NativeDatabase.memory());
  final cash = (await db.select(db.accounts).getSingle()).id;
  final salary = (await (db.select(
    db.categories,
  )..where((c) => c.systemKey.equals('salary'))).getSingle()).id;
  await TransactionsRepository(db, SettingsRepository(db)).add((
    type: TransactionType.income,
    amount: const Money.taka(1200),
    accountId: cash,
    categoryId: salary,
    toAccountId: null,
    occurredAt: DateTime(2026, 12, 1, 9),
    note: 'Salary',
  ));
  return db;
}

void main() {
  group('CloudEnvelope', () {
    const json = '{"format":"poyshik-backup","hello":"পয়শিক ৳"}';

    test('round-trips without a password', () async {
      final bytes = await CloudEnvelope.seal(json);
      expect(CloudEnvelope.isEncrypted(bytes), isFalse);
      expect(await CloudEnvelope.open(bytes), json);
    });

    test('encrypts with a password and opens only with it', () async {
      final key = await CloudEnvelope.deriveKey(
        'correct horse',
        iterations: 1000,
      );
      final bytes = await CloudEnvelope.seal(json, key: key);
      expect(CloudEnvelope.isEncrypted(bytes), isTrue);
      expect(utf8.decode(bytes), isNot(contains('hello')));

      expect(await CloudEnvelope.open(bytes, password: 'correct horse'), json);
      expect(await CloudEnvelope.open(bytes, key: key), json);
      await expectLater(
        CloudEnvelope.open(bytes, password: 'wrong'),
        throwsA(isA<WrongPasswordException>()),
      );
      await expectLater(
        CloudEnvelope.open(bytes),
        throwsA(isA<PasswordNeededException>()),
      );
    });

    test('a key with another salt asks for the password', () async {
      final key = await CloudEnvelope.deriveKey('a', iterations: 1000);
      final other = await CloudEnvelope.deriveKey('a', iterations: 1000);
      final bytes = await CloudEnvelope.seal(json, key: key);
      await expectLater(
        CloudEnvelope.open(bytes, key: other),
        throwsA(isA<PasswordNeededException>()),
      );
    });

    test('tampering is caught', () async {
      final key = await CloudEnvelope.deriveKey('pw', iterations: 1000);
      final m = jsonDecode(
        utf8.decode(await CloudEnvelope.seal(json, key: key)),
      ) as Map<String, dynamic>;
      final payload = base64Decode(m['payload'] as String);
      payload[0] ^= 1;
      m['payload'] = base64Encode(payload);
      await expectLater(
        CloudEnvelope.open(utf8.encode(jsonEncode(m)), password: 'pw'),
        throwsA(isA<WrongPasswordException>()),
      );
    });

    test('refuses other files', () async {
      await expectLater(
        CloudEnvelope.open(utf8.encode('{"format":"other"}')),
        throwsA(isA<BackupFormatException>()),
      );
      await expectLater(
        CloudEnvelope.open(utf8.encode('not json')),
        throwsA(isA<BackupFormatException>()),
      );
    });
  });

  group('DriveBackupService', () {
    late AppDatabase db;
    late _FakeAuth auth;
    late _MemoryKeys keys;
    late _FakeDrive drive;
    late DateTime now;
    late DriveBackupService service;

    setUp(() async {
      db = await _withData();
      auth = _FakeAuth();
      keys = _MemoryKeys();
      drive = _FakeDrive();
      now = DateTime(2026, 12, 7, 10);
      drive.clock = () => now;
      service = DriveBackupService(
        db,
        auth: auth,
        keys: keys,
        httpClient: drive.client,
        clock: () => now,
        kdfIterations: 1000,
      );
    });
    tearDown(() => db.close());

    test('is off until connected', () async {
      expect((await service.status()).email, isNull);
      expect(await service.isDue(), isFalse);
      expect(await service.backupIfDue(), isFalse);
      expect(drive.files, isEmpty);
    });

    test('backs up daily and keeps the newest three', () async {
      expect(await service.connect(), isTrue);
      expect(await service.isDue(), isTrue);

      for (var day = 0; day < 5; day++) {
        expect(await service.backupIfDue(), isTrue);
        expect(await service.backupIfDue(), isFalse, reason: 'not due again');
        now = now.add(const Duration(hours: 21));
      }
      expect(drive.created, 5);
      expect(drive.files.keys, unorderedEquals(['f2', 'f3', 'f4']));
      final s = await service.status();
      expect(s.email, _email);
      expect(
        s.lastSuccess,
        DateTime(2026, 12, 7, 10).add(const Duration(hours: 84)),
      );
      expect(s.lastError, isNull);
    });

    test('gets a new token once when Drive refuses one', () async {
      await service.connect();
      drive.refuse = {'token-1'};
      await service.backupNow();
      expect(auth.forgotten, ['token-1']);
      expect(drive.files, hasLength(1));
    });

    test('records a sign-in problem without losing the last success', () async {
      await service.connect();
      await service.backupNow();
      final first = (await service.status()).lastSuccess;

      now = now.add(const Duration(days: 1));
      auth.current = null; // access removed in the Google account
      await expectLater(service.backupNow(), throwsA(isA<DriveException>()));
      final s = await service.status();
      expect(s.lastError, DriveError.signIn);
      expect(s.lastErrorAt, now);
      expect(s.lastSuccess, first);
      expect(await service.isDue(), isTrue, reason: 'retried next time');
    });

    test('restores an encrypted backup with its password', () async {
      await service.connect();
      await service.setPassword('my secret');
      expect((await service.status()).encrypted, isTrue);
      await service.backupNow();
      expect(drive.files.values.single.meta['appProperties'], {
        'poyshik': '1',
        'encrypted': '1',
      });

      // A new phone: empty database, no saved key.
      final fresh = AppDatabase(NativeDatabase.memory());
      addTearDown(fresh.close);
      final other = DriveBackupService(
        fresh,
        auth: auth,
        keys: _MemoryKeys(),
        httpClient: drive.client,
      );
      final file = (await other.list(email: _email)).single;
      expect(file.encrypted, isTrue);
      await expectLater(
        other.open(file, email: _email),
        throwsA(isA<PasswordNeededException>()),
      );
      await expectLater(
        other.open(file, email: _email, password: 'nope'),
        throwsA(isA<WrongPasswordException>()),
      );
      final opened = await other.open(
        file,
        email: _email,
        password: 'my secret',
      );
      expect(opened.info.transactions, 1);
      await BackupService(fresh).restore(opened.json);
      expect(await fresh.select(fresh.transactions).get(), hasLength(1));
    });

    test(
      'this phone\'s Drive link is not in backups and survives restore',
      () async {
        await service.connect();
        final json = await BackupService(db).exportJson();
        expect(json, isNot(contains(SettingKeys.driveEmail)));
        expect(json, isNot(contains(_email)));

        // Restoring an old backup doesn't switch Drive backup off.
        await BackupService(db).restore(json);
        expect((await service.status()).email, _email);
      },
    );

    test('turning off forgets the account and password', () async {
      await service.connect();
      await service.setPassword('pw1234');
      await service.backupNow();
      await service.disconnect();
      final s = await service.status();
      expect(s.email, isNull);
      expect(s.encrypted, isFalse);
      expect(s.lastSuccess, isNull);
      expect(auth.signedOut, isTrue);
      expect(drive.files, hasLength(1), reason: 'backups stay in Drive');
    });
  });
}
