import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// A backup file in the app's private Drive folder.
typedef DriveFile = ({
  String id,
  String name,
  DateTime createdAt,
  int size,
  bool encrypted,
});

/// Drive said no, or the network failed.
class DriveException implements Exception {
  const DriveException(this.message, {this.unauthorized = false});
  final String message;

  /// The access token was refused (expired or revoked).
  final bool unauthorized;

  @override
  String toString() => 'DriveException: $message';
}

/// The few Drive v3 calls Poyshik needs, all in the hidden app data
/// folder: Poyshik can't see the user's other Drive files, and the user
/// can't see (or accidentally delete) these, only remove them all from
/// Drive's "Manage apps".
class DriveClient {
  DriveClient(this._http, this._token);

  final http.Client _http;
  final String _token;

  static const _api = 'https://www.googleapis.com/drive/v3/files';
  static const _upload = 'https://www.googleapis.com/upload/drive/v3/files';

  Map<String, String> get _auth => {'Authorization': 'Bearer $_token'};

  void _check(http.BaseResponse r, String what) {
    if (r.statusCode >= 200 && r.statusCode < 300) return;
    throw DriveException(
      '$what failed (${r.statusCode})',
      unauthorized: r.statusCode == 401,
    );
  }

  /// Poyshik backups, newest first.
  Future<List<DriveFile>> list() async {
    final uri = Uri.parse(_api).replace(
      queryParameters: {
        'spaces': 'appDataFolder',
        'q': "appProperties has { key='poyshik' and value='1' } and trashed=false",
        'orderBy': 'createdTime desc',
        'pageSize': '100',
        'fields': 'files(id,name,createdTime,size,appProperties)',
      },
    );
    final r = await _http.get(uri, headers: _auth);
    _check(r, 'Listing backups');
    final files = (jsonDecode(r.body) as Map<String, dynamic>)['files'];
    return [
      for (final f in (files as List? ?? const []).cast<Map<String, dynamic>>())
        (
          id: f['id'] as String,
          name: f['name'] as String? ?? '',
          createdAt:
              DateTime.tryParse('${f['createdTime']}')?.toLocal() ??
              DateTime(1970),
          size: int.tryParse('${f['size']}') ?? 0,
          encrypted:
              (f['appProperties'] as Map<String, dynamic>?)?['encrypted'] ==
              '1',
        ),
    ];
  }

  Future<void> create(
    String name,
    Uint8List bytes, {
    required bool encrypted,
  }) async {
    const boundary = 'poyshik-backup-boundary';
    final meta = jsonEncode({
      'name': name,
      'parents': ['appDataFolder'],
      'mimeType': 'application/json',
      'appProperties': {'poyshik': '1', 'encrypted': encrypted ? '1' : '0'},
    });
    final body = BytesBuilder(copy: false)
      ..add(
        utf8.encode(
          '--$boundary\r\n'
          'Content-Type: application/json; charset=UTF-8\r\n\r\n'
          '$meta\r\n'
          '--$boundary\r\n'
          'Content-Type: application/json\r\n\r\n',
        ),
      )
      ..add(bytes)
      ..add(utf8.encode('\r\n--$boundary--\r\n'));
    final r = await _http.post(
      Uri.parse('$_upload?uploadType=multipart&fields=id'),
      headers: {
        ..._auth,
        'Content-Type': 'multipart/related; boundary=$boundary',
      },
      body: body.takeBytes(),
    );
    _check(r, 'Uploading');
  }

  Future<Uint8List> download(String id) async {
    final r = await _http.get(Uri.parse('$_api/$id?alt=media'), headers: _auth);
    _check(r, 'Downloading');
    return r.bodyBytes;
  }

  Future<void> delete(String id) async {
    final r = await _http.delete(Uri.parse('$_api/$id'), headers: _auth);
    if (r.statusCode == 404) return; // already gone
    _check(r, 'Deleting');
  }
}
