import 'package:flutter_test/flutter_test.dart';
import 'package:poyshik/features/updates/update_service.dart';

/// The shape GitHub's "latest release" API returns (trimmed).
Map<String, dynamic> _release(String tag, {bool withArm64 = true}) => {
  'tag_name': tag,
  'body': '**What\'s new**\n- Bazar items remember when they were logged',
  'assets': [
    if (withArm64)
      {
        'name': 'poyshik-arm64.apk',
        'size': 24067796,
        'browser_download_url':
            'https://github.com/x/poyshik/releases/download/$tag/poyshik-arm64.apk',
        'digest': 'sha256:cc783ebb9f',
      },
    {
      'name': 'poyshik.apk',
      'size': 68740704,
      'browser_download_url':
          'https://github.com/x/poyshik/releases/download/$tag/poyshik.apk',
      'digest': 'sha256:f3411c0cdf',
    },
  ],
};

void main() {
  test('compares versions numerically, ignoring a leading v', () {
    expect(compareVersions('v1.3.0', '1.2.1'), 1);
    expect(compareVersions('1.2.1', 'v1.2.1'), 0);
    expect(compareVersions('1.10.0', '1.9.9'), 1);
    expect(compareVersions('1.2', '1.2.1'), -1);
    expect(compareVersions('2.0.0+7', '1.99.0'), 1);
  });

  test('a newer release gives the arm64 APK with its checksum', () {
    final u = parseRelease(_release('v1.3.0'), current: '1.2.1', arm64: true)!;
    expect(u.version, '1.3.0');
    expect(u.downloadUrl, endsWith('/poyshik-arm64.apk'));
    expect(u.sizeBytes, 24067796);
    expect(u.sha256, 'cc783ebb9f');
    expect(u.notes, contains('Bazar items'));
  });

  test('other phones, or no arm64 file, get the universal APK', () {
    expect(
      parseRelease(
        _release('v1.3.0'),
        current: '1.2.1',
        arm64: false,
      )!.downloadUrl,
      endsWith('/poyshik.apk'),
    );
    expect(
      parseRelease(
        _release('v1.3.0', withArm64: false),
        current: '1.2.1',
        arm64: true,
      )!.downloadUrl,
      endsWith('/poyshik.apk'),
    );
  });

  test('the same or an older release is not an update', () {
    expect(
      parseRelease(_release('v1.2.1'), current: '1.2.1', arm64: true),
      isNull,
    );
    expect(
      parseRelease(_release('v1.1.0'), current: '1.2.1', arm64: true),
      isNull,
    );
    expect(
      parseRelease(
        {'tag_name': 'v9.0.0', 'assets': <Object>[]},
        current: '1.2.1',
        arm64: true,
      ),
      isNull,
    );
  });
}
