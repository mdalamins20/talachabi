import 'dart:convert';
import 'dart:typed_data';

import 'package:meta/meta.dart';
import 'package:sodium/sodium_sumo.dart';

import 'crypto_exceptions.dart';
import 'encrypted_blob.dart';
import 'kdf_params.dart';
import 'memory_utils.dart';
import 'password_generator.dart';

/// Pure Dart zero-knowledge cryptography facade over libsodium (`SodiumSumo`).
///
/// Guarantees:
/// - No custom ciphers, no custom KDFs, no `dart:math` Random().
/// - Zeroes intermediate secret buffers in `finally` blocks.
/// - Never logs or prints passwords, keys, or plaintexts.
class CoreCrypto {
  CoreCrypto(this._sodium) : passwordGenerator = PasswordGenerator(_sodium.randombytes);

  static const int vaultVersion = 1;
  static const int keyLength = 32;
  static const int saltLength = 16;
  static const int nonceLength = 24;

  final SodiumSumo _sodium;
  final PasswordGenerator passwordGenerator;

  Aead get _aead => _sodium.crypto.aeadXChaCha20Poly1305IETF;

  /// Generates a 16-byte CSPRNG salt for Argon2id.
  Uint8List generateSalt() => _sodium.randombytes.buf(saltLength);

  /// Generates a 24-byte CSPRNG nonce for XChaCha20-Poly1305-IETF.
  Uint8List generateNonce() => _sodium.randombytes.buf(nonceLength);

  /// Generates a random 32-byte Vault Key (VK) inside libsodium's SecureKey.
  SecureKey generateVaultKey() => _aead.keygen();

  /// Generates a random 32-byte Recovery Key using OS CSPRNG via libsodium.
  Uint8List generateRecoveryKeyBytes() => _sodium.randombytes.buf(keyLength);

  /// Creates a [SecureKey] from raw 32 bytes and optionally zeroes [source].
  SecureKey secureKeyFromBytes(Uint8List source, {bool zeroSource = true}) {
    try {
      if (source.length != keyLength) {
        throw InvalidKeyFormatException(
          'Expected $keyLength-byte key, got ${source.length}.',
        );
      }
      return _sodium.secureCopy(source);
    } finally {
      if (zeroSource) {
        zeroBytes(source);
      }
    }
  }

  /// Derives a 32-byte Key Encryption Key (KEK) from [masterPassword] via Argon2id.
  SecureKey deriveKek({
    required String masterPassword,
    required KdfParams params,
    @visibleForTesting bool allowTestParams = false,
  }) {
    params.validate(allowTestParams: allowTestParams);

    final utf8Bytes = Uint8List.fromList(utf8.encode(masterPassword));
    final passwordInt8 = Int8List.view(
      utf8Bytes.buffer,
      utf8Bytes.offsetInBytes,
      utf8Bytes.lengthInBytes,
    );

    try {
      return _sodium.crypto.pwhash.call(
        outLen: keyLength,
        password: passwordInt8,
        salt: params.salt,
        opsLimit: params.iter,
        memLimit: params.memBytes,
        alg: CryptoPwhashAlgorithm.argon2id13,
      );
    } finally {
      zeroBytes(utf8Bytes);
    }
  }

  /// Derives a 32-byte Key Encryption Key (KEK) from [masterPassword] via Argon2id
  /// on a background worker Isolate (`sodium.runIsolated`) so UI animations stay at 60/120 FPS.
  Future<SecureKey> deriveKekAsync({
    required String masterPassword,
    required KdfParams params,
    @visibleForTesting bool allowTestParams = false,
  }) {
    params.validate(allowTestParams: allowTestParams);
    final saltCopy = Uint8List.fromList(params.salt);
    final memKiB = params.memKiB;
    final iter = params.iter;
    final par = params.par;

    return _sodium.runIsolated((isolatedSodium, _, __) {
      final isolatedCrypto = CoreCrypto(isolatedSodium);
      return isolatedCrypto.deriveKek(
        masterPassword: masterPassword,
        params: KdfParams(
          salt: saltCopy,
          memKiB: memKiB,
          iter: iter,
          par: par,
        ),
        allowTestParams: allowTestParams,
      );
    });
  }

  /// Associated data string for wrapping the Vault Key with the password KEK.
  static Uint8List wrapPasswordAad({int version = vaultVersion}) =>
      Uint8List.fromList(utf8.encode('talachabi:v$version:wrap:password'));

  /// Associated data string for wrapping the Vault Key with the Recovery Key.
  static Uint8List wrapRecoveryAad({int version = vaultVersion}) =>
      Uint8List.fromList(utf8.encode('talachabi:v$version:wrap:recovery'));

  /// Associated data string binding an item ciphertext to vault version, item ID, and revision.
  // DECISION: Binding vault version `v`, `itemId`, and `rev` in AEAD AAD prevents
  // swapping ciphertexts between items and detects silent revision rollback.
  static Uint8List itemAad({
    required String itemId,
    required int rev,
    int version = vaultVersion,
  }) =>
      Uint8List.fromList(utf8.encode('talachabi:v$version:item:$itemId:$rev'));

  /// Wraps [vaultKey] using [kek] with XChaCha20-Poly1305 and a fresh 24-byte nonce.
  EncryptedBlob wrapVaultKeyWithPassword({
    required SecureKey vaultKey,
    required SecureKey kek,
    int version = vaultVersion,
  }) {
    return _encryptSecureKey(
      secretToWrap: vaultKey,
      wrappingKey: kek,
      additionalData: wrapPasswordAad(version: version),
    );
  }

  /// Unwraps a password-wrapped Vault Key. Throws [AuthenticationFailedException] on wrong password.
  SecureKey unwrapVaultKeyWithPassword({
    required EncryptedBlob wrapped,
    required SecureKey kek,
    int version = vaultVersion,
  }) {
    return _decryptSecureKey(
      blob: wrapped,
      wrappingKey: kek,
      additionalData: wrapPasswordAad(version: version),
    );
  }

  /// Wraps [vaultKey] using raw 32-byte [recoveryKeyBytes].
  EncryptedBlob wrapVaultKeyWithRecoveryKey({
    required SecureKey vaultKey,
    required Uint8List recoveryKeyBytes,
    int version = vaultVersion,
  }) {
    final recoveryKey = secureKeyFromBytes(recoveryKeyBytes, zeroSource: false);
    try {
      return _encryptSecureKey(
        secretToWrap: vaultKey,
        wrappingKey: recoveryKey,
        additionalData: wrapRecoveryAad(version: version),
      );
    } finally {
      recoveryKey.dispose();
    }
  }

  /// Unwraps a recovery-wrapped Vault Key. Throws [AuthenticationFailedException] on mismatch.
  SecureKey unwrapVaultKeyWithRecoveryKey({
    required EncryptedBlob wrapped,
    required Uint8List recoveryKeyBytes,
    int version = vaultVersion,
  }) {
    final recoveryKey = secureKeyFromBytes(recoveryKeyBytes, zeroSource: false);
    try {
      return _decryptSecureKey(
        blob: wrapped,
        wrappingKey: recoveryKey,
        additionalData: wrapRecoveryAad(version: version),
      );
    } finally {
      recoveryKey.dispose();
    }
  }

  /// Encrypts an item's serialized UTF-8 plaintext bytes using [vaultKey].
  EncryptedBlob encryptItem({
    required Uint8List plaintext,
    required SecureKey vaultKey,
    required String itemId,
    required int rev,
    int version = vaultVersion,
  }) {
    final nonce = generateNonce();
    return encryptWithNonce(
      plaintext: plaintext,
      key: vaultKey,
      nonce: nonce,
      additionalData: itemAad(itemId: itemId, rev: rev, version: version),
    );
  }

  /// Decrypts an item's ciphertext blob using [vaultKey], verifying version, ID, and revision AAD.
  Uint8List decryptItem({
    required EncryptedBlob blob,
    required SecureKey vaultKey,
    required String itemId,
    required int rev,
    int version = vaultVersion,
  }) {
    return decryptRaw(
      blob: blob,
      key: vaultKey,
      additionalData: itemAad(itemId: itemId, rev: rev, version: version),
    );
  }

  /// Low-level AEAD encrypt with an explicit nonce (intended for deterministic test vectors).
  @visibleForTesting
  EncryptedBlob encryptWithNonce({
    required Uint8List plaintext,
    required SecureKey key,
    required Uint8List nonce,
    Uint8List? additionalData,
  }) {
    if (nonce.length != nonceLength) {
      throw InvalidKeyFormatException(
        'Nonce must be $nonceLength bytes, got ${nonce.length}.',
      );
    }
    final ct = _aead.encrypt(
      message: plaintext,
      nonce: nonce,
      key: key,
      additionalData: additionalData,
    );
    return EncryptedBlob(nonce: Uint8List.fromList(nonce), ciphertext: ct);
  }

  /// Low-level AEAD decrypt throwing [AuthenticationFailedException] on verification failure.
  Uint8List decryptRaw({
    required EncryptedBlob blob,
    required SecureKey key,
    Uint8List? additionalData,
  }) {
    try {
      return _aead.decrypt(
        cipherText: blob.ciphertext,
        nonce: blob.nonce,
        key: key,
        additionalData: additionalData,
      );
    } on SodiumException {
      throw const AuthenticationFailedException();
    }
  }

  /// Derives a deterministic X25519 keypair from [vaultKey] using BLAKE2b
  /// (`crypto_generichash`) for zero-knowledge sealed-box writes while locked.
  ///
  /// The public key can safely be stored locally to seal newly captured logins
  /// without asking for the master password; only the unlocked [vaultKey] can
  /// re-derive the secret key to unseal them.
  KeyPair derivePendingSaveKeyPair(SecureKey vaultKey) {
    final seedBytes = _sodium.crypto.genericHash(
      outLen: _sodium.crypto.box.seedBytes,
      message: Uint8List.fromList(utf8.encode('talachabi:v1:pending-save-box')),
      key: vaultKey,
    );
    final seed = secureKeyFromBytes(seedBytes, zeroSource: true);
    try {
      return _sodium.crypto.box.seedKeyPair(seed);
    } finally {
      seed.dispose();
    }
  }

  /// Encrypts a UTF-8 JSON payload anonymously to [publicKey] via libsodium
  /// `crypto_box_seal` (X25519 + XSalsa20-Poly1305) and returns Base64.
  String sealPendingJson({
    required Uint8List publicKey,
    required String jsonPayload,
  }) {
    final plaintext = Uint8List.fromList(utf8.encode(jsonPayload));
    try {
      final sealed = _sodium.crypto.box.seal(
        message: plaintext,
        publicKey: publicKey,
      );
      return base64Encode(sealed);
    } finally {
      zeroBytes(plaintext);
    }
  }

  /// Unseals a Base64 `crypto_box_seal` payload using the keypair derived from [vaultKey].
  String unsealPendingJson({
    required SecureKey vaultKey,
    required String base64Ciphertext,
  }) {
    final kp = derivePendingSaveKeyPair(vaultKey);
    try {
      return unsealWithKeyPair(
        keyPair: kp,
        base64Ciphertext: base64Ciphertext,
      );
    } finally {
      kp.secretKey.dispose();
    }
  }

  /// Generates a fresh, one-time ephemeral X25519 keypair in RAM for QR device pairing.
  KeyPair generateEphemeralBoxKeyPair() => _sodium.crypto.box.keyPair();

  /// Generates a 192-bit (24-byte) URL-safe random session token (32 chars) for QR pairing.
  String generatePairingSessionId() {
    final raw = _sodium.randombytes.buf(24);
    return base64UrlEncode(raw).replaceAll('=', '');
  }

  /// Unseals a Base64 `crypto_box_seal` ciphertext using an ephemeral X25519 [keyPair].
  String unsealWithKeyPair({
    required KeyPair keyPair,
    required String base64Ciphertext,
  }) {
    try {
      final ct = base64Decode(base64Ciphertext);
      final plaintext = _sodium.crypto.box.sealOpen(
        cipherText: ct,
        publicKey: keyPair.publicKey,
        secretKey: keyPair.secretKey,
      );
      try {
        return utf8.decode(plaintext);
      } finally {
        zeroBytes(plaintext);
      }
    } on SodiumException {
      throw const AuthenticationFailedException(
        'Failed to unseal paired vault payload.',
      );
    }
  }

  EncryptedBlob _encryptSecureKey({
    required SecureKey secretToWrap,
    required SecureKey wrappingKey,
    required Uint8List additionalData,
  }) {
    final raw = secretToWrap.extractBytes();
    try {
      return encryptWithNonce(
        plaintext: raw,
        key: wrappingKey,
        nonce: generateNonce(),
        additionalData: additionalData,
      );
    } finally {
      zeroBytes(raw);
    }
  }

  SecureKey _decryptSecureKey({
    required EncryptedBlob blob,
    required SecureKey wrappingKey,
    required Uint8List additionalData,
  }) {
    final unwrapped = decryptRaw(
      blob: blob,
      key: wrappingKey,
      additionalData: additionalData,
    );
    if (unwrapped.length != keyLength) {
      zeroBytes(unwrapped);
      throw const AuthenticationFailedException(
        'Unwrapped key has unexpected length.',
      );
    }
    return secureKeyFromBytes(unwrapped, zeroSource: true);
  }
}
