import 'dart:convert';
import 'dart:typed_data';

import 'package:core_crypto/core_crypto.dart';
import 'package:sodium/sodium_sumo.dart';
import 'package:sync_drive/sync_drive.dart';
import 'package:vault_model/vault_model.dart';

import '../services/local_vault_storage.dart';

/// Output returned once at vault creation so the UI can show the Recovery Key once
/// and then immediately discard it from state.
class CreatedVaultBundle {
  const CreatedVaultBundle({
    required this.vaultKey,
    required this.formattedRecoveryKey,
    required this.envelope,
  });

  final SecureKey vaultKey;
  final String formattedRecoveryKey;
  final VaultEnvelope envelope;
}

/// Output returned when unlocking an existing encrypted vault.
class UnlockedVaultBundle {
  const UnlockedVaultBundle({
    required this.vaultKey,
    required this.envelope,
    required this.items,
  });

  final SecureKey vaultKey;
  final VaultEnvelope envelope;
  final List<VaultItem> items;
}

/// Orchestrates zero-knowledge vault creation, unlocking, item CRUD encryption,
/// master password re-wrapping, and recovery key rotation.
class VaultRepository {
  VaultRepository({
    required CoreCrypto crypto,
    required LocalVaultStorage storage,
    this.kdfMemKiB = KdfParams.defaultMemKiB,
    this.kdfIter = KdfParams.defaultIter,
  })  : _crypto = crypto,
        _storage = storage;

  final CoreCrypto _crypto;
  final LocalVaultStorage _storage;

  /// Configurable strictly for fast tests; production uses Spec defaults (64 MiB, 3 iter).
  final int kdfMemKiB;
  final int kdfIter;

  Future<bool> hasVault() => _storage.exists();

  Future<VaultEnvelope?> readEnvelope() => _storage.readEnvelope();

  /// Persists an encrypted vault envelope downloaded from Google Drive during
  /// the new-device restore flow (Device B).
  Future<void> saveRestoredEnvelope(VaultEnvelope envelope) {
    return _storage.writeEnvelope(envelope);
  }

  /// Verifies that every active item in [remoteEnvelope] passes XChaCha20-Poly1305
  /// AEAD authentication with [activeVaultKey] before merging into local state.
  Future<void> verifyRemoteEnvelope({
    required VaultEnvelope remoteEnvelope,
    required SecureKey activeVaultKey,
  }) async {
    for (final enc in remoteEnvelope.items) {
      if (enc.deleted) continue;
      try {
        final blob = EncryptedBlob.fromJson({
          'nonce': enc.nonceB64,
          'ct': enc.ctB64,
        });
        final plain = _crypto.decryptItem(
          blob: blob,
          vaultKey: activeVaultKey,
          itemId: enc.id,
          rev: enc.rev,
          version: remoteEnvelope.v,
        );
        zeroBytes(plain);
      } on CryptoException {
        throw const SyncRemoteCorruptedException(
          'Remote vault item failed AEAD integrity verification.',
        );
      }
    }
  }

  /// Persists a merged [envelope] atomically and returns freshly decrypted active items.
  Future<List<VaultItem>> persistMergedEnvelopeAndDecrypt({
    required VaultEnvelope envelope,
    required SecureKey vaultKey,
  }) async {
    await _storage.writeEnvelope(envelope);
    return _decryptAllActiveItems(envelope: envelope, vaultKey: vaultKey);
  }

  /// Creates a new zero-knowledge vault, persists `talachabi-vault.json` atomically,
  /// and zeroes KEK and raw Recovery Key bytes before returning.
  Future<CreatedVaultBundle> createVault({
    required String masterPassword,
  }) async {
    final salt = _crypto.generateSalt();
    final kdfParams = KdfParams(
      salt: salt,
      memKiB: kdfMemKiB,
      iter: kdfIter,
      par: KdfParams.defaultPar,
    );

    final kek = await _crypto.deriveKekAsync(
      masterPassword: masterPassword,
      params: kdfParams,
    );
    SecureKey? vaultKey;
    final recoveryRaw = _crypto.generateRecoveryKeyBytes();

    try {
      vaultKey = _crypto.generateVaultKey();
      final wrappedByPassword = _crypto.wrapVaultKeyWithPassword(
        vaultKey: vaultKey,
        kek: kek,
      );
      final wrappedByRecovery = _crypto.wrapVaultKeyWithRecoveryKey(
        vaultKey: vaultKey,
        recoveryKeyBytes: recoveryRaw,
      );
      final formattedRecovery = RecoveryKeyCodec.encode(recoveryRaw);

      final envelope = VaultEnvelope(
        v: VaultEnvelope.currentVersion,
        kdf: EnvelopeKdfHeader(
          alg: kdfParams.alg,
          saltB64: base64Encode(kdfParams.salt),
          mem: kdfParams.memKiB,
          iter: kdfParams.iter,
          par: kdfParams.par,
        ),
        wrappedByPassword: EnvelopeCipherBlob(
          nonceB64: base64Encode(wrappedByPassword.nonce),
          ctB64: base64Encode(wrappedByPassword.ciphertext),
        ),
        wrappedByRecovery: EnvelopeCipherBlob(
          nonceB64: base64Encode(wrappedByRecovery.nonce),
          ctB64: base64Encode(wrappedByRecovery.ciphertext),
        ),
        items: const [],
      );

      await _storage.writeEnvelope(envelope);
      final readyKey = vaultKey;
      vaultKey = null;
      return CreatedVaultBundle(
        vaultKey: readyKey,
        formattedRecoveryKey: formattedRecovery,
        envelope: envelope,
      );
    } finally {
      vaultKey?.dispose();
      kek.dispose();
      zeroBytes(recoveryRaw);
    }
  }

  /// Unlocks the local vault using [masterPassword].
  /// Throws [AuthenticationFailedException] cleanly when the password is wrong.
  Future<UnlockedVaultBundle> unlockWithPassword({
    required String masterPassword,
  }) async {
    final envelope = await _storage.readEnvelope();
    if (envelope == null) {
      throw StateError('No local vault exists.');
    }

    final kdfParams = KdfParams.fromJson(envelope.kdf.toJson());
    final kek = await _crypto.deriveKekAsync(
      masterPassword: masterPassword,
      params: kdfParams,
    );

    try {
      final wrapped = EncryptedBlob.fromJson(envelope.wrappedByPassword.toJson());
      final vaultKey = _crypto.unwrapVaultKeyWithPassword(
        wrapped: wrapped,
        kek: kek,
        version: envelope.v,
      );

      try {
        final items = _decryptAllActiveItems(envelope: envelope, vaultKey: vaultKey);
        return UnlockedVaultBundle(
          vaultKey: vaultKey,
          envelope: envelope,
          items: items,
        );
      } catch (_) {
        vaultKey.dispose();
        rethrow;
      }
    } finally {
      kek.dispose();
    }
  }

  /// Unlocks the local vault using the user's 52-character Base32 Recovery Key.
  Future<UnlockedVaultBundle> unlockWithRecoveryKey({
    required String formattedRecoveryKey,
  }) async {
    final envelope = await _storage.readEnvelope();
    if (envelope == null) {
      throw StateError('No local vault exists.');
    }

    final rawRecovery = RecoveryKeyCodec.decode(formattedRecoveryKey);
    try {
      final wrapped = EncryptedBlob.fromJson(envelope.wrappedByRecovery.toJson());
      final vaultKey = _crypto.unwrapVaultKeyWithRecoveryKey(
        wrapped: wrapped,
        recoveryKeyBytes: rawRecovery,
        version: envelope.v,
      );

      try {
        final items = _decryptAllActiveItems(envelope: envelope, vaultKey: vaultKey);
        return UnlockedVaultBundle(
          vaultKey: vaultKey,
          envelope: envelope,
          items: items,
        );
      } catch (_) {
        vaultKey.dispose();
        rethrow;
      }
    } finally {
      zeroBytes(rawRecovery);
    }
  }

  /// Unlocks using a [vaultKey] already retrieved from biometric Keystore/Keychain.
  Future<UnlockedVaultBundle> unlockWithVaultKey({
    required SecureKey vaultKey,
  }) async {
    final envelope = await _storage.readEnvelope();
    if (envelope == null) {
      vaultKey.dispose();
      throw StateError('No local vault exists.');
    }
    try {
      final items = _decryptAllActiveItems(envelope: envelope, vaultKey: vaultKey);
      return UnlockedVaultBundle(
        vaultKey: vaultKey,
        envelope: envelope,
        items: items,
      );
    } catch (_) {
      vaultKey.dispose();
      rethrow;
    }
  }

  /// Encrypts and saves a new or edited [item], bumping `rev` and `updatedAt`.
  Future<({VaultEnvelope envelope, VaultItem savedItem})> saveItem({
    required VaultEnvelope currentEnvelope,
    required VaultItem item,
    required SecureKey vaultKey,
  }) async {
    final nowSec = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
    final existingIdx = currentEnvelope.items.indexWhere((e) => e.id == item.id);
    final nextRev =
        existingIdx >= 0 ? currentEnvelope.items[existingIdx].rev + 1 : 1;

    final updatedItem = item.copyWith(
      rev: nextRev,
      updatedAt: nowSec,
      deleted: false,
    );

    final plaintextBytes = updatedItem.toUtf8Bytes();
    final EncryptedBlob encrypted;
    try {
      encrypted = _crypto.encryptItem(
        plaintext: plaintextBytes,
        vaultKey: vaultKey,
        itemId: updatedItem.id,
        rev: updatedItem.rev,
        version: currentEnvelope.v,
      );
    } finally {
      zeroBytes(plaintextBytes);
    }

    final encRecord = EncryptedVaultItem(
      id: updatedItem.id,
      rev: updatedItem.rev,
      updatedAt: updatedItem.updatedAt,
      deleted: false,
      nonceB64: base64Encode(encrypted.nonce),
      ctB64: base64Encode(encrypted.ciphertext),
    );

    final nextItems = List<EncryptedVaultItem>.from(currentEnvelope.items);
    if (existingIdx >= 0) {
      nextItems[existingIdx] = encRecord;
    } else {
      nextItems.add(encRecord);
    }

    final nextEnvelope = currentEnvelope.copyWith(items: nextItems);
    await _storage.writeEnvelope(nextEnvelope);
    return (envelope: nextEnvelope, savedItem: updatedItem);
  }

  /// Encrypts and saves multiple imported [items] in a single atomic vault write
  /// to prevent N disk writes and N sync triggers during bulk imports.
  Future<({VaultEnvelope envelope, List<VaultItem> savedItems})> saveItemsBatch({
    required VaultEnvelope currentEnvelope,
    required List<VaultItem> items,
    required SecureKey vaultKey,
  }) async {
    if (items.isEmpty) {
      return (envelope: currentEnvelope, savedItems: const <VaultItem>[]);
    }
    final nowSec = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
    final nextItems = List<EncryptedVaultItem>.from(currentEnvelope.items);
    final indexById = <String, int>{
      for (var i = 0; i < nextItems.length; i++) nextItems[i].id: i,
    };
    final saved = <VaultItem>[];

    for (final item in items) {
      final existingIdx = indexById[item.id] ?? -1;
      final nextRev = existingIdx >= 0 ? nextItems[existingIdx].rev + 1 : 1;
      final updatedItem = item.copyWith(
        rev: nextRev,
        updatedAt: nowSec,
        deleted: false,
      );

      final plaintextBytes = updatedItem.toUtf8Bytes();
      final EncryptedBlob encrypted;
      try {
        encrypted = _crypto.encryptItem(
          plaintext: plaintextBytes,
          vaultKey: vaultKey,
          itemId: updatedItem.id,
          rev: updatedItem.rev,
          version: currentEnvelope.v,
        );
      } finally {
        zeroBytes(plaintextBytes);
      }

      final encRecord = EncryptedVaultItem(
        id: updatedItem.id,
        rev: updatedItem.rev,
        updatedAt: updatedItem.updatedAt,
        deleted: false,
        nonceB64: base64Encode(encrypted.nonce),
        ctB64: base64Encode(encrypted.ciphertext),
      );

      if (existingIdx >= 0) {
        nextItems[existingIdx] = encRecord;
      } else {
        indexById[updatedItem.id] = nextItems.length;
        nextItems.add(encRecord);
      }
      saved.add(updatedItem);
    }

    final nextEnvelope = currentEnvelope.copyWith(items: nextItems);
    await _storage.writeEnvelope(nextEnvelope);
    return (envelope: nextEnvelope, savedItems: saved);
  }

  /// Deletes an item by writing an encrypted tombstone (`deleted: true`, bumped `rev`).
  /// Tombstones ensure deletions propagate safely across devices in Phase 2 sync.
  Future<VaultEnvelope> deleteItem({
    required VaultEnvelope currentEnvelope,
    required String itemId,
    required SecureKey vaultKey,
  }) async {
    final existingIdx = currentEnvelope.items.indexWhere((e) => e.id == itemId);
    if (existingIdx < 0) return currentEnvelope;

    final nowSec = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
    final nextRev = currentEnvelope.items[existingIdx].rev + 1;

    final tombstoneBytes = Uint8List.fromList(utf8.encode('{"deleted":true}'));
    final EncryptedBlob encrypted;
    try {
      encrypted = _crypto.encryptItem(
        plaintext: tombstoneBytes,
        vaultKey: vaultKey,
        itemId: itemId,
        rev: nextRev,
        version: currentEnvelope.v,
      );
    } finally {
      zeroBytes(tombstoneBytes);
    }

    final nextItems = List<EncryptedVaultItem>.from(currentEnvelope.items);
    nextItems[existingIdx] = EncryptedVaultItem(
      id: itemId,
      rev: nextRev,
      updatedAt: nowSec,
      deleted: true,
      nonceB64: base64Encode(encrypted.nonce),
      ctB64: base64Encode(encrypted.ciphertext),
    );

    final nextEnvelope = currentEnvelope.copyWith(items: nextItems);
    await _storage.writeEnvelope(nextEnvelope);
    return nextEnvelope;
  }

  /// Changes the master password by verifying [currentPassword] (unless the user
  /// already proved ownership via their 256-bit Recovery Key) and ONLY re-wrapping VK.
  /// Spec Section 3.1: Items are NOT re-encrypted.
  Future<VaultEnvelope> changeMasterPassword({
    required VaultEnvelope currentEnvelope,
    required String currentPassword,
    required String newPassword,
    required SecureKey activeVaultKey,
    bool skipCurrentVerification = false,
  }) async {
    // 1. Verify current master password via AEAD unwrap (skipped after Recovery Key unlock).
    if (!skipCurrentVerification) {
      final oldKdf = KdfParams.fromJson(currentEnvelope.kdf.toJson());
      final oldKek = await _crypto.deriveKekAsync(
        masterPassword: currentPassword,
        params: oldKdf,
      );
      try {
        final verifiedVk = _crypto.unwrapVaultKeyWithPassword(
          wrapped: EncryptedBlob.fromJson(currentEnvelope.wrappedByPassword.toJson()),
          kek: oldKek,
          version: currentEnvelope.v,
        );
        verifiedVk.dispose();
      } finally {
        oldKek.dispose();
      }
    }

    // 2. Derive fresh salt + KEK and re-wrap activeVaultKey only.
    final newSalt = _crypto.generateSalt();
    final newKdf = KdfParams(
      salt: newSalt,
      memKiB: kdfMemKiB,
      iter: kdfIter,
      par: KdfParams.defaultPar,
    );
    final newKek = await _crypto.deriveKekAsync(
      masterPassword: newPassword,
      params: newKdf,
    );
    try {
      final newWrapped = _crypto.wrapVaultKeyWithPassword(
        vaultKey: activeVaultKey,
        kek: newKek,
        version: currentEnvelope.v,
      );

      final updatedEnvelope = currentEnvelope.copyWith(
        kdf: EnvelopeKdfHeader(
          alg: newKdf.alg,
          saltB64: base64Encode(newKdf.salt),
          mem: newKdf.memKiB,
          iter: newKdf.iter,
          par: newKdf.par,
        ),
        wrappedByPassword: EnvelopeCipherBlob(
          nonceB64: base64Encode(newWrapped.nonce),
          ctB64: base64Encode(newWrapped.ciphertext),
        ),
      );
      await _storage.writeEnvelope(updatedEnvelope);
      return updatedEnvelope;
    } finally {
      newKek.dispose();
    }
  }

  /// Generates a fresh 32-byte Recovery Key, re-wraps `wrappedByRecovery`,
  /// persists the vault atomically, and returns the Base32 Recovery Key for one-time display.
  Future<({VaultEnvelope envelope, String formattedRecoveryKey})>
      rotateRecoveryKey({
    required VaultEnvelope currentEnvelope,
    required SecureKey activeVaultKey,
  }) async {
    final newRaw = _crypto.generateRecoveryKeyBytes();
    try {
      final newWrapped = _crypto.wrapVaultKeyWithRecoveryKey(
        vaultKey: activeVaultKey,
        recoveryKeyBytes: newRaw,
        version: currentEnvelope.v,
      );
      final formatted = RecoveryKeyCodec.encode(newRaw);
      final updated = currentEnvelope.copyWith(
        wrappedByRecovery: EnvelopeCipherBlob(
          nonceB64: base64Encode(newWrapped.nonce),
          ctB64: base64Encode(newWrapped.ciphertext),
        ),
      );
      await _storage.writeEnvelope(updated);
      return (envelope: updated, formattedRecoveryKey: formatted);
    } finally {
      zeroBytes(newRaw);
    }
  }

  List<VaultItem> _decryptAllActiveItems({
    required VaultEnvelope envelope,
    required SecureKey vaultKey,
  }) {
    final decryptedItems = <VaultItem>[];
    for (final enc in envelope.items) {
      if (enc.deleted) continue;
      final blob = EncryptedBlob.fromJson({
        'nonce': enc.nonceB64,
        'ct': enc.ctB64,
      });
      final plainBytes = _crypto.decryptItem(
        blob: blob,
        vaultKey: vaultKey,
        itemId: enc.id,
        rev: enc.rev,
        version: envelope.v,
      );
      try {
        decryptedItems.add(
          VaultItem.fromUtf8Bytes(
            plainBytes,
            rev: enc.rev,
            deleted: enc.deleted,
          ),
        );
      } finally {
        zeroBytes(plainBytes);
      }
    }
    decryptedItems.sort(
      (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
    );
    return decryptedItems;
  }
}
