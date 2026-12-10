import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:google_sign_in_platform_interface/google_sign_in_platform_interface.dart';

/// Signing in to Google, and access tokens for Drive's app data folder.
abstract class DriveAuth {
  /// Shows Google's account picker and asks for Drive access. Returns the
  /// account's email, or null if the user backed out.
  Future<String?> signIn();

  /// A fresh access token for [email]. With [interactive] false nothing is
  /// shown (works in the background); null means the user must sign in
  /// again.
  Future<String?> token(String email, {required bool interactive});

  /// Drops a token Drive refused, so the next [token] call fetches a new one.
  Future<void> forget(String token);

  Future<void> signOut();
}

/// Where the key made from the backup password lives: Android's encrypted
/// storage, never in the database (so never in a backup).
abstract class KeyStore {
  Future<String?> read();
  Future<void> write(String value);
  Future<void> delete();
}

class SecureKeyStore implements KeyStore {
  const SecureKeyStore();
  static const _storage = FlutterSecureStorage();
  static const _name = 'drive_backup_key';

  @override
  Future<String?> read() async {
    try {
      return await _storage.read(key: _name);
    } on Object {
      // Unreadable, e.g. copied to a new phone by Android's own backup
      // without the key that encrypts it: as if no password were set.
      return null;
    }
  }

  @override
  Future<void> write(String value) => _storage.write(key: _name, value: value);
  @override
  Future<void> delete() => _storage.delete(key: _name);
}

class GoogleDriveAuth implements DriveAuth {
  GoogleDriveAuth();

  static const scope = 'https://www.googleapis.com/auth/drive.appdata';

  /// The "Web application" OAuth client of the Poyshik Google Cloud
  /// project. Android sign-in needs it; it is public, not a secret.
  static const serverClientId =
      '368701663273-r69jgl24icaeuduqp95j9k90b5v43j91.apps.googleusercontent.com';

  static Future<void>? _init;

  Future<void> _ready() => _init ??= GoogleSignIn.instance.initialize(
    serverClientId: serverClientId,
  );

  @override
  Future<String?> signIn() async {
    await _ready();
    try {
      final account = await GoogleSignIn.instance.authenticate(
        scopeHint: const [scope],
      );
      await account.authorizationClient.authorizeScopes(const [scope]);
      return account.email;
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) return null;
      rethrow;
    }
  }

  @override
  Future<String?> token(String email, {required bool interactive}) async {
    await _ready();
    // Through the platform interface: the public API ties tokens to an
    // account object, which a background run doesn't have, but asking by
    // email needs no screen.
    final tokens = await GoogleSignInPlatform.instance
        .clientAuthorizationTokensForScopes(
          ClientAuthorizationTokensForScopesParameters(
            request: AuthorizationRequestDetails(
              scopes: const [scope],
              userId: null,
              email: email,
              promptIfUnauthorized: interactive,
            ),
          ),
        );
    return tokens?.accessToken;
  }

  @override
  Future<void> forget(String token) async {
    await _ready();
    await GoogleSignIn.instance.authorizationClient.clearAuthorizationToken(
      accessToken: token,
    );
  }

  @override
  Future<void> signOut() async {
    await _ready();
    await GoogleSignIn.instance.signOut();
  }
}
