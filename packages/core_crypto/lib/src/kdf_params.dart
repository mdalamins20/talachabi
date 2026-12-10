import 'dart:convert';
import 'dart:typed_data';

import 'package:meta/meta.dart';

import 'crypto_exceptions.dart';

/// Argon2id KDF parameters stored in the vault JSON header.
@immutable
class KdfParams {
  const KdfParams({
    this.alg = algorithmArgon2id,
    required this.salt,
    this.memKiB = defaultMemKiB,
    this.iter = defaultIter,
    this.par = defaultPar,
  });

  static const String algorithmArgon2id = 'argon2id';

  /// 64 MiB expressed in KiB (65536 KiB = 67,108,864 bytes).
  static const int defaultMemKiB = 65536;

  /// 3 Argon2id iterations (mobile default: ~0.5-1.5 s on low-end devices).
  static const int defaultIter = 3;

  // DECISION: libsodium's crypto_pwhash_alg_argon2id13 fixes parallelism (lanes)
  // to 1 across both native sodium_libs and WASM libsodium-wrappers-sumo.
  // Using par = 1 strictly honors Rule 2 ("Use libsodium only, never custom KDFs")
  // and guarantees byte-identical KEK derivation between Flutter and the Chrome extension.
  static const int defaultPar = 1;

  /// Safe lower bounds to prevent downgrade attacks via tampered vault headers.
  static const int minSafeMemKiB = 8192; // 8 MiB floor (libsodium interactive minimum)
  static const int minSafeIter = 2;
  static const int expectedSaltBytes = 16;

  final String alg;
  final Uint8List salt;
  final int memKiB;
  final int iter;
  final int par;

  int get memBytes => memKiB * 1024;

  void validate({bool allowTestParams = false}) {
    if (alg != algorithmArgon2id) {
      throw UnsupportedKdfParamsException('Unsupported KDF algorithm: $alg');
    }
    if (salt.length != expectedSaltBytes) {
      throw InvalidKeyFormatException(
        'KDF salt must be $expectedSaltBytes bytes, got ${salt.length}.',
      );
    }
    if (par != 1) {
      throw UnsupportedKdfParamsException(
        'libsodium Argon2id supports par=1 only; got par=$par.',
      );
    }
    if (!allowTestParams) {
      if (memKiB < minSafeMemKiB) {
        throw UnsupportedKdfParamsException(
          'KDF memory too low ($memKiB KiB < $minSafeMemKiB KiB).',
        );
      }
      if (iter < minSafeIter) {
        throw UnsupportedKdfParamsException(
          'KDF iterations too low ($iter < $minSafeIter).',
        );
      }
    } else {
      if (memKiB < 8 || iter < 1) {
        throw const UnsupportedKdfParamsException('Invalid test KDF bounds.');
      }
    }
  }

  Map<String, dynamic> toJson() => {
        'alg': alg,
        'salt': base64Encode(salt),
        'mem': memKiB,
        'iter': iter,
        'par': par,
      };

  factory KdfParams.fromJson(Map<String, dynamic> json) {
    final alg = json['alg'];
    final saltB64 = json['salt'];
    final mem = json['mem'];
    final iter = json['iter'];
    final par = json['par'];
    if (alg is! String ||
        saltB64 is! String ||
        mem is! int ||
        iter is! int ||
        par is! int) {
      throw const UnsupportedKdfParamsException('Malformed KDF header fields.');
    }
    final Uint8List saltBytes;
    try {
      saltBytes = Uint8List.fromList(base64Decode(saltB64));
    } on FormatException {
      throw const InvalidKeyFormatException('Invalid base64 in KDF salt.');
    }
    return KdfParams(
      alg: alg,
      salt: saltBytes,
      memKiB: mem,
      iter: iter,
      par: par,
    );
  }
}
