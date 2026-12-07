import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'backup_service.dart';

/// A key made from the backup password, kept on the phone so daily backups
/// can be encrypted without asking for the password again.
class BackupKey {
  const BackupKey({
    required this.bytes,
    required this.salt,
    required this.iterations,
  });

  final List<int> bytes;
  final List<int> salt;
  final int iterations;

  Map<String, Object> toJson() => {
    'key': base64Encode(bytes),
    'salt': base64Encode(salt),
    'iterations': iterations,
  };

  static BackupKey? fromJson(String? raw) {
    if (raw == null) return null;
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      return BackupKey(
        bytes: base64Decode(m['key'] as String),
        salt: base64Decode(m['salt'] as String),
        iterations: m['iterations'] as int,
      );
    } on Object {
      return null;
    }
  }
}

/// The password doesn't open this backup.
class WrongPasswordException implements Exception {
  const WrongPasswordException();
}

/// The backup is encrypted and no password was given.
class PasswordNeededException implements Exception {
  const PasswordNeededException();
}

/// Wraps a Poyshik backup (the same JSON as "Create backup") for Google
/// Drive: gzipped, and with a password, AES-256-GCM encrypted with a key
/// from PBKDF2-HMAC-SHA256. Salt, nonce and iteration count travel in the
/// file, so any later version can open it with the password alone.
abstract final class CloudEnvelope {
  static const format = 'poyshik-drive-backup';
  static const version = 1;

  /// PBKDF2 rounds for new keys. Making a key takes a moment, but happens
  /// only when the password is set or a backup is restored.
  static const defaultIterations = 210000;

  static final _aes = AesGcm.with256bits();

  static Future<BackupKey> deriveKey(
    String password, {
    List<int>? salt,
    int iterations = defaultIterations,
  }) async {
    final rng = Random.secure();
    final useSalt = salt ?? [for (var i = 0; i < 16; i++) rng.nextInt(256)];
    final kdf = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: iterations,
      bits: 256,
    );
    final key = await kdf.deriveKeyFromPassword(
      password: password,
      nonce: useSalt,
    );
    return BackupKey(
      bytes: await key.extractBytes(),
      salt: useSalt,
      iterations: iterations,
    );
  }

  /// [backupJson] is [BackupService.exportJson]'s output.
  static Future<Uint8List> seal(
    String backupJson, {
    BackupKey? key,
    DateTime? now,
  }) async {
    final packed = gzip.encode(utf8.encode(backupJson));
    Map<String, Object>? encryption;
    List<int> payload = packed;
    if (key != null) {
      final box = await _aes.encrypt(packed, secretKey: SecretKey(key.bytes));
      encryption = {
        'cipher': 'aes-256-gcm',
        'kdf': 'pbkdf2-hmac-sha256',
        'iterations': key.iterations,
        'salt': base64Encode(key.salt),
        'nonce': base64Encode(box.nonce),
      };
      payload = [...box.cipherText, ...box.mac.bytes];
    }
    return utf8.encode(
      jsonEncode({
        'format': format,
        'version': version,
        'createdAt': (now ?? DateTime.now()).toIso8601String(),
        'encryption': encryption,
        'payload': base64Encode(payload),
      }),
    );
  }

  static Map<String, dynamic> _header(List<int> bytes) {
    try {
      final m = jsonDecode(utf8.decode(bytes));
      if (m is Map<String, dynamic> && m['format'] == format) {
        if ((m['version'] as int? ?? 99) > version) {
          throw const BackupFormatException(
            'This backup is from a newer version of Poyshik',
            isNewer: true,
          );
        }
        return m;
      }
    } on BackupFormatException {
      rethrow;
    } on Object {
      // Falls through.
    }
    throw const BackupFormatException('Not a Poyshik backup');
  }

  static bool isEncrypted(List<int> bytes) =>
      _header(bytes)['encryption'] != null;

  /// Returns the backup JSON. Throws [PasswordNeededException] or
  /// [WrongPasswordException] for an encrypted file without the right
  /// password, and [BackupFormatException] for anything else unreadable.
  static Future<String> open(
    List<int> bytes, {
    String? password,
    BackupKey? key,
  }) async {
    final h = _header(bytes);
    final List<int> payload;
    try {
      payload = base64Decode(h['payload'] as String);
    } on Object {
      throw const BackupFormatException('Damaged backup');
    }
    var packed = payload;
    final enc = h['encryption'];
    if (enc != null) {
      if (enc is! Map<String, dynamic> || enc['cipher'] != 'aes-256-gcm') {
        throw const BackupFormatException('Unknown encryption');
      }
      final salt = base64Decode(enc['salt'] as String);
      final iterations = enc['iterations'] as int;
      final nonce = base64Decode(enc['nonce'] as String);
      // A saved key opens the file only if it was made with the same salt.
      var useKey =
          key != null &&
              _sameBytes(key.salt, salt) &&
              key.iterations == iterations
          ? key
          : null;
      if (useKey == null) {
        if (password == null || password.isEmpty) {
          throw const PasswordNeededException();
        }
        useKey = await deriveKey(password, salt: salt, iterations: iterations);
      }
      if (payload.length < 16) {
        throw const BackupFormatException('Damaged backup');
      }
      final box = SecretBox(
        payload.sublist(0, payload.length - 16),
        nonce: nonce,
        mac: Mac(payload.sublist(payload.length - 16)),
      );
      try {
        packed = await _aes.decrypt(box, secretKey: SecretKey(useKey.bytes));
      } on SecretBoxAuthenticationError {
        throw const WrongPasswordException();
      }
    }
    try {
      return utf8.decode(gzip.decode(packed));
    } on Object {
      throw const BackupFormatException('Damaged backup');
    }
  }

  static bool _sameBytes(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
