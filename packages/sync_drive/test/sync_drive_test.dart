import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sync_drive/sync_drive.dart';
import 'package:test/test.dart';
import 'package:vault_model/vault_model.dart';

VaultEnvelope _sampleEnvelope({
  List<EncryptedVaultItem> items = const [],
  String pwCt = 'pw-ct-v1',
}) {
  return VaultEnvelope(
    v: 1,
    kdf: const EnvelopeKdfHeader(
      alg: 'argon2id',
      saltB64: 'AQIDBAUGBwgJCgsMDQ4PEA==',
      mem: 65536,
      iter: 3,
      par: 1,
    ),
    wrappedByPassword: EnvelopeCipherBlob(
      nonceB64: 'ICEiIyQlJicoKSorLC0uLzAxMjM0NTY3',
      ctB64: pwCt,
    ),
    wrappedByRecovery: const EnvelopeCipherBlob(
      nonceB64: 'QEFCQ0RFRkdISUpLTE1OT1BRUlNUVVZX',
      ctB64: 'rec-ct-v1',
    ),
    items: items,
  );
}

EncryptedVaultItem _item(
  String id, {
  required int rev,
  required int updatedAt,
  bool deleted = false,
  String ct = 'ct',
}) {
  return EncryptedVaultItem(
    id: id,
    rev: rev,
    updatedAt: updatedAt,
    deleted: deleted,
    nonceB64: 'nonce-$id-$rev',
    ctB64: ct,
  );
}

/// In-memory fake Drive `appDataFolder` server with strict ETag optimistic locking.
class FakeCloudDriveClient implements DriveVaultSyncClient {
  String? _fileId;
  int _etagCounter = 0;
  String _etag = '';
  VaultEnvelope? _stored;

  /// Optional callback invoked once right before an upload check to simulate
  /// another device uploading concurrently and triggering HTTP 412.
  void Function()? onBeforeNextUpload;

  VaultEnvelope? get storedEnvelope => _stored;
  int uploadAttempts = 0;

  void seedRemote(VaultEnvelope envelope) {
    _fileId ??= 'file-1';
    _etagCounter++;
    _etag = '"etag-$_etagCounter"';
    _stored = envelope;
  }

  @override
  Future<RemoteVaultSnapshot?> downloadVault() async {
    if (_stored == null || _fileId == null) return null;
    return RemoteVaultSnapshot(
      fileId: _fileId!,
      etag: _etag,
      envelope: _stored!,
    );
  }

  @override
  Future<({String fileId, String etag})> uploadVault({
    required VaultEnvelope envelope,
    String? knownFileId,
    String? expectedEtag,
  }) async {
    uploadAttempts++;
    final hook = onBeforeNextUpload;
    if (hook != null) {
      onBeforeNextUpload = null;
      hook();
    }

    if (_stored != null && expectedEtag != null && expectedEtag != _etag) {
      throw const SyncConflictException();
    }

    _fileId ??= 'file-1';
    _etagCounter++;
    _etag = '"etag-$_etagCounter"';
    _stored = envelope;
    return (fileId: _fileId!, etag: _etag);
  }
}

void main() {
  group('SyncStatus', () {
    test('defaults to localOnly and tracks signed-in state', () {
      const status = SyncStatus();
      expect(status.state, equals(SyncState.localOnly));
      expect(status.isSignedIn, isFalse);

      final signedIn = status.copyWith(
        state: SyncState.synced,
        accountEmail: 'user@example.com',
      );
      expect(signedIn.isSignedIn, isTrue);
      expect(signedIn.accountEmail, equals('user@example.com'));
    });
  });

  group('GoogleDriveAppDataClient (HTTP protocol)', () {
    test('creates new file in appDataFolder when none exists', () async {
      var listCalled = false;
      var multipartCalled = false;

      final mockHttp = MockClient((request) async {
        expect(request.headers['authorization'], equals('Bearer test-token'));
        if (request.method == 'GET' &&
            request.url.path.endsWith('/drive/v3/files')) {
          listCalled = true;
          expect(request.url.queryParameters['spaces'], equals('appDataFolder'));
          return http.Response(jsonEncode({'files': <dynamic>[]}), 200);
        }
        if (request.method == 'POST' &&
            request.url.path.endsWith('/upload/drive/v3/files')) {
          multipartCalled = true;
          expect(request.url.queryParameters['uploadType'], equals('multipart'));
          expect(request.body, contains('"appDataFolder"'));
          expect(request.body, contains('"talachabi-vault.json"'));
          return http.Response(
            jsonEncode({'id': 'drive-file-42', 'headRevisionId': 'rev-1'}),
            200,
            headers: {'etag': '"etag-1"'},
          );
        }
        return http.Response('unexpected', 500);
      });

      final client = GoogleDriveAppDataClient(
        accessTokenProvider: () async => 'test-token',
        httpClient: mockHttp,
      );

      final result = await client.uploadVault(envelope: _sampleEnvelope());
      expect(listCalled, isTrue);
      expect(multipartCalled, isTrue);
      expect(result.fileId, equals('drive-file-42'));
      expect(result.etag, equals('"etag-1"'));
    });

    test('downloads vault with ETag and updates using If-Match header', () async {
      final env = _sampleEnvelope(
        items: [_item('i1', rev: 1, updatedAt: 1000, ct: 'cipher-1')],
      );
      String? capturedIfMatch;

      final mockHttp = MockClient((request) async {
        if (request.method == 'GET' &&
            request.url.path.endsWith('/drive/v3/files')) {
          return http.Response(
            jsonEncode({
              'files': [
                {'id': 'fid-9', 'name': 'talachabi-vault.json', 'headRevisionId': 'r1'},
              ],
            }),
            200,
          );
        }
        if (request.method == 'GET' &&
            request.url.path.endsWith('/drive/v3/files/fid-9')) {
          expect(request.url.queryParameters['alt'], equals('media'));
          return http.Response(
            env.toJsonString(),
            200,
            headers: {'etag': '"etag-99"'},
          );
        }
        if (request.method == 'PATCH' &&
            request.url.path.endsWith('/upload/drive/v3/files/fid-9')) {
          capturedIfMatch = request.headers['if-match'];
          return http.Response(
            jsonEncode({'id': 'fid-9', 'headRevisionId': 'r2'}),
            200,
            headers: {'etag': '"etag-100"'},
          );
        }
        return http.Response('unexpected', 500);
      });

      final client = GoogleDriveAppDataClient(
        accessTokenProvider: () async => 'token-ok',
        httpClient: mockHttp,
      );

      final downloaded = await client.downloadVault();
      expect(downloaded, isNotNull);
      expect(downloaded!.fileId, equals('fid-9'));
      expect(downloaded.etag, equals('"etag-99"'));
      expect(downloaded.envelope.items.single.id, equals('i1'));

      final updated = await client.uploadVault(
        envelope: env,
        knownFileId: downloaded.fileId,
        expectedEtag: downloaded.etag,
      );
      expect(capturedIfMatch, equals('"etag-99"'));
      expect(updated.etag, equals('"etag-100"'));
    });

    test('maps HTTP 412 to SyncConflictException, 401 to SyncAuthException, and SocketException to SyncOfflineException', () async {
      final client412 = GoogleDriveAppDataClient(
        accessTokenProvider: () async => 'tok',
        httpClient: MockClient((_) async => http.Response('conflict', 412)),
      );
      await expectLater(
        client412.uploadVault(
          envelope: _sampleEnvelope(),
          knownFileId: 'fid-1',
          expectedEtag: '"old"',
        ),
        throwsA(isA<SyncConflictException>()),
      );

      final client401 = GoogleDriveAppDataClient(
        accessTokenProvider: () async => 'expired',
        httpClient: MockClient((_) async => http.Response('unauth', 401)),
      );
      await expectLater(
        client401.downloadVault(),
        throwsA(isA<SyncAuthException>()),
      );

      final clientOffline = GoogleDriveAppDataClient(
        accessTokenProvider: () async => 'tok',
        httpClient: MockClient((_) async => throw const SocketException('offline')),
      );
      await expectLater(
        clientOffline.downloadVault(),
        throwsA(isA<SyncOfflineException>()),
      );
    });
  });

  group('VaultSyncEngine (multi-device merge & 412 conflict retry)', () {
    test('Device A uploads, Device B restores, and concurrent offline edits converge identically', () async {
      final cloud = FakeCloudDriveClient();
      final engineA = VaultSyncEngine(client: cloud);
      final engineB = VaultSyncEngine(client: cloud);

      // 1. Device A creates vault with items 1 and 3 and syncs to Drive.
      final deviceAInitial = _sampleEnvelope(items: [
        _item('item-1', rev: 1, updatedAt: 1000, ct: 'initial-1'),
        _item('item-3', rev: 1, updatedAt: 1000, ct: 'initial-3'),
      ]);
      final initialSync = await engineA.sync(localEnvelope: deviceAInitial);
      expect(initialSync.remoteChanged, isTrue);

      // 2. Device B restores vault from Google Drive.
      final restoredSnapshot = await engineB.fetchRemoteForRestore();
      expect(restoredSnapshot, isNotNull);
      var deviceBEnvelope = restoredSnapshot!.envelope;
      var deviceAEnvelope = initialSync.mergedEnvelope;

      // 3. Both devices go OFFLINE and make conflicting/disjoint edits:
      // Device A: updates item-1 (rev 2, t=2000), adds item-2 (rev 1, t=2100).
      deviceAEnvelope = deviceAEnvelope.copyWith(items: [
        _item('item-1', rev: 2, updatedAt: 2000, ct: 'deviceA-edit-1'),
        _item('item-2', rev: 1, updatedAt: 2100, ct: 'deviceA-new-2'),
        _item('item-3', rev: 1, updatedAt: 1000, ct: 'initial-3'),
      ]);
      // Device B: updates item-1 (rev 2, NEWER t=2500 -> wins tie), deletes item-3 (rev 2 tombstone), adds item-4.
      deviceBEnvelope = deviceBEnvelope.copyWith(items: [
        _item('item-1', rev: 2, updatedAt: 2500, ct: 'deviceB-newer-1'),
        _item('item-3', rev: 2, updatedAt: 2600, deleted: true, ct: 'tombstone-3'),
        _item('item-4', rev: 1, updatedAt: 2700, ct: 'deviceB-new-4'),
      ]);

      // 4. Both devices come online and sync.
      final syncA = await engineA.sync(localEnvelope: deviceAEnvelope);
      final syncB = await engineB.sync(localEnvelope: deviceBEnvelope);
      final syncA2 = await engineA.sync(localEnvelope: syncA.mergedEnvelope);

      // 5. All three copies (Device A, Device B, Cloud) converge to identical items!
      final expectedIds = ['item-1', 'item-2', 'item-3', 'item-4'];
      expect(
        syncB.mergedEnvelope.items.map((e) => e.id).toList(),
        equals(expectedIds),
      );
      expect(
        syncA2.mergedEnvelope.items,
        equals(syncB.mergedEnvelope.items),
      );
      expect(
        cloud.storedEnvelope!.items,
        equals(syncB.mergedEnvelope.items),
      );

      final mergedMap = {for (final i in syncB.mergedEnvelope.items) i.id: i};
      expect(mergedMap['item-1']!.ctB64, equals('deviceB-newer-1'));
      expect(mergedMap['item-2']!.ctB64, equals('deviceA-new-2'));
      expect(mergedMap['item-3']!.deleted, isTrue);
      expect(mergedMap['item-4']!.ctB64, equals('deviceB-new-4'));
    });

    test('retries automatically on HTTP 412 conflict without losing concurrent edits', () async {
      final cloud = FakeCloudDriveClient();
      cloud.seedRemote(
        _sampleEnvelope(items: [_item('a', rev: 1, updatedAt: 100, ct: 'v1')]),
      );

      final engine = VaultSyncEngine(client: cloud);
      final localWithB = _sampleEnvelope(items: [
        _item('a', rev: 1, updatedAt: 100, ct: 'v1'),
        _item('b', rev: 1, updatedAt: 200, ct: 'local-b'),
      ]);

      // Right before our first upload, another device sneaks item 'c' into Drive -> triggers 412!
      cloud.onBeforeNextUpload = () {
        cloud.seedRemote(
          _sampleEnvelope(items: [
            _item('a', rev: 1, updatedAt: 100, ct: 'v1'),
            _item('c', rev: 1, updatedAt: 150, ct: 'remote-c'),
          ]),
        );
      };

      final outcome = await engine.sync(localEnvelope: localWithB);
      expect(cloud.uploadAttempts, equals(2));
      expect(
        outcome.mergedEnvelope.items.map((e) => e.id).toList(),
        equals(['a', 'b', 'c']),
      );
      expect(
        cloud.storedEnvelope!.items.map((e) => e.id).toList(),
        equals(['a', 'b', 'c']),
      );
    });

    test('aborts sync cleanly if remoteVerifier rejects tampered remote vault', () async {
      final cloud = FakeCloudDriveClient();
      cloud.seedRemote(_sampleEnvelope());
      final engine = VaultSyncEngine(client: cloud);

      await expectLater(
        engine.sync(
          localEnvelope: _sampleEnvelope(),
          remoteVerifier: (_) async =>
              throw const SyncRemoteCorruptedException('AEAD tag invalid'),
        ),
        throwsA(isA<SyncRemoteCorruptedException>()),
      );
    });
  });
}
