import 'dart:convert';
import 'dart:typed_data';

import 'package:core_crypto/core_crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sodium/sodium_sumo.dart';
import 'package:talachabi/data/services/qr_pairing_service.dart';
import 'package:vault_model/vault_model.dart';

import 'test_helpers.dart';

void main() {
  late SodiumSumo sodium;
  late CoreCrypto crypto;

  setUpAll(() async {
    sodium = await loadFlutterTestSodium();
    crypto = CoreCrypto(sodium);
  });

  test('QR pairing URI round-trips and transfers encrypted vault end-to-end with burn-after-reading', () async {
    final relayStore = <String, Map<String, dynamic>>{};
    var deletedAfterRead = false;

    final mockHttp = MockClient((req) async {
      if (req.method == 'POST' && req.url.path.endsWith('/qr_pairing')) {
        final docId = req.url.queryParameters['documentId']!;
        relayStore[docId] = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(jsonEncode(relayStore[docId]), 200);
      }
      if (req.method == 'GET') {
        final docId = req.url.pathSegments.last;
        final doc = relayStore[docId];
        if (doc == null) return http.Response('{}', 404);
        return http.Response(jsonEncode(doc), 200);
      }
      if (req.method == 'DELETE') {
        final docId = req.url.pathSegments.last;
        relayStore.remove(docId);
        deletedAfterRead = true;
        return http.Response('{}', 200);
      }
      return http.Response('unexpected', 400);
    });

    final service = QrPairingService(crypto: crypto, httpClient: mockHttp);

    // 1. Target Device creates QR session
    final session = service.createSession(deviceLabel: 'Windows Desktop');
    final qrUri = session.toQrUri();
    expect(qrUri, startsWith('talachabi://pair?'));

    // Before mobile scans, polling returns null cleanly
    expect(await service.pollOnce(session), isNull);

    // 2. Mobile scans QR URI
    final parsed = QrPairingRequest.tryParse(qrUri);
    expect(parsed, isNotNull);
    expect(parsed!.deviceLabel, equals('Windows Desktop'));
    expect(parsed.sessionId, equals(session.sessionId));

    // Create a sample encrypted vault envelope + VK on Mobile
    final vk = crypto.generateVaultKey();
    final salt = crypto.generateSalt();
    final kek = crypto.deriveKek(
      masterPassword: 'TestMasterPassword!2026',
      params: KdfParams(salt: salt, memKiB: 8192, iter: 2),
      allowTestParams: true,
    );
    final recBytes = crypto.generateRecoveryKeyBytes();
    final pwWrap = crypto.wrapVaultKeyWithPassword(vaultKey: vk, kek: kek);
    final recWrap = crypto.wrapVaultKeyWithRecoveryKey(
      vaultKey: vk,
      recoveryKeyBytes: recBytes,
    );
    final envelope = VaultEnvelope(
      v: 1,
      kdf: EnvelopeKdfHeader(
        alg: 'argon2id',
        saltB64: base64Encode(salt),
        mem: 8192,
        iter: 2,
        par: 1,
      ),
      wrappedByPassword: EnvelopeCipherBlob(
        nonceB64: base64Encode(pwWrap.nonce),
        ctB64: base64Encode(pwWrap.ciphertext),
      ),
      wrappedByRecovery: EnvelopeCipherBlob(
        nonceB64: base64Encode(recWrap.nonce),
        ctB64: base64Encode(recWrap.ciphertext),
      ),
      items: const [],
    );

    // 3. Mobile approves pairing (uploads ONLY X25519 sealed encrypted envelope + syncRoomId; never raw VK!)
    final roomId = crypto.generatePairingSessionId();
    await service.approvePairing(
      request: parsed,
      envelope: envelope,
      syncRoomId: roomId,
      accountEmail: 'user@example.com',
    );
    final storedDoc = relayStore[session.sessionId]!;
    final ct = (storedDoc['fields']['ct']['stringValue']) as String;
    expect(ct, isNot(contains('user@example.com')));

    // 4. Target Device polls, receives & unseals encrypted envelope + syncRoomId, and burns relay doc immediately
    final transfer = await service.pollOnce(session);
    expect(transfer, isNotNull);
    expect(deletedAfterRead, isTrue);
    expect(transfer!.deviceId, equals(session.sessionId));
    expect(transfer.syncRoomId, equals(roomId));
    expect(transfer.accountEmail, equals('user@example.com'));
    expect(transfer.vaultKey, isNull);
    expect(transfer.envelope.kdf.saltB64, equals(envelope.kdf.saltB64));

    vk.dispose();
    kek.dispose();
    zeroBytes(Uint8List.fromList(recBytes));
    session.dispose();
  });

  test('QrPairingRequest.tryParse rejects invalid URIs and extracts embedded URIs', () {
    expect(QrPairingRequest.tryParse('https://evil.example'), isNull);
    expect(QrPairingRequest.tryParse('talachabi://pair?v=1&s=short&pk=abc'), isNull);

    final session = QrPairingService(crypto: crypto).createSession(
      deviceLabel: 'Chrome Extension',
    );
    try {
      final wrapped = 'Scan this: "${session.toQrUri()}" \n';
      final parsed = QrPairingRequest.tryParse(wrapped);
      expect(parsed, isNotNull);
      expect(parsed!.sessionId, equals(session.sessionId));
      expect(parsed.deviceLabel, equals('Chrome Extension'));
    } finally {
      session.dispose();
    }
  });

  test('Remote device revocation publishes marker, checks true once, and burns after read', () async {
    final revStore = <String, Map<String, dynamic>>{};
    var deletedAfterRead = false;

    final mockHttp = MockClient((req) async {
      if (req.method == 'POST' && req.url.path.endsWith('/device_revocations')) {
        final docId = req.url.queryParameters['documentId']!;
        revStore[docId] = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(jsonEncode(revStore[docId]), 200);
      }
      if (req.method == 'GET' && req.url.path.contains('/device_revocations/')) {
        final docId = req.url.pathSegments.last;
        final doc = revStore[docId];
        if (doc == null) return http.Response('{}', 404);
        return http.Response(jsonEncode(doc), 200);
      }
      if (req.method == 'DELETE' && req.url.path.contains('/device_revocations/')) {
        final docId = req.url.pathSegments.last;
        revStore.remove(docId);
        deletedAfterRead = true;
        return http.Response('{}', 200);
      }
      return http.Response('unexpected', 400);
    });

    final service = QrPairingService(crypto: crypto, httpClient: mockHttp);
    final deviceId = crypto.generatePairingSessionId();

    expect(await service.checkOwnDeviceRevoked(deviceId), isFalse);
    await service.revokeLinkedDevice(deviceId);
    expect(await service.checkOwnDeviceRevoked(deviceId), isTrue);
    expect(deletedAfterRead, isTrue);
    expect(await service.checkOwnDeviceRevoked(deviceId), isFalse);
    expect(QrPairingService.maxLinkedDevices, equals(4));
  });
}
