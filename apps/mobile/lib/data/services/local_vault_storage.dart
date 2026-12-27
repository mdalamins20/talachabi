import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:vault_model/vault_model.dart';

/// Persists ONLY the encrypted `talachabi-vault.json` envelope in app-private storage,
/// plus the public-only X25519 sealing key and sealed pending autofill ciphertexts.
/// Writes atomically (`talachabi-vault.json.tmp` -> rename) to prevent corruption.
class LocalVaultStorage {
  LocalVaultStorage({Directory? overrideDirectory})
      : _overrideDirectory = overrideDirectory;

  static const String vaultFileName = 'talachabi-vault.json';
  static const String _tempFileName = 'talachabi-vault.json.tmp';
  static const String _sealPubKeyFileName = 'talachabi-seal-pub.b64';
  static const String _pendingSealedFileName = 'talachabi-pending-sealed.json';
  static const String _linkedDevicesFileName = 'talachabi-linked-devices.json';
  static const String _ownLinkedDeviceFileName = 'talachabi-own-device-id.txt';
  static const String _syncRoomIdFileName = 'talachabi-sync-room-id.txt';

  final Directory? _overrideDirectory;

  Future<Directory> _resolveDir() async {
    if (_overrideDirectory != null) return _overrideDirectory;
    return getApplicationDocumentsDirectory();
  }

  Future<File> getVaultFile() async {
    final dir = await _resolveDir();
    return File('${dir.path}${Platform.pathSeparator}$vaultFileName');
  }

  Future<File> _getTempVaultFile() async {
    final dir = await _resolveDir();
    return File('${dir.path}${Platform.pathSeparator}$_tempFileName');
  }

  Future<bool> exists() async {
    final file = await getVaultFile();
    if (await file.exists()) return true;
    final tmp = await _getTempVaultFile();
    return tmp.exists();
  }

  Future<VaultEnvelope?> readEnvelope() async {
    final file = await getVaultFile();
    if (await file.exists()) {
      final raw = await file.readAsString();
      return VaultEnvelope.fromJsonString(raw);
    }
    // Crash-recovery: if OS killed the app mid-write right after deleting old file,
    // recover the verified `.tmp` snapshot automatically.
    final tmp = await _getTempVaultFile();
    if (await tmp.exists()) {
      try {
        final raw = await tmp.readAsString();
        final parsed = VaultEnvelope.fromJsonString(raw);
        await tmp.rename(file.path);
        return parsed;
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  Future<void> writeEnvelope(VaultEnvelope envelope) async {
    final dir = await _resolveDir();
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final tmpFile = File('${dir.path}${Platform.pathSeparator}$_tempFileName');
    final targetFile = File('${dir.path}${Platform.pathSeparator}$vaultFileName');

    await tmpFile.writeAsString(envelope.toJsonString(), flush: true);
    try {
      // Atomic replace on POSIX (and NTFS where supported).
      await tmpFile.rename(targetFile.path);
    } on FileSystemException {
      if (await targetFile.exists()) {
        await targetFile.delete();
      }
      await tmpFile.rename(targetFile.path);
    }
  }

  Future<void> deleteVault() async {
    final file = await getVaultFile();
    if (await file.exists()) {
      await file.delete();
    }
    final tmp = await _getTempVaultFile();
    if (await tmp.exists()) {
      await tmp.delete();
    }
  }

  Future<void> deleteSealPublicKey() async {
    final dir = await _resolveDir();
    final file = File('${dir.path}${Platform.pathSeparator}$_sealPubKeyFileName');
    if (await file.exists()) {
      await file.delete();
    }
  }

  /// Stores the public-only X25519 key (cannot decrypt anything) so Autofill
  /// can seal new logins without asking for the Master Password while locked.
  Future<void> writeSealPublicKey(String base64PublicKey) async {
    final dir = await _resolveDir();
    if (!await dir.exists()) await dir.create(recursive: true);
    final file = File('${dir.path}${Platform.pathSeparator}$_sealPubKeyFileName');
    await file.writeAsString(base64PublicKey, flush: true);
  }

  Future<String?> readSealPublicKey() async {
    final dir = await _resolveDir();
    final file = File('${dir.path}${Platform.pathSeparator}$_sealPubKeyFileName');
    if (!await file.exists()) return null;
    final text = (await file.readAsString()).trim();
    return text.isEmpty ? null : text;
  }

  /// Appends a `crypto_box_seal` Base64 ciphertext to the pending autofill queue.
  Future<void> appendSealedPendingLogin(String base64Ciphertext) async {
    final dir = await _resolveDir();
    if (!await dir.exists()) await dir.create(recursive: true);
    final list = await readSealedPendingLogins();
    list.add(base64Ciphertext);
    final file = File('${dir.path}${Platform.pathSeparator}$_pendingSealedFileName');
    await file.writeAsString(jsonEncode(list), flush: true);
  }

  Future<List<String>> readSealedPendingLogins() async {
    final dir = await _resolveDir();
    final file = File('${dir.path}${Platform.pathSeparator}$_pendingSealedFileName');
    if (!await file.exists()) return <String>[];
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is List) {
        return decoded.whereType<String>().toList();
      }
    } catch (_) {
      // Ignore malformed queue file.
    }
    return <String>[];
  }

  Future<void> clearSealedPendingLogins() async {
    final dir = await _resolveDir();
    final file = File('${dir.path}${Platform.pathSeparator}$_pendingSealedFileName');
    if (await file.exists()) {
      await file.delete();
    }
  }

  Future<String?> readLinkedDevicesJson() async {
    final dir = await _resolveDir();
    final file = File('${dir.path}${Platform.pathSeparator}$_linkedDevicesFileName');
    if (!await file.exists()) return null;
    return file.readAsString();
  }

  Future<void> writeLinkedDevicesJson(String rawJson) async {
    final dir = await _resolveDir();
    if (!await dir.exists()) await dir.create(recursive: true);
    final file = File('${dir.path}${Platform.pathSeparator}$_linkedDevicesFileName');
    await file.writeAsString(rawJson, flush: true);
  }

  Future<String?> readOwnLinkedDeviceId() async {
    final dir = await _resolveDir();
    final file = File('${dir.path}${Platform.pathSeparator}$_ownLinkedDeviceFileName');
    if (!await file.exists()) return null;
    final id = (await file.readAsString()).trim();
    return id.isEmpty ? null : id;
  }

  Future<void> writeOwnLinkedDeviceId(String? deviceId) async {
    final dir = await _resolveDir();
    final file = File('${dir.path}${Platform.pathSeparator}$_ownLinkedDeviceFileName');
    if (deviceId == null || deviceId.trim().isEmpty) {
      if (await file.exists()) await file.delete();
      return;
    }
    if (!await dir.exists()) await dir.create(recursive: true);
    await file.writeAsString(deviceId.trim(), flush: true);
  }

  Future<String?> readSyncRoomId() async {
    final dir = await _resolveDir();
    final file = File('${dir.path}${Platform.pathSeparator}$_syncRoomIdFileName');
    if (!await file.exists()) return null;
    final id = (await file.readAsString()).trim();
    return id.isEmpty ? null : id;
  }

  Future<void> writeSyncRoomId(String? roomId) async {
    final dir = await _resolveDir();
    final file = File('${dir.path}${Platform.pathSeparator}$_syncRoomIdFileName');
    if (roomId == null || roomId.trim().isEmpty) {
      if (await file.exists()) await file.delete();
      return;
    }
    if (!await dir.exists()) await dir.create(recursive: true);
    await file.writeAsString(roomId.trim(), flush: true);
  }
}
