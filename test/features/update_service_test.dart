import 'dart:async';
import 'dart:io';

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
  _failureTests();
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

/// A local stand-in for GitHub: [api] answers the API request, [page]
/// answers the releases page and asset checks.
Future<(HttpServer, UpdateService)> _fakeGitHub({
  required void Function(HttpResponse) api,
  void Function(HttpRequest)? page,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) {
    if (req.uri.path == '/api') {
      api(req.response);
    } else if (page != null) {
      page(req);
    } else {
      req.response.statusCode = 404;
    }
    unawaited(req.response.close());
  });
  final base = 'http://127.0.0.1:${server.port}';
  return (
    server,
    UpdateService(apiUrl: '$base/api', releasesPage: '$base/releases'),
  );
}

void _github403(HttpResponse r) => r
  ..statusCode = 403
  ..write('{"message":"API rate limit exceeded"}');

void _releasesPage(HttpRequest req) {
  final r = req.response; // ignore: close_sinks (closed by _fakeGitHub)
  if (req.uri.path == '/releases/latest') {
    r
      ..statusCode = 302
      ..headers.set('location', 'https://example.test/x/releases/tag/v9.9.9');
  } else if (req.uri.path == '/releases/download/v9.9.9/poyshik.apk') {
    r.contentLength = 0; // HEAD: just say it exists
  } else {
    r.statusCode = 404;
  }
}

void _failureTests() {
  group('when the check fails', () {
    test(
      'GitHub limiting the network falls back to the releases page',
      () async {
        final (server, service) = await _fakeGitHub(
          api: _github403,
          page: _releasesPage,
        );
        addTearDown(server.close);
        final update = await service.check();
        expect(update?.version, '9.9.9');
        expect(
          update?.downloadUrl,
          endsWith('/releases/download/v9.9.9/poyshik.apk'),
        );
        expect(update?.sha256, isNull);
      },
    );

    test('if the fallback fails too, it says GitHub is limiting', () async {
      final (server, service) = await _fakeGitHub(api: _github403);
      addTearDown(server.close);
      await expectLater(
        service.check(),
        throwsA(
          isA<UpdateCheckException>()
              .having((e) => e.problem, 'problem', UpdateProblem.busy)
              .having((e) => e.detail, 'detail', 'HTTP 403'),
        ),
      );
    });

    test('GitHub down says so', () async {
      final (server, service) = await _fakeGitHub(
        api: (r) => r.statusCode = 503,
      );
      addTearDown(server.close);
      await expectLater(
        service.check(),
        throwsA(
          isA<UpdateCheckException>().having(
            (e) => e.problem,
            'problem',
            UpdateProblem.server,
          ),
        ),
      );
    });

    test('a Wi-Fi login page is an unexpected answer, not a crash', () async {
      final (server, service) = await _fakeGitHub(
        api: (r) => r.write('<html>Please log in</html>'),
      );
      addTearDown(server.close);
      await expectLater(
        service.check(),
        throwsA(
          isA<UpdateCheckException>().having(
            (e) => e.problem,
            'problem',
            UpdateProblem.unexpected,
          ),
        ),
      );
    });

    test('nothing listening is "offline"', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final port = server.port;
      await server.close();
      final service = UpdateService(
        apiUrl: 'http://127.0.0.1:$port/api',
        releasesPage: 'http://127.0.0.1:$port/releases',
      );
      await expectLater(
        service.check(),
        throwsA(
          isA<UpdateCheckException>().having(
            (e) => e.problem,
            'problem',
            UpdateProblem.offline,
          ),
        ),
      );
    });

    test('errors are sorted into problems', () {
      expect(
        classifyUpdateError(const HandshakeException('bad cert')).problem,
        UpdateProblem.secure,
      );
      expect(
        classifyUpdateError(TimeoutException('x')).problem,
        UpdateProblem.slow,
      );
      expect(statusError(429).problem, UpdateProblem.busy);
      expect(statusError(404).problem, UpdateProblem.unexpected);
    });
  });
}
