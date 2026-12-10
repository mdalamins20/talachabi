import 'dart:typed_data';

import 'crypto_exceptions.dart';

/// RFC 4648 Base32 (no padding) encoder/decoder for Talachabi's 32-byte Recovery Key.
///
/// 32 bytes = 256 bits -> 52 Base32 characters (ceil(256 / 5) = 52, 4 trailing zero bits),
/// formatted cleanly into 13 groups of 4 characters separated by hyphens:
/// `XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX`
class RecoveryKeyCodec {
  RecoveryKeyCodec._();

  static const String _alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  static const int expectedByteLength = 32;
  static const int expectedRawCharLength = 52;

  /// Encodes 32 raw bytes into hyphenated 4-character Base32 groups.
  static String encode(Uint8List bytes) {
    if (bytes.length != expectedByteLength) {
      throw InvalidKeyFormatException(
        'Recovery key must be $expectedByteLength bytes, got ${bytes.length}.',
      );
    }

    final raw = StringBuffer();
    var buffer = 0;
    var bitsLeft = 0;

    for (final byte in bytes) {
      buffer = (buffer << 8) | (byte & 0xFF);
      bitsLeft += 8;
      while (bitsLeft >= 5) {
        bitsLeft -= 5;
        final index = (buffer >> bitsLeft) & 0x1F;
        raw.write(_alphabet[index]);
      }
    }

    if (bitsLeft > 0) {
      final index = (buffer << (5 - bitsLeft)) & 0x1F;
      raw.write(_alphabet[index]);
    }

    final s = raw.toString();
    final grouped = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && i % 4 == 0) {
        grouped.write('-');
      }
      grouped.write(s[i]);
    }
    return grouped.toString();
  }

  /// Decodes a Base32 Recovery Key string (ignores whitespace and hyphens, case-insensitive).
  static Uint8List decode(String formatted) {
    final cleaned = formatted
        .toUpperCase()
        .replaceAll(RegExp(r'[\s\-]'), '');

    if (cleaned.length != expectedRawCharLength) {
      throw InvalidKeyFormatException(
        'Recovery key must contain $expectedRawCharLength Base32 characters, '
        'got ${cleaned.length}.',
      );
    }

    final out = Uint8List(expectedByteLength);
    var buffer = 0;
    var bitsLeft = 0;
    var outIndex = 0;

    for (var i = 0; i < cleaned.length; i++) {
      final char = cleaned[i];
      final value = _alphabet.indexOf(char);
      if (value < 0) {
        throw InvalidKeyFormatException(
          'Invalid character in Recovery Key at position ${i + 1}.',
        );
      }
      buffer = (buffer << 5) | value;
      bitsLeft += 5;

      if (bitsLeft >= 8) {
        bitsLeft -= 8;
        if (outIndex < expectedByteLength) {
          out[outIndex++] = (buffer >> bitsLeft) & 0xFF;
        }
      }
    }

    // Verify canonical zero padding in the 4 trailing bits.
    if (bitsLeft > 0) {
      final remainderMask = (1 << bitsLeft) - 1;
      if ((buffer & remainderMask) != 0) {
        throw const InvalidKeyFormatException(
          'Non-canonical trailing bits in Recovery Key.',
        );
      }
    }

    if (outIndex != expectedByteLength) {
      throw const InvalidKeyFormatException('Incomplete Recovery Key.');
    }

    return out;
  }

  /// Returns true if [input] is a syntactically valid 32-byte Base32 Recovery Key.
  static bool isValid(String input) {
    try {
      decode(input);
      return true;
    } on InvalidKeyFormatException {
      return false;
    }
  }
}
