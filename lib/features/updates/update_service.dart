import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import '../../app/app_info.dart';

/// A newer Poyshik on GitHub Releases.
typedef AppUpdate = ({
  String version,
  String notes,
  String downloadUrl,
  int sizeBytes,

  /// SHA-256 of the APK when GitHub provides one; the download is checked
  /// against it before installing.
  String? sha256,
});

/// Where releases are published (the same files the website links to).
const _repo = 'asadullahchowdhury/poyshik';
const _latestRelease = 'https://api.github.com/repos/$_repo/releases/latest';
const _releasesPage = 'https://github.com/$_repo/releases';

/// Why a check failed, so the user can be told what to do about it.
enum UpdateProblem {
  /// No connection, or GitHub's address couldn't be found.
  offline,

  /// Connected, but no answer in time.
  slow,

  /// GitHub refused: too many checks from this network (403/429). Mobile
  /// networks share one address between many people, so this happens
  /// without the user doing anything.
  busy,

  /// The secure connection failed, most often a wrong date/time on the
  /// phone (or a network that intercepts HTTPS).
  secure,

  /// GitHub itself had a problem (5xx).
  server,

  /// Something answered, but not GitHub's usual answer (e.g. a Wi-Fi
  /// login page).
  unexpected,
}

class UpdateCheckException implements Exception {
  const UpdateCheckException(this.problem, this.detail);

  final UpdateProblem problem;

  /// Short technical detail to show under the message ("HTTP 403"), so a
  /// user can pass it on when reporting a problem.
  final String detail;

  @override
  String toString() => 'UpdateCheckException(${problem.name}: $detail)';
}

/// Sorts a failure from the check into an [UpdateCheckException].
UpdateCheckException classifyUpdateError(Object e) => switch (e) {
  UpdateCheckException() => e,
  TlsException() => UpdateCheckException(
    UpdateProblem.secure,
    '${e.runtimeType}: ${e.osError?.message ?? e.message}',
  ),
  SocketException() => UpdateCheckException(
    UpdateProblem.offline,
    e.osError?.message.isNotEmpty ?? false ? e.osError!.message : e.message,
  ),
  TimeoutException() => const UpdateCheckException(
    UpdateProblem.slow,
    'Timed out',
  ),
  FormatException() || TypeError() => const UpdateCheckException(
    UpdateProblem.unexpected,
    'Unreadable answer',
  ),
  HttpException() => UpdateCheckException(UpdateProblem.unexpected, e.message),
  _ => UpdateCheckException(UpdateProblem.unexpected, '${e.runtimeType}'),
};

/// The problem a non-200 HTTP status means.
UpdateCheckException statusError(int status) =>
    UpdateCheckException(switch (status) {
      403 || 429 => UpdateProblem.busy,
      >= 500 => UpdateProblem.server,
      _ => UpdateProblem.unexpected,
    }, 'HTTP $status');

HttpClient _newClient() => HttpClient();

/// Compares dotted versions ("1.10.0" > "1.9.2"). A leading "v" is ignored.
int compareVersions(String a, String b) {
  List<int> parts(String v) => v
      .trim()
      .replaceFirst(RegExp('^[vV]'), '')
      .split(RegExp(r'[.+-]'))
      .take(3)
      .map((p) => int.tryParse(p) ?? 0)
      .toList();
  final x = parts(a);
  final y = parts(b);
  for (var i = 0; i < 3; i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d.sign;
  }
  return 0;
}

/// The release's APK for this phone: the small arm64 build on 64-bit ARM
/// phones, the universal one otherwise (or if arm64 isn't attached).
Map<String, dynamic>? pickAsset(List<dynamic> assets, {required bool arm64}) {
  Map<String, dynamic>? named(String name) => assets
      .cast<Map<String, dynamic>>()
      .where((a) => a['name'] == name)
      .firstOrNull;
  return (arm64 ? named('poyshik-arm64.apk') : null) ?? named('poyshik.apk');
}

/// Reads a GitHub "latest release" response. Null when it isn't newer than
/// [current] or has no usable APK.
AppUpdate? parseRelease(
  Map<String, dynamic> json, {
  required String current,
  required bool arm64,
}) {
  final tag = (json['tag_name'] as String?) ?? '';
  if (tag.isEmpty || compareVersions(tag, current) <= 0) return null;
  final asset = pickAsset((json['assets'] as List?) ?? const [], arm64: arm64);
  final url = asset?['browser_download_url'] as String?;
  if (asset == null || url == null) return null;
  final digest = asset['digest'] as String?;
  return (
    version: tag.replaceFirst(RegExp('^[vV]'), ''),
    notes: ((json['body'] as String?) ?? '').trim(),
    downloadUrl: url,
    sizeBytes: (asset['size'] as num?)?.toInt() ?? 0,
    sha256: digest != null && digest.startsWith('sha256:')
        ? digest.substring(7)
        : null,
  );
}

/// Asks GitHub for the latest release. Only the request itself is sent:
/// nothing about the user or their data.
class UpdateService {
  const UpdateService({
    this.apiUrl = _latestRelease,
    this.releasesPage = _releasesPage,
    this.newClient = _newClient,
  });

  final String apiUrl;
  final String releasesPage;
  final HttpClient Function() newClient;

  /// Null when this is already the latest version. Throws
  /// [UpdateCheckException] saying why it couldn't check.
  ///
  /// Uses GitHub's API first (it gives release notes and the checksum).
  /// When the API refuses or fails, it falls back to the public releases
  /// page, which isn't limited per network the same way.
  Future<AppUpdate?> check() async {
    try {
      return await _fromApi();
    } on UpdateCheckException catch (e) {
      if (e.problem != UpdateProblem.busy &&
          e.problem != UpdateProblem.server &&
          e.problem != UpdateProblem.unexpected) {
        rethrow; // offline, slow or insecure: the page would fail too
      }
      try {
        return await _fromReleasesPage();
      } on Object {
        throw e; // report what went wrong first
      }
    }
  }

  HttpClient _client() => newClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..userAgent = 'Poyshik/$kAppVersion';

  Future<AppUpdate?> _fromApi() async {
    final client = _client();
    try {
      final request = await client.getUrl(Uri.parse(apiUrl));
      request.headers.set('Accept', 'application/vnd.github+json');
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      if (response.statusCode != 200) {
        await response.drain<void>();
        throw statusError(response.statusCode);
      }
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 15));
      return parseRelease(
        jsonDecode(body) as Map<String, dynamic>,
        current: kAppVersion,
        arm64: Abi.current() == Abi.androidArm64,
      );
    } on Object catch (e) {
      throw classifyUpdateError(e);
    } finally {
      client.close(force: true);
    }
  }

  /// "releases/latest" redirects to ".../releases/tag/v1.5.0"; the APKs
  /// sit at fixed addresses under that tag. No notes or checksum here:
  /// Android still refuses an APK not signed like the installed app.
  Future<AppUpdate?> _fromReleasesPage() async {
    final client = _client();
    try {
      final latest = await client.headUrl(Uri.parse('$releasesPage/latest'));
      latest.followRedirects = false;
      final response = await latest.close().timeout(
        const Duration(seconds: 15),
      );
      await response.drain<void>();
      final location = response.headers.value(HttpHeaders.locationHeader);
      final tag = location == null
          ? null
          : RegExp(r'/releases/tag/([^/?#]+)').firstMatch(location)?.group(1);
      if (tag == null) {
        throw response.statusCode == 302 || response.statusCode == 200
            ? const UpdateCheckException(
                UpdateProblem.unexpected,
                'No release found',
              )
            : statusError(response.statusCode);
      }
      if (compareVersions(tag, kAppVersion) <= 0) return null;

      Future<AppUpdate?> asset(String name) async {
        final url = '$releasesPage/download/$tag/$name';
        final head = await client.headUrl(Uri.parse(url));
        final r = await head.close().timeout(const Duration(seconds: 15));
        await r.drain<void>();
        if (r.statusCode != 200) return null;
        return (
          version: tag.replaceFirst(RegExp('^[vV]'), ''),
          notes: '',
          downloadUrl: url,
          sizeBytes: r.contentLength < 0 ? 0 : r.contentLength,
          sha256: null,
        );
      }

      final arm64 = Abi.current() == Abi.androidArm64;
      final found =
          (arm64 ? await asset('poyshik-arm64.apk') : null) ??
          await asset('poyshik.apk');
      if (found == null) {
        throw const UpdateCheckException(
          UpdateProblem.unexpected,
          'No APK in the release',
        );
      }
      return found;
    } on Object catch (e) {
      throw classifyUpdateError(e);
    } finally {
      client.close(force: true);
    }
  }
}
