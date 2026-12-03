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
const _latestRelease =
    'https://api.github.com/repos/asadullahchowdhury/poyshik/releases/latest';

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
  const UpdateService();

  /// Null when this is already the latest version.
  /// Throws [SocketException] / [TimeoutException] / [HttpException] when
  /// GitHub can't be reached.
  Future<AppUpdate?> check() async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10)
      ..userAgent = 'Poyshik/$kAppVersion';
    try {
      final request = await client.getUrl(Uri.parse(_latestRelease));
      request.headers.set('Accept', 'application/vnd.github+json');
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      if (response.statusCode != 200) {
        throw HttpException('GitHub answered ${response.statusCode}');
      }
      final body = await response.transform(utf8.decoder).join();
      return parseRelease(
        jsonDecode(body) as Map<String, dynamic>,
        current: kAppVersion,
        arm64: Abi.current() == Abi.androidArm64,
      );
    } finally {
      client.close();
    }
  }
}
