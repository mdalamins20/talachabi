import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:core_crypto/core_crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:sodium/sodium_sumo.dart';
import 'package:vault_model/vault_model.dart';

/// Parsed pairing request scanned from a Target Device's QR code.
@immutable
class QrPairingRequest {
  const QrPairingRequest({
    required this.sessionId,
    required this.publicKeyBytes,
    required this.deviceLabel,
  });

  final String sessionId;
  final Uint8List publicKeyBytes;
  final String deviceLabel;

  /// Parses `talachabi://pair?v=1&s=<sessionId>&pk=<b64url>&d=<device>` cleanly.
  static QrPairingRequest? tryParse(String raw) {
    final trimmed = raw.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.scheme != 'talachabi' || uri.host != 'pair') {
      return null;
    }
    if (uri.queryParameters['v'] != '1') return null;
    final sessionId = uri.queryParameters['s']?.trim() ?? '';
    final pkB64Url = uri.queryParameters['pk']?.trim() ?? '';
    final deviceLabel = uri.queryParameters['d']?.trim() ?? 'Talachabi Device';

    if (sessionId.length < 24 ||
        sessionId.length > 64 ||
        !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(sessionId)) {
      return null;
    }
    if (pkB64Url.isEmpty) return null;

    try {
      final normalized = base64Url.normalize(pkB64Url);
      final pkBytes = base64Url.decode(normalized);
      if (pkBytes.length != 32) return null;
      return QrPairingRequest(
        sessionId: sessionId,
        publicKeyBytes: Uint8List.fromList(pkBytes),
        deviceLabel: deviceLabel.isEmpty ? 'Talachabi Device' : deviceLabel,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Active QR pairing session owned by a Target Device waiting to be linked.
class QrPairingSession {
  QrPairingSession({
    required this.sessionId,
    required this.keyPair,
    required this.deviceLabel,
    required this.expiresAtUtc,
  });

  final String sessionId;
  final KeyPair keyPair;
  final String deviceLabel;
  final DateTime expiresAtUtc;

  bool get isExpired => DateTime.now().toUtc().isAfter(expiresAtUtc);

  String toQrUri() {
    final pkB64Url = base64UrlEncode(keyPair.publicKey).replaceAll('=', '');
    return Uri(
      scheme: 'talachabi',
      host: 'pair',
      queryParameters: <String, String>{
        'v': '1',
        's': sessionId,
        'pk': pkB64Url,
        'd': deviceLabel,
      },
    ).toString();
  }

  void dispose() {
    keyPair.secretKey.dispose();
  }
}

/// Unsealed vault payload delivered over the zero-knowledge QR pairing relay.
class PairedVaultTransfer {
  const PairedVaultTransfer({
    required this.envelope,
    required this.vaultKey,
    this.accountEmail,
  });

  final VaultEnvelope envelope;
  final SecureKey vaultKey;
  final String? accountEmail;
}

/// Zero-knowledge WhatsApp-style QR Device Pairing service.
///
/// Security guarantees:
/// - Target device generates a one-time ephemeral X25519 keypair in RAM.
/// - Mobile approver encrypts `{envelope, vkB64}` using `libsodium crypto_box_seal`
///   to the target's public key before sending to the ephemeral Firestore relay.
/// - Relay stores ONLY ciphertext with a 3-minute TTL and is deleted immediately
///   upon receipt (burn-after-reading). Zero plaintext ever leaves the device.
class QrPairingService {
  QrPairingService({
    required CoreCrypto crypto,
    http.Client? httpClient,
    String projectId = defaultFirebaseProjectId,
  })  : _crypto = crypto,
        _http = httpClient ?? http.Client(),
        _projectId = projectId;

  static const String defaultFirebaseProjectId = 'talachabi-vault-2026';
  static const Duration sessionTtl = Duration(minutes: 3);
  static const MethodChannel _scannerChannel =
      MethodChannel('com.talachabi/qr_scanner');

  final CoreCrypto _crypto;
  final http.Client _http;
  final String _projectId;

  String get _collectionBaseUrl =>
      'https://firestore.googleapis.com/v1/projects/$_projectId/databases/(default)/documents/qr_pairing';

  static String currentDeviceLabel() {
    if (kIsWeb) return 'Talachabi Web';
    if (Platform.isWindows) return 'Windows Desktop';
    if (Platform.isMacOS) return 'macOS Desktop';
    if (Platform.isLinux) return 'Linux Desktop';
    if (Platform.isAndroid) return 'Android Phone';
    if (Platform.isIOS) return 'iPhone / iPad';
    return 'Talachabi Device';
  }

  /// Creates a fresh one-time QR pairing session with an ephemeral X25519 keypair.
  QrPairingSession createSession({String? deviceLabel}) {
    final sessionId = _crypto.generatePairingSessionId();
    final keyPair = _crypto.generateEphemeralBoxKeyPair();
    return QrPairingSession(
      sessionId: sessionId,
      keyPair: keyPair,
      deviceLabel: deviceLabel ?? currentDeviceLabel(),
      expiresAtUtc: DateTime.now().toUtc().add(sessionTtl),
    );
  }

  /// Opens the native Android ZXing camera QR scanner (returns scanned URI or null if cancelled).
  Future<String?> scanQrWithNativeCamera() async {
    try {
      return await _scannerChannel.invokeMethod<String>('scanQrCode');
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// Mobile Approver: Seals the current encrypted vault + active Vault Key to the
  /// target device's ephemeral X25519 public key and publishes ONLY ciphertext to the relay.
  Future<void> approvePairing({
    required QrPairingRequest request,
    required VaultEnvelope envelope,
    required SecureKey vaultKey,
    String? accountEmail,
  }) async {
    final vkBytes = vaultKey.extractBytes();
    final String payloadJson;
    try {
      payloadJson = jsonEncode(<String, dynamic>{
        'v': 1,
        'envelope': envelope.toJson(),
        'vkB64': base64Encode(vkBytes),
        if (accountEmail != null && accountEmail.isNotEmpty)
          'accountEmail': accountEmail,
      });
    } finally {
      zeroBytes(vkBytes);
    }

    final sealedCt = _crypto.sealPendingJson(
      publicKey: request.publicKeyBytes,
      jsonPayload: payloadJson,
    );

    final expiresAtIso =
        DateTime.now().toUtc().add(sessionTtl).toIso8601String();
    final uri = Uri.parse(
      '$_collectionBaseUrl?documentId=${Uri.encodeQueryComponent(request.sessionId)}',
    );
    final body = jsonEncode(<String, dynamic>{
      'fields': <String, dynamic>{
        'v': <String, dynamic>{'integerValue': '1'},
        'ct': <String, dynamic>{'stringValue': sealedCt},
        'expiresAt': <String, dynamic>{'timestampValue': expiresAtIso},
      },
    });

    final res = await _http
        .post(
          uri,
          headers: const {'Content-Type': 'application/json'},
          body: body,
        )
        .timeout(const Duration(seconds: 12));

    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw HttpException(
        'Pairing relay upload failed (${res.statusCode}).',
        uri: uri,
      );
    }
  }

  /// Target Device: Polls once for a sealed pairing payload. If present, immediately
  /// deletes the relay document (burn-after-reading) and unseals in RAM.
  Future<PairedVaultTransfer?> pollOnce(QrPairingSession session) async {
    if (session.isExpired) return null;
    final uri = Uri.parse(
      '$_collectionBaseUrl/${Uri.encodeComponent(session.sessionId)}',
    );
    final res = await _http.get(uri).timeout(const Duration(seconds: 8));
    if (res.statusCode == 404) return null;
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw HttpException(
        'Pairing relay poll failed (${res.statusCode}).',
        uri: uri,
      );
    }

    // Burn-after-reading immediately (await best-effort delete so ciphertext is purged promptly).
    try {
      await _http.delete(uri).timeout(const Duration(seconds: 4));
    } catch (_) {
      // Non-fatal: Firestore 5-minute TTL rule still expires the ciphertext automatically.
    }

    final decoded = jsonDecode(res.body) as Map<String, dynamic>;
    final fields = decoded['fields'] as Map<String, dynamic>?;
    final ct = (fields?['ct'] as Map<String, dynamic>?)?['stringValue']
        as String?;
    if (ct == null || ct.isEmpty) return null;

    final plainJson = _crypto.unsealWithKeyPair(
      keyPair: session.keyPair,
      base64Ciphertext: ct,
    );
    final payload = jsonDecode(plainJson) as Map<String, dynamic>;
    final envJson = payload['envelope'] as Map<String, dynamic>?;
    final vkB64 = payload['vkB64'] as String?;
    if (envJson == null || vkB64 == null || vkB64.isEmpty) {
      throw const FormatException('Incomplete paired vault payload.');
    }

    final envelope = VaultEnvelope.fromJson(envJson);
    final rawVk = Uint8List.fromList(base64Decode(vkB64));
    final secureVk = _crypto.secureKeyFromBytes(rawVk, zeroSource: true);

    return PairedVaultTransfer(
      envelope: envelope,
      vaultKey: secureVk,
      accountEmail: payload['accountEmail'] as String?,
    );
  }
}
