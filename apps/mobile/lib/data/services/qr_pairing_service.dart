import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:core_crypto/core_crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:sodium/sodium_sumo.dart';
import 'package:vault_model/vault_model.dart';

import 'local_vault_storage.dart';

/// Represents a device currently linked to this phone via WhatsApp-style QR login.
@immutable
class LinkedDeviceRecord {
  const LinkedDeviceRecord({
    required this.deviceId,
    required this.deviceLabel,
    required this.linkedAtEpochSec,
  });

  final String deviceId;
  final String deviceLabel;
  final int linkedAtEpochSec;

  Map<String, dynamic> toJson() => {
        'deviceId': deviceId,
        'deviceLabel': deviceLabel,
        'linkedAtEpochSec': linkedAtEpochSec,
      };

  factory LinkedDeviceRecord.fromJson(Map<String, dynamic> json) {
    return LinkedDeviceRecord(
      deviceId: (json['deviceId'] as String? ?? '').trim(),
      deviceLabel: (json['deviceLabel'] as String? ?? 'Talachabi Device').trim(),
      linkedAtEpochSec: (json['linkedAtEpochSec'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Typed exception from the native Android QR camera scanner.
class QrScannerException implements Exception {
  const QrScannerException(this.code, this.message);

  final String code;
  final String message;

  bool get isPermissionError =>
      code == 'camera_permission_denied' ||
      code == 'camera_permission_permanently_denied';

  @override
  String toString() => message;
}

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

  /// Parses `talachabi://pair?v=1&s=<sessionId>&pk=<b64url>&d=<device>` cleanly,
  /// even when pasted inside extra text, quotes, or whitespace.
  static QrPairingRequest? tryParse(String raw) {
    final match = RegExp(r'talachabi://pair\?[^\s"<>]+').firstMatch(raw);
    final candidate = (match?.group(0) ?? raw).trim();
    final uri = Uri.tryParse(candidate);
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
/// By design, only the encrypted [VaultEnvelope] and [syncRoomId] are transferred
/// so the user enters their Master Password locally on the target device to unwrap VK.
class PairedVaultTransfer {
  const PairedVaultTransfer({
    required this.deviceId,
    required this.envelope,
    this.syncRoomId,
    this.vaultKey,
    this.accountEmail,
  });

  final String deviceId;
  final VaultEnvelope envelope;
  final String? syncRoomId;
  final SecureKey? vaultKey;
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
    LocalVaultStorage? storage,
    http.Client? httpClient,
    String projectId = defaultFirebaseProjectId,
  })  : _crypto = crypto,
        _storage = storage,
        _http = httpClient ?? http.Client(),
        _projectId = projectId;

  static const String defaultFirebaseProjectId = 'talachabi-vault-2026';
  static const Duration sessionTtl = Duration(minutes: 3);
  static const int maxLinkedDevices = 4;
  static const MethodChannel _scannerChannel =
      MethodChannel('com.talachabi/qr_scanner');

  final CoreCrypto _crypto;
  final LocalVaultStorage? _storage;
  final http.Client _http;
  final String _projectId;
  List<LinkedDeviceRecord> _memoryDevices = const [];
  String? _memoryOwnDeviceId;
  String? _memorySyncRoomId;

  String get _collectionBaseUrl =>
      'https://firestore.googleapis.com/v1/projects/$_projectId/databases/(default)/documents/qr_pairing';

  String get _revocationBaseUrl =>
      'https://firestore.googleapis.com/v1/projects/$_projectId/databases/(default)/documents/device_revocations';

  String get _vaultSyncBaseUrl =>
      'https://firestore.googleapis.com/v1/projects/$_projectId/databases/(default)/documents/vault_sync';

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

  /// Opens the native Android Talachabi portrait QR camera scanner.
  /// Throws [QrScannerException] when native channel is missing or camera permission denied.
  Future<String?> scanQrWithNativeCamera() async {
    try {
      return await _scannerChannel.invokeMethod<String>('scanQrCode');
    } on MissingPluginException {
      throw const QrScannerException(
        'missing_plugin',
        'Native QR camera needs a fresh app install/rebuild (not Hot Reload).',
      );
    } on PlatformException catch (e) {
      throw QrScannerException(e.code, e.message ?? e.code);
    }
  }

  /// Opens Android App Details Settings so the user can grant Camera permission.
  Future<bool> openAppSettings() async {
    try {
      return await _scannerChannel.invokeMethod<bool>('openAppSettings') ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Reads all currently linked devices stored on this phone (max 4).
  Future<List<LinkedDeviceRecord>> loadLinkedDevices() async {
    final storage = _storage;
    if (storage == null) return _memoryDevices;
    try {
      final raw = await storage.readLinkedDevicesJson();
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(LinkedDeviceRecord.fromJson)
          .where((d) => d.deviceId.isNotEmpty)
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  Future<void> _saveLinkedDevices(List<LinkedDeviceRecord> devices) async {
    _memoryDevices = devices;
    final storage = _storage;
    if (storage == null) return;
    try {
      await storage.writeLinkedDevicesJson(
        jsonEncode(devices.map((d) => d.toJson()).toList(growable: false)),
      );
    } catch (_) {
      // Safe fallback in headless unit tests.
    }
  }

  Future<List<LinkedDeviceRecord>> recordLinkedDevice(
    LinkedDeviceRecord record,
  ) async {
    final current = List<LinkedDeviceRecord>.from(await loadLinkedDevices());
    current.removeWhere((d) => d.deviceId == record.deviceId);
    if (current.length >= maxLinkedDevices) {
      throw StateError('device_limit_reached');
    }
    current.insert(0, record);
    await _saveLinkedDevices(current);
    return current;
  }

  /// Persists the QR-linked deviceId on a Target Device (Desktop / 2nd Phone)
  /// so it can detect remote logout triggered from the primary phone.
  Future<void> saveOwnLinkedDeviceId(String? deviceId) async {
    _memoryOwnDeviceId =
        (deviceId == null || deviceId.isEmpty) ? null : deviceId;
    final storage = _storage;
    if (storage == null) return;
    try {
      await storage.writeOwnLinkedDeviceId(deviceId);
    } catch (_) {
      // Safe fallback in unit tests.
    }
  }

  Future<String?> readOwnLinkedDeviceId() async {
    final storage = _storage;
    if (storage == null) return _memoryOwnDeviceId;
    try {
      return await storage.readOwnLinkedDeviceId();
    } catch (_) {
      return null;
    }
  }

  /// Reads the shared zero-knowledge QR linked sync room ID (if any device is linked).
  Future<String?> readSyncRoomId() async {
    final storage = _storage;
    if (storage == null) return _memorySyncRoomId;
    try {
      return await storage.readSyncRoomId();
    } catch (_) {
      return null;
    }
  }

  Future<void> saveSyncRoomId(String? roomId) async {
    _memorySyncRoomId = (roomId == null || roomId.isEmpty) ? null : roomId;
    final storage = _storage;
    if (storage == null) return;
    try {
      await storage.writeSyncRoomId(roomId);
    } catch (_) {
      // Safe fallback in unit tests.
    }
  }

  Future<String> getOrCreateSyncRoomId() async {
    final existing = await readSyncRoomId();
    if (existing != null && existing.length >= 24) return existing;
    final fresh = _crypto.generatePairingSessionId();
    await saveSyncRoomId(fresh);
    return fresh;
  }

  /// Downloads the latest encrypted `VaultEnvelope` from the zero-knowledge linked sync room.
  /// Returns `null` if no snapshot exists yet or on 404/403.
  Future<VaultEnvelope?> downloadLinkedVault(String roomId) async {
    if (roomId.isEmpty) return null;
    final uri = Uri.parse('$_vaultSyncBaseUrl/${Uri.encodeComponent(roomId)}');
    final res = await _http.get(uri).timeout(const Duration(seconds: 8));
    if (res.statusCode == 404 || res.statusCode == 403) return null;
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw HttpException('Linked sync download HTTP ${res.statusCode}', uri: uri);
    }
    final decoded = jsonDecode(res.body) as Map<String, dynamic>;
    final fields = decoded['fields'] as Map<String, dynamic>?;
    final envJson =
        (fields?['envJson'] as Map<String, dynamic>?)?['stringValue'] as String?;
    if (envJson == null || envJson.isEmpty) return null;
    return VaultEnvelope.fromJsonString(envJson);
  }

  /// Uploads ONLY the already-encrypted `VaultEnvelope` JSON to the zero-knowledge
  /// linked sync room (`vault_sync/{roomId}`) using Firestore REST upsert (`PATCH`).
  Future<void> uploadLinkedVault({
    required String roomId,
    required VaultEnvelope envelope,
  }) async {
    if (roomId.isEmpty) return;
    final envJson = envelope.toJsonString();
    if (envJson.length > 940000) {
      throw StateError(
        'Encrypted vault exceeds linked sync size limit (~940 KB).',
      );
    }
    final serverNowUtc = await _resolveRelayUtcNow();
    final uri = Uri.parse('$_vaultSyncBaseUrl/${Uri.encodeComponent(roomId)}');
    final body = jsonEncode(<String, dynamic>{
      'fields': <String, dynamic>{
        'v': <String, dynamic>{'integerValue': '1'},
        'envJson': <String, dynamic>{'stringValue': envJson},
        'updatedAt': <String, dynamic>{
          'timestampValue': serverNowUtc.toIso8601String(),
        },
      },
    });
    final res = await _http
        .patch(
          uri,
          headers: const {'Content-Type': 'application/json'},
          body: body,
        )
        .timeout(const Duration(seconds: 12));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw HttpException(
        'Linked sync upload HTTP ${res.statusCode}',
        uri: uri,
      );
    }
  }

  /// Deletes the encrypted snapshot from `vault_sync/{roomId}` when all devices are unlinked.
  Future<void> deleteLinkedVault(String roomId) async {
    if (roomId.isEmpty) return;
    final uri = Uri.parse('$_vaultSyncBaseUrl/${Uri.encodeComponent(roomId)}');
    try {
      await _http.delete(uri).timeout(const Duration(seconds: 6));
    } catch (_) {
      // Non-fatal cleanup error.
    }
  }

  /// Mobile Primary: Remotely logs out a linked device by publishing a zero-knowledge
  /// revocation flag (`device_revocations/{deviceId}`) and removing it from local list.
  Future<List<LinkedDeviceRecord>> revokeLinkedDevice(String deviceId) async {
    final serverNowUtc = await _resolveRelayUtcNow();
    final uri = Uri.parse(
      '$_revocationBaseUrl?documentId=${Uri.encodeQueryComponent(deviceId)}',
    );
    final body = jsonEncode(<String, dynamic>{
      'fields': <String, dynamic>{
        'v': <String, dynamic>{'integerValue': '1'},
        'revoked': <String, dynamic>{'booleanValue': true},
        'revokedAt': <String, dynamic>{
          'timestampValue': serverNowUtc.toIso8601String(),
        },
      },
    });
    final res = await _http
        .post(
          uri,
          headers: const {'Content-Type': 'application/json'},
          body: body,
        )
        .timeout(const Duration(seconds: 10));
    // 200 = created, 409 = already revoked earlier (treat both as success).
    if (res.statusCode != 409 && (res.statusCode < 200 || res.statusCode >= 300)) {
      throw HttpException(
        'Revocation HTTP ${res.statusCode}',
        uri: uri,
      );
    }

    final current = List<LinkedDeviceRecord>.from(await loadLinkedDevices());
    current.removeWhere((d) => d.deviceId == deviceId);
    await _saveLinkedDevices(current);
    if (current.isEmpty) {
      final roomId = await readSyncRoomId();
      if (roomId != null) {
        await deleteLinkedVault(roomId);
        await saveSyncRoomId(null);
      }
    }
    return current;
  }

  /// Target Device: Checks whether the primary phone remotely revoked this device.
  /// If revoked, cleans up the revocation doc from Firestore and returns `true`.
  Future<bool> checkOwnDeviceRevoked(String deviceId) async {
    if (deviceId.isEmpty) return false;
    final uri = Uri.parse(
      '$_revocationBaseUrl/${Uri.encodeComponent(deviceId)}',
    );
    try {
      final res = await _http.get(uri).timeout(const Duration(seconds: 6));
      if (res.statusCode == 404 || res.statusCode == 403) return false;
      if (res.statusCode < 200 || res.statusCode >= 300) return false;
      final decoded = jsonDecode(res.body) as Map<String, dynamic>;
      final fields = decoded['fields'] as Map<String, dynamic>?;
      final revoked =
          (fields?['revoked'] as Map<String, dynamic>?)?['booleanValue'] ==
              true;
      if (revoked) {
        try {
          await _http.delete(uri).timeout(const Duration(seconds: 4));
        } catch (_) {
          // Non-fatal cleanup error.
        }
        return true;
      }
    } catch (_) {
      // Offline or transient network error: keep local session intact.
    }
    return false;
  }

  /// Resolves Google's authoritative UTC clock from HTTP Date header so local device
  /// clock skew never causes Firestore 5-minute TTL rule rejections.
  Future<DateTime> _resolveRelayUtcNow() async {
    try {
      final res = await _http
          .head(Uri.parse('https://firestore.googleapis.com/'))
          .timeout(const Duration(seconds: 4));
      final dateHeader = res.headers['date'];
      if (dateHeader != null && dateHeader.isNotEmpty) {
        return HttpDate.parse(dateHeader).toUtc();
      }
    } catch (_) {
      // Fall back to local UTC clock (also used in unit tests with MockClient).
    }
    return DateTime.now().toUtc();
  }

  /// Mobile Approver: Seals ONLY the encrypted vault envelope + shared [syncRoomId]
  /// (never the raw VK!) to the target device's ephemeral X25519 public key and
  /// publishes ciphertext to the relay. Target device then prompts for Master Password
  /// and stays automatically synced via `vault_sync/{syncRoomId}` without Gmail!
  Future<void> approvePairing({
    required QrPairingRequest request,
    required VaultEnvelope envelope,
    String? syncRoomId,
    SecureKey? vaultKey,
    String? accountEmail,
  }) async {
    final payloadJson = jsonEncode(<String, dynamic>{
      'v': 1,
      'envelope': envelope.toJson(),
      'requireMasterPassword': true,
      if (syncRoomId != null && syncRoomId.isNotEmpty) 'syncRoomId': syncRoomId,
      if (accountEmail != null && accountEmail.isNotEmpty)
        'accountEmail': accountEmail,
    });

    final sealedCt = _crypto.sealPendingJson(
      publicKey: request.publicKeyBytes,
      jsonPayload: payloadJson,
    );
    if (sealedCt.length > 940000) {
      throw StateError(
        'Vault exceeds QR relay size limit (~700 KB). Use Google Drive Sync instead.',
      );
    }

    final serverNowUtc = await _resolveRelayUtcNow();
    final expiresAtIso =
        serverNowUtc.add(sessionTtl).toIso8601String();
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
        'Relay HTTP ${res.statusCode}: ${res.body.length > 120 ? res.body.substring(0, 120) : res.body}',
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
    // Firestore REST returns 403 or 404 before the mobile sender creates the doc.
    if (res.statusCode == 404 || res.statusCode == 403) return null;
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw HttpException(
        'Pairing relay poll failed (${res.statusCode}).',
        uri: uri,
      );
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
    if (envJson == null) {
      throw const FormatException('Incomplete paired vault payload.');
    }

    final envelope = VaultEnvelope.fromJson(envJson);
    SecureKey? secureVk;
    final vkB64 = payload['vkB64'] as String?;
    if (vkB64 != null && vkB64.isNotEmpty) {
      final rawVk = Uint8List.fromList(base64Decode(vkB64));
      secureVk = _crypto.secureKeyFromBytes(rawVk, zeroSource: true);
    }

    // Burn-after-reading strictly AFTER unseal & validation succeed so a transient
    // parse glitch never loses the ciphertext before the target device receives it.
    try {
      await _http.delete(uri).timeout(const Duration(seconds: 4));
    } catch (_) {
      // Non-fatal: Firestore 5-minute TTL rule still expires the ciphertext automatically.
    }

    return PairedVaultTransfer(
      deviceId: session.sessionId,
      envelope: envelope,
      syncRoomId: payload['syncRoomId'] as String?,
      vaultKey: secureVk,
      accountEmail: payload['accountEmail'] as String?,
    );
  }
}
