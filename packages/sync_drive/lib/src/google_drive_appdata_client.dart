import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:vault_model/vault_model.dart';

import 'sync_exceptions.dart';
import 'sync_status.dart';

/// Callback returning a fresh OAuth 2.0 Bearer token with ONLY `drive.appdata` scope.
typedef AccessTokenProvider = Future<String?> Function();

/// Lightweight Google Drive REST API v3 client restricted strictly to `appDataFolder`.
///
/// Security guarantees:
/// - Requests only `https://www.googleapis.com/auth/drive.appdata` scope.
/// - Touches only one hidden file: `talachabi-vault.json` inside `spaces=appDataFolder`.
/// - Enforces optimistic concurrency with HTTP `If-Match` (returns `SyncConflictException` on 412).
/// - Never logs bearer tokens or encrypted vault payloads.
class GoogleDriveAppDataClient implements DriveVaultSyncClient {
  GoogleDriveAppDataClient({
    required AccessTokenProvider accessTokenProvider,
    http.Client? httpClient,
    this.requestTimeout = const Duration(seconds: 45),
  })  : _accessTokenProvider = accessTokenProvider,
        _http = httpClient ?? http.Client();

  /// Required OAuth scope (Spec Section 3.4: `drive.appdata` ONLY).
  static const String driveAppDataScope =
      'https://www.googleapis.com/auth/drive.appdata';

  static const String vaultFileName = 'talachabi-vault.json';
  static const String _filesBaseUrl = 'https://www.googleapis.com/drive/v3/files';
  static const String _uploadBaseUrl =
      'https://www.googleapis.com/upload/drive/v3/files';

  final AccessTokenProvider _accessTokenProvider;
  final http.Client _http;
  final Duration requestTimeout;

  Future<Map<String, String>> _authHeaders({
    Map<String, String>? extra,
  }) async {
    final token = await _accessTokenProvider();
    if (token == null || token.isEmpty) {
      throw const SyncAuthException();
    }
    return {
      HttpHeaders.authorizationHeader: 'Bearer $token',
      ...?extra,
    };
  }

  Future<({String id, String? headRevisionId})?> _findVaultFile() async {
    final uri = Uri.parse(_filesBaseUrl).replace(
      queryParameters: const {
        'spaces': 'appDataFolder',
        'q': "name='$vaultFileName' and trashed=false",
        'fields': 'files(id,name,headRevisionId,modifiedTime,size)',
        'orderBy': 'modifiedTime desc',
        'pageSize': '20',
      },
    );

    final response = await _send(() async {
      return _http
          .get(uri, headers: await _authHeaders())
          .timeout(requestTimeout);
    });

    _throwIfError(response);
    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    final files = decoded['files'] as List<dynamic>? ?? const <dynamic>[];
    if (files.isEmpty) return null;

    // DECISION: Drive `appDataFolder` permits duplicate filenames if two devices
    // create `talachabi-vault.json` concurrently. Prefer the largest file (real
    // populated vault over an accidental empty 380-byte vault), breaking ties by
    // newest `modifiedTime` (already sorted desc by Drive).
    Map<String, dynamic> chosen = files.first as Map<String, dynamic>;
    var bestSize = int.tryParse('${chosen['size'] ?? 0}') ?? 0;
    for (final raw in files.skip(1)) {
      final candidate = raw as Map<String, dynamic>;
      final size = int.tryParse('${candidate['size'] ?? 0}') ?? 0;
      if (size > bestSize) {
        chosen = candidate;
        bestSize = size;
      }
    }

    return (
      id: chosen['id'] as String,
      headRevisionId: chosen['headRevisionId'] as String?,
    );
  }

  @override
  Future<RemoteVaultSnapshot?> downloadVault() async {
    final found = await _findVaultFile();
    if (found == null) return null;

    final uri = Uri.parse('$_filesBaseUrl/${Uri.encodeComponent(found.id)}')
        .replace(queryParameters: const {'alt': 'media'});

    final response = await _send(() async {
      return _http
          .get(uri, headers: await _authHeaders())
          .timeout(requestTimeout);
    });

    if (response.statusCode == 404) return null;
    _throwIfError(response);

    final VaultEnvelope envelope;
    try {
      envelope = VaultEnvelope.fromJsonString(response.body);
    } on FormatException {
      throw const SyncRemoteCorruptedException(
        'Remote talachabi-vault.json is malformed.',
      );
    } catch (_) {
      throw const SyncRemoteCorruptedException(
        'Remote talachabi-vault.json could not be parsed.',
      );
    }

    // DECISION: Prefer the HTTP ETag response header for Drive optimistic locking;
    // fall back to Drive `headRevisionId` if a proxy omits the ETag header.
    final etag = response.headers['etag'] ?? found.headRevisionId ?? '';
    return RemoteVaultSnapshot(
      fileId: found.id,
      etag: etag,
      envelope: envelope,
    );
  }

  @override
  Future<({String fileId, String etag})> uploadVault({
    required VaultEnvelope envelope,
    String? knownFileId,
    String? expectedEtag,
  }) async {
    final jsonPayload = envelope.toJsonString();
    final targetFileId = knownFileId ?? (await _findVaultFile())?.id;

    if (targetFileId == null) {
      return _createNewFile(jsonPayload);
    }
    return _updateExistingFile(
      fileId: targetFileId,
      jsonPayload: jsonPayload,
      expectedEtag: expectedEtag,
    );
  }

  Future<({String fileId, String etag})> _createNewFile(
    String jsonPayload,
  ) async {
    const boundary = 'talachabi_multipart_v1';
    final metadataJson = jsonEncode({
      'name': vaultFileName,
      'parents': ['appDataFolder'],
      'mimeType': 'application/json',
    });

    final body = '--$boundary\r\n'
        'Content-Type: application/json; charset=UTF-8\r\n\r\n'
        '$metadataJson\r\n'
        '--$boundary\r\n'
        'Content-Type: application/json; charset=UTF-8\r\n\r\n'
        '$jsonPayload\r\n'
        '--$boundary--';

    final uri = Uri.parse(_uploadBaseUrl).replace(
      queryParameters: const {
        'uploadType': 'multipart',
        'fields': 'id,headRevisionId',
      },
    );

    final response = await _send(() async {
      return _http
          .post(
            uri,
            headers: await _authHeaders(
              extra: {
                HttpHeaders.contentTypeHeader:
                    'multipart/related; boundary=$boundary',
              },
            ),
            body: utf8.encode(body),
          )
          .timeout(requestTimeout);
    });

    _throwIfError(response);
    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    final id = decoded['id'] as String;
    final etag =
        response.headers['etag'] ?? (decoded['headRevisionId'] as String? ?? '');
    return (fileId: id, etag: etag);
  }

  Future<({String fileId, String etag})> _updateExistingFile({
    required String fileId,
    required String jsonPayload,
    String? expectedEtag,
  }) async {
    final uri =
        Uri.parse('$_uploadBaseUrl/${Uri.encodeComponent(fileId)}').replace(
      queryParameters: const {
        'uploadType': 'media',
        'fields': 'id,headRevisionId',
      },
    );

    // DECISION: Google Drive REST API v3 only honors HTTP `If-Match` when given
    // a genuine HTTP ETag (`"..."` or `W/"..."`). Sending a raw `headRevisionId`
    // in `If-Match` causes Drive v3 to reject PATCH requests with HTTP 400/412.
    final isRealHttpEtag = expectedEtag != null &&
        (expectedEtag.startsWith('"') || expectedEtag.startsWith('W/"'));
    final extraHeaders = <String, String>{
      HttpHeaders.contentTypeHeader: 'application/json; charset=UTF-8',
      if (isRealHttpEtag) HttpHeaders.ifMatchHeader: expectedEtag,
    };

    final response = await _send(() async {
      return _http
          .patch(
            uri,
            headers: await _authHeaders(extra: extraHeaders),
            body: utf8.encode(jsonPayload),
          )
          .timeout(requestTimeout);
    });

    _throwIfError(response);
    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    final id = decoded['id'] as String? ?? fileId;
    final etag =
        response.headers['etag'] ?? (decoded['headRevisionId'] as String? ?? '');
    return (fileId: id, etag: etag);
  }

  Future<http.Response> _send(Future<http.Response> Function() request) async {
    try {
      return await request();
    } on SocketException {
      throw const SyncOfflineException();
    } on TimeoutException {
      throw const SyncOfflineException('Google Drive request timed out.');
    } on http.ClientException {
      throw const SyncOfflineException();
    }
  }

  void _throwIfError(http.Response response) {
    final code = response.statusCode;
    if (code >= 200 && code < 300) return;
    if (code == 401 || code == 403) {
      throw const SyncAuthException();
    }
    if (code == 412) {
      throw const SyncConflictException();
    }
    throw SyncServerException(code);
  }
}
