import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:core_crypto/core_crypto.dart';
import 'package:sodium/sodium_sumo.dart';
import 'package:test/test.dart';

import 'test_sodium_loader.dart';

void main() {
  late SodiumSumo sodium;
  late CoreCrypto crypto;

  setUpAll(() async {
    sodium = await loadTestSodium();
    crypto = CoreCrypto(sodium);
  });

  group('Shared cross-platform TEST_VECTORS.json', () {
    test('produces byte-identical KDF, Recovery Key, VK Wrap, and Item AEAD outputs', () {
      final file = File('../../docs/TEST_VECTORS.json');
      expect(file.existsSync(), isTrue, reason: 'docs/TEST_VECTORS.json must exist');

      final vectors = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      expect(vectors['schemaVersion'], equals(1));

      // 1. KDF test vectors
      final kdfCases = vectors['kdfCases'] as List<dynamic>;
      for (final rawCase in kdfCases) {
        final c = rawCase as Map<String, dynamic>;
        final params = KdfParams.fromJson(c['kdf'] as Map<String, dynamic>);
        final kek = crypto.deriveKek(
          masterPassword: c['password'] as String,
          params: params,
        );
        try {
          expect(
            base64Encode(kek.extractBytes()),
            equals(c['expectedKekB64']),
            reason: 'KDF mismatch on ${c['name']}',
          );
        } finally {
          kek.dispose();
        }
      }

      // 2. Recovery Key Base32 test vector
      final recCase = vectors['recoveryKeyCase'] as Map<String, dynamic>;
      final recBytes = Uint8List.fromList(
        base64Decode(recCase['rawBytesB64'] as String),
      );
      expect(RecoveryKeyCodec.encode(recBytes), equals(recCase['encodedBase32']));
      expect(
        RecoveryKeyCodec.decode(recCase['encodedBase32'] as String),
        equals(recBytes),
      );

      // 3. VK Wrapping test vector
      final wrapCase = vectors['wrapVaultKeyCase'] as Map<String, dynamic>;
      final vkExpected = Uint8List.fromList(
        base64Decode(wrapCase['vaultKeyB64'] as String),
      );
      final kek = crypto.secureKeyFromBytes(
        Uint8List.fromList(base64Decode(wrapCase['kekB64'] as String)),
      );
      final wrappedPw = EncryptedBlob.fromJson(
        wrapCase['wrappedByPassword'] as Map<String, dynamic>,
      );
      final wrappedRec = EncryptedBlob.fromJson(
        wrapCase['wrappedByRecovery'] as Map<String, dynamic>,
      );

      final unwrappedFromPw = crypto.unwrapVaultKeyWithPassword(
        wrapped: wrappedPw,
        kek: kek,
        version: wrapCase['version'] as int,
      );
      final unwrappedFromRec = crypto.unwrapVaultKeyWithRecoveryKey(
        wrapped: wrappedRec,
        recoveryKeyBytes: recBytes,
        version: wrapCase['version'] as int,
      );
      try {
        expect(unwrappedFromPw.extractBytes(), equals(vkExpected));
        expect(unwrappedFromRec.extractBytes(), equals(vkExpected));
      } finally {
        kek.dispose();
        unwrappedFromPw.dispose();
        unwrappedFromRec.dispose();
      }

      // 4. Item AEAD test vector
      final itemCase = vectors['itemAeadCase'] as Map<String, dynamic>;
      final vk = crypto.secureKeyFromBytes(
        Uint8List.fromList(base64Decode(itemCase['vaultKeyB64'] as String)),
      );
      final encItem = EncryptedBlob.fromJson(
        itemCase['encrypted'] as Map<String, dynamic>,
      );
      try {
        final decrypted = crypto.decryptItem(
          blob: encItem,
          vaultKey: vk,
          itemId: itemCase['itemId'] as String,
          rev: itemCase['rev'] as int,
          version: itemCase['version'] as int,
        );
        expect(utf8.decode(decrypted), equals(itemCase['plaintextUtf8']));

        // Deterministic re-encryption with the same nonce produces byte-identical ciphertext.
        final reEncrypted = crypto.encryptWithNonce(
          plaintext: Uint8List.fromList(
            utf8.encode(itemCase['plaintextUtf8'] as String),
          ),
          key: vk,
          nonce: encItem.nonce,
          additionalData: CoreCrypto.itemAad(
            itemId: itemCase['itemId'] as String,
            rev: itemCase['rev'] as int,
            version: itemCase['version'] as int,
          ),
        );
        expect(reEncrypted.ciphertext, equals(encItem.ciphertext));
      } finally {
        vk.dispose();
      }
    });
  });

  group('CoreCrypto security guarantees', () {
    test('wrong master password fails cleanly with AuthenticationFailedException', () {
      final params = KdfParams(
        salt: crypto.generateSalt(),
        memKiB: 8192,
        iter: 2,
      );
      final vk = crypto.generateVaultKey();
      final rightKek = crypto.deriveKek(masterPassword: 'right-password', params: params);
      final wrongKek = crypto.deriveKek(masterPassword: 'wrong-password', params: params);
      final wrapped = crypto.wrapVaultKeyWithPassword(vaultKey: vk, kek: rightKek);

      try {
        expect(
          () => crypto.unwrapVaultKeyWithPassword(wrapped: wrapped, kek: wrongKek),
          throwsA(isA<AuthenticationFailedException>()),
        );
      } finally {
        vk.dispose();
        rightKek.dispose();
        wrongKek.dispose();
      }
    });

    test('tampered item ID or revision AAD fails authentication', () {
      final vk = crypto.generateVaultKey();
      final plaintext = Uint8List.fromList(utf8.encode('{"title":"Bank"}'));
      final encrypted = crypto.encryptItem(
        plaintext: plaintext,
        vaultKey: vk,
        itemId: 'item-1',
        rev: 2,
      );

      try {
        // Swapping itemId must fail
        expect(
          () => crypto.decryptItem(
            blob: encrypted,
            vaultKey: vk,
            itemId: 'item-2',
            rev: 2,
          ),
          throwsA(isA<AuthenticationFailedException>()),
        );
        // Rollback revision must fail
        expect(
          () => crypto.decryptItem(
            blob: encrypted,
            vaultKey: vk,
            itemId: 'item-1',
            rev: 1,
          ),
          throwsA(isA<AuthenticationFailedException>()),
        );
        // Flipping 1 bit in ciphertext must fail
        final tamperedCt = Uint8List.fromList(encrypted.ciphertext);
        tamperedCt[0] ^= 0x01;
        expect(
          () => crypto.decryptItem(
            blob: EncryptedBlob(nonce: encrypted.nonce, ciphertext: tamperedCt),
            vaultKey: vk,
            itemId: 'item-1',
            rev: 2,
          ),
          throwsA(isA<AuthenticationFailedException>()),
        );
      } finally {
        vk.dispose();
      }
    });

    test('changing master password re-wraps VK without re-encrypting items', () {
      final vk = crypto.generateVaultKey();
      final itemBlob = crypto.encryptItem(
        plaintext: Uint8List.fromList(utf8.encode('secret-login')),
        vaultKey: vk,
        itemId: 'id-1',
        rev: 1,
      );

      final oldParams = KdfParams(salt: crypto.generateSalt(), memKiB: 8192, iter: 2);
      final oldKek = crypto.deriveKek(masterPassword: 'old-master-pw', params: oldParams);
      final oldWrapped = crypto.wrapVaultKeyWithPassword(vaultKey: vk, kek: oldKek);

      final newParams = KdfParams(salt: crypto.generateSalt(), memKiB: 8192, iter: 2);
      final newKek = crypto.deriveKek(masterPassword: 'new-master-pw', params: newParams);
      final newWrapped = crypto.wrapVaultKeyWithPassword(vaultKey: vk, kek: newKek);

      final unwrapped = crypto.unwrapVaultKeyWithPassword(wrapped: newWrapped, kek: newKek);
      try {
        // Old wrap cannot open with new KEK
        expect(
          () => crypto.unwrapVaultKeyWithPassword(wrapped: oldWrapped, kek: newKek),
          throwsA(isA<AuthenticationFailedException>()),
        );
        // Existing item decrypts cleanly with newly unwrapped VK
        final plain = crypto.decryptItem(
          blob: itemBlob,
          vaultKey: unwrapped,
          itemId: 'id-1',
          rev: 1,
        );
        expect(utf8.decode(plain), equals('secret-login'));
      } finally {
        vk.dispose();
        oldKek.dispose();
        newKek.dispose();
        unwrapped.dispose();
      }
    });

    test('rejects unsafe downgraded KDF parameters', () {
      final badMem = KdfParams(salt: crypto.generateSalt(), memKiB: 1024, iter: 3);
      final badIter = KdfParams(salt: crypto.generateSalt(), memKiB: 65536, iter: 1);
      final badPar = KdfParams(salt: crypto.generateSalt(), memKiB: 65536, iter: 3, par: 2);

      expect(
        () => crypto.deriveKek(masterPassword: 'pw', params: badMem),
        throwsA(isA<UnsupportedKdfParamsException>()),
      );
      expect(
        () => crypto.deriveKek(masterPassword: 'pw', params: badIter),
        throwsA(isA<UnsupportedKdfParamsException>()),
      );
      expect(
        () => crypto.deriveKek(masterPassword: 'pw', params: badPar),
        throwsA(isA<UnsupportedKdfParamsException>()),
      );
    });

    test('zeroBytes overwrites buffer completely', () {
      final buf = Uint8List.fromList([1, 2, 3, 255, 42]);
      zeroBytes(buf);
      expect(buf, everyElement(equals(0)));
    });

    test('seals pending login with X25519 public key and unseals only with matching VK', () {
      final vk = crypto.generateVaultKey();
      final wrongVk = crypto.generateVaultKey();
      final kp = crypto.derivePendingSaveKeyPair(vk);
      try {
        const payload = '{"title":"bank.example","username":"u@ex.com","password":"Secret#99"}';
        final sealed = crypto.sealPendingJson(
          publicKey: kp.publicKey,
          jsonPayload: payload,
        );
        expect(sealed, isNot(contains('Secret#99')));
        expect(
          crypto.unsealPendingJson(vaultKey: vk, base64Ciphertext: sealed),
          equals(payload),
        );
        expect(
          () => crypto.unsealPendingJson(
            vaultKey: wrongVk,
            base64Ciphertext: sealed,
          ),
          throwsA(isA<AuthenticationFailedException>()),
        );
      } finally {
        kp.secretKey.dispose();
        vk.dispose();
        wrongVk.dispose();
      }
    });
  });

  group('RecoveryKeyCodec', () {
    test('encodes 32 random bytes to 13 groups of 4 Base32 chars and decodes flexibly', () {
      final raw = crypto.generateRecoveryKeyBytes();
      final encoded = RecoveryKeyCodec.encode(raw);

      expect(encoded.split('-'), hasLength(13));
      expect(encoded.split('-'), everyElement(hasLength(4)));
      expect(RecoveryKeyCodec.decode(encoded), equals(raw));
      // Case-insensitive and space-tolerant decoding
      expect(
        RecoveryKeyCodec.decode(encoded.toLowerCase().replaceAll('-', ' ')),
        equals(raw),
      );
      // Numbered PDF sheet copy-paste format (`01. XXXX 02. YYYY ... 13. ZZZZ`)
      final groups = encoded.split('-');
      final pdfCopied = [
        for (var i = 0; i < groups.length; i++)
          '${(i + 1).toString().padLeft(2, '0')}. ${groups[i]}',
      ].join('  ');
      expect(RecoveryKeyCodec.decode(pdfCopied), equals(raw));
      expect(RecoveryKeyCodec.formatInput(pdfCopied), equals(encoded));
      expect(RecoveryKeyCodec.isValid(encoded), isTrue);
      expect(RecoveryKeyCodec.isValid('INVALID-KEY'), isFalse);
    });
  });

  group('PasswordGenerator (CSPRNG)', () {
    test('respects length bounds, character classes, and avoid-ambiguous', () {
      final pw = crypto.passwordGenerator.generatePassword(
        const PasswordGenOptions(
          length: 24,
          uppercase: true,
          lowercase: true,
          digits: true,
          symbols: true,
          avoidAmbiguous: true,
        ),
      );

      expect(pw.length, equals(24));
      expect(pw, isNot(contains(RegExp(r'[0OIl1]'))));
      expect(pw, contains(RegExp(r'[A-Z]')));
      expect(pw, contains(RegExp(r'[a-z]')));
      expect(pw, contains(RegExp(r'[2-9]')));
    });

    test('supports full range 8 to 128 characters', () {
      final minPw = crypto.passwordGenerator.generatePassword(
        const PasswordGenOptions(length: 8),
      );
      final maxPw = crypto.passwordGenerator.generatePassword(
        const PasswordGenOptions(length: 128),
      );
      expect(minPw.length, equals(8));
      expect(maxPw.length, equals(128));
    });

    test('generates passphrase with configured word count, separator, and number', () {
      final phrase = crypto.passwordGenerator.generatePassphrase(
        const PassphraseGenOptions(
          wordCount: 6,
          separator: '-',
          capitalize: true,
          includeNumber: true,
        ),
      );
      final parts = phrase.split('-');
      expect(parts, hasLength(6));
      expect(phrase, contains(RegExp(r'[0-9]')));
      expect(parts.every((w) => w[0] == w[0].toUpperCase()), isTrue);
    });
  });
}
