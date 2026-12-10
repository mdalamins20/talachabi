import 'dart:convert';
import 'dart:typed_data';

import 'package:meta/meta.dart';

import 'crypto_exceptions.dart';

/// Represents an XChaCha20-Poly1305 AEAD ciphertext paired with its 24-byte nonce.
@immutable
class EncryptedBlob {
  const EncryptedBlob({
    required this.nonce,
    required this.ciphertext,
  });

  static const int expectedNonceBytes = 24;

  final Uint8List nonce;
  final Uint8List ciphertext;

  Map<String, dynamic> toJson() => {
        'nonce': base64Encode(nonce),
        'ct': base64Encode(ciphertext),
      };

  factory EncryptedBlob.fromJson(Map<String, dynamic> json) {
    final nonceB64 = json['nonce'];
    final ctB64 = json['ct'];
    if (nonceB64 is! String || ctB64 is! String) {
      throw const InvalidKeyFormatException('Malformed encrypted blob JSON.');
    }
    try {
      final nonce = Uint8List.fromList(base64Decode(nonceB64));
      final ct = Uint8List.fromList(base64Decode(ctB64));
      if (nonce.length != expectedNonceBytes) {
        throw InvalidKeyFormatException(
          'Nonce must be $expectedNonceBytes bytes, got ${nonce.length}.',
        );
      }
      return EncryptedBlob(nonce: nonce, ciphertext: ct);
    } on FormatException {
      throw const InvalidKeyFormatException('Invalid base64 in encrypted blob.');
    }
  }
}
