// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:core_crypto/core_crypto.dart';

import '../test/test_sodium_loader.dart';

/// Generates canonical libsodium test vectors for cross-platform parity
/// between Flutter (`sodium`) and Chrome Extension (`libsodium-wrappers-sumo`).
Future<void> main() async {
  final sodium = await loadTestSodium();
  final crypto = CoreCrypto(sodium);

  // Deterministic vector inputs (strictly public test fixtures, never real keys!)
  const password = 'correct-horse-battery-staple-তালাচাবি';
  final salt = Uint8List.fromList(List<int>.generate(16, (i) => i + 1));
  final vkBytes = Uint8List.fromList(List<int>.generate(32, (i) => 0xA0 + i));
  final recoveryBytes =
      Uint8List.fromList(List<int>.generate(32, (i) => 0x10 + i));
  final wrapPwNonce = Uint8List.fromList(List<int>.generate(24, (i) => 0x20 + i));
  final wrapRecNonce =
      Uint8List.fromList(List<int>.generate(24, (i) => 0x40 + i));
  final itemNonce = Uint8List.fromList(List<int>.generate(24, (i) => 0x60 + i));

  // Vector 1: Fast KDF vector (8 MiB, iter 2, par 1)
  final kdfFastParams = KdfParams(
    salt: salt,
    memKiB: 8192,
    iter: 2,
    par: 1,
  );
  final kekFast = crypto.deriveKek(
    masterPassword: password,
    params: kdfFastParams,
  );
  final kekFastB64 = base64Encode(kekFast.extractBytes());

  // Vector 2: Production mobile default KDF vector (64 MiB, iter 3, par 1)
  final kdfProdParams = KdfParams(
    salt: salt,
    memKiB: KdfParams.defaultMemKiB,
    iter: KdfParams.defaultIter,
    par: KdfParams.defaultPar,
  );
  final kekProd = crypto.deriveKek(
    masterPassword: password,
    params: kdfProdParams,
  );
  final kekProdB64 = base64Encode(kekProd.extractBytes());

  // Vector 3: Wrap VK with KEK & Recovery Key
  final wrappedByPw = crypto.encryptWithNonce(
    plaintext: vkBytes,
    key: kekProd,
    nonce: wrapPwNonce,
    additionalData: CoreCrypto.wrapPasswordAad(version: 1),
  );
  final recKey = crypto.secureKeyFromBytes(
    Uint8List.fromList(recoveryBytes),
    zeroSource: true,
  );
  final wrappedByRec = crypto.encryptWithNonce(
    plaintext: vkBytes,
    key: recKey,
    nonce: wrapRecNonce,
    additionalData: CoreCrypto.wrapRecoveryAad(version: 1),
  );
  recKey.dispose();

  // Vector 4: Item encryption with AAD binding
  const itemId = '550e8400-e29b-41d4-a716-446655440000';
  const itemRev = 1;
  const itemPlaintext =
      '{"id":"550e8400-e29b-41d4-a716-446655440000","type":"login","title":"Example","login":{"username":"alice@example.com","password":"s3cr3t-test-value"}}';
  final vkSecure = crypto.secureKeyFromBytes(
    Uint8List.fromList(vkBytes),
    zeroSource: true,
  );
  final encryptedItem = crypto.encryptWithNonce(
    plaintext: Uint8List.fromList(utf8.encode(itemPlaintext)),
    key: vkSecure,
    nonce: itemNonce,
    additionalData: CoreCrypto.itemAad(itemId: itemId, rev: itemRev, version: 1),
  );
  vkSecure.dispose();
  kekFast.dispose();
  kekProd.dispose();

  final doc = {
    'schemaVersion': 1,
    'description':
        'Canonical byte-identical libsodium test vectors for Talachabi (Dart sodium + TS libsodium-wrappers-sumo).',
    'kdfCases': [
      {
        'name': 'argon2id_interactive_utf8_bengali',
        'password': password,
        'kdf': kdfFastParams.toJson(),
        'expectedKekB64': kekFastB64,
      },
      {
        'name': 'argon2id_mobile_default_64mib_iter3',
        'password': password,
        'kdf': kdfProdParams.toJson(),
        'expectedKekB64': kekProdB64,
      },
    ],
    'recoveryKeyCase': {
      'rawBytesB64': base64Encode(recoveryBytes),
      'encodedBase32': RecoveryKeyCodec.encode(recoveryBytes),
    },
    'wrapVaultKeyCase': {
      'version': 1,
      'vaultKeyB64': base64Encode(vkBytes),
      'kekB64': kekProdB64,
      'recoveryKeyB64': base64Encode(recoveryBytes),
      'passwordWrapAad': 'talachabi:v1:wrap:password',
      'recoveryWrapAad': 'talachabi:v1:wrap:recovery',
      'wrappedByPassword': wrappedByPw.toJson(),
      'wrappedByRecovery': wrappedByRec.toJson(),
    },
    'itemAeadCase': {
      'version': 1,
      'itemId': itemId,
      'rev': itemRev,
      'aad': 'talachabi:v1:item:$itemId:$itemRev',
      'vaultKeyB64': base64Encode(vkBytes),
      'plaintextUtf8': itemPlaintext,
      'encrypted': encryptedItem.toJson(),
    },
  };

  final outFile = File('../../docs/TEST_VECTORS.json');
  outFile.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(doc));
  stdout.writeln('Generated ${outFile.path}');
}
