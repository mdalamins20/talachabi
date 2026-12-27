import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:meta/meta.dart';

/// Supported HMAC hash algorithms for RFC 6238 TOTP.
enum TotpAlgorithm { sha1, sha256, sha512 }

/// Parsed TOTP configuration (from raw Base32 secret or `otpauth://totp/...` URI).
@immutable
class TotpConfig {
  const TotpConfig({
    required this.secretBase32,
    this.digits = 6,
    this.periodSeconds = 30,
    this.algorithm = TotpAlgorithm.sha1,
  });

  final String secretBase32;
  final int digits;
  final int periodSeconds;
  final TotpAlgorithm algorithm;

  /// Parses either a raw Base32 secret (e.g. `JBSW Y3DP EHPK 3PXP`)
  /// or an `otpauth://totp/...` provisioning URI.
  static TotpConfig? tryParse(String? input) {
    if (input == null) return null;
    final trimmed = input.trim();
    if (trimmed.isEmpty) return null;

    if (trimmed.toLowerCase().startsWith('otpauth://')) {
      final uri = Uri.tryParse(trimmed);
      if (uri == null || uri.host.toLowerCase() != 'totp') return null;
      final secret = uri.queryParameters['secret'];
      if (secret == null || secret.trim().isEmpty) return null;

      final digits = int.tryParse(uri.queryParameters['digits'] ?? '') ?? 6;
      final period = int.tryParse(uri.queryParameters['period'] ?? '') ?? 30;
      final algRaw = (uri.queryParameters['algorithm'] ?? 'SHA1').toUpperCase();
      final alg = switch (algRaw) {
        'SHA256' => TotpAlgorithm.sha256,
        'SHA512' => TotpAlgorithm.sha512,
        _ => TotpAlgorithm.sha1,
      };
      if (digits < 6 || digits > 8 || period <= 0) return null;
      if (_decodeBase32(secret) == null) return null;
      return TotpConfig(
        secretBase32: secret.trim(),
        digits: digits,
        periodSeconds: period,
        algorithm: alg,
      );
    }

    if (_decodeBase32(trimmed) == null) return null;
    return TotpConfig(secretBase32: trimmed);
  }
}

/// Result of a TOTP calculation at a specific point in time.
@immutable
class TotpCode {
  const TotpCode({
    required this.code,
    required this.remainingSeconds,
    required this.periodSeconds,
  });

  final String code;
  final int remainingSeconds;
  final int periodSeconds;

  /// Formatted for crisp readability (e.g. `123 456`).
  String get formatted {
    if (code.length == 6) {
      return '${code.substring(0, 3)} ${code.substring(3)}';
    }
    if (code.length == 8) {
      return '${code.substring(0, 4)} ${code.substring(4)}';
    }
    return code;
  }

  /// Countdown ratio from 1.0 (fresh) down to 0.0 (expiring).
  double get progress =>
      periodSeconds > 0 ? (remainingSeconds / periodSeconds).clamp(0.0, 1.0) : 0;
}

/// Standards-compliant RFC 6238 / RFC 4226 TOTP generator.
class TotpGenerator {
  const TotpGenerator._();

  static TotpCode? generateFromInput(
    String? secretOrUri, {
    DateTime? now,
  }) {
    final config = TotpConfig.tryParse(secretOrUri);
    if (config == null) return null;
    return generate(config, now: now);
  }

  static TotpCode generate(
    TotpConfig config, {
    DateTime? now,
  }) {
    final secretBytes = _decodeBase32(config.secretBase32);
    if (secretBytes == null || secretBytes.isEmpty) {
      throw const FormatException('Invalid Base32 TOTP secret.');
    }

    final unixSeconds =
        (now ?? DateTime.now().toUtc()).millisecondsSinceEpoch ~/ 1000;
    final counter = unixSeconds ~/ config.periodSeconds;
    final remaining = config.periodSeconds - (unixSeconds % config.periodSeconds);

    try {
      final code = _hotp(
        key: secretBytes,
        counter: counter,
        digits: config.digits,
        algorithm: config.algorithm,
      );

      return TotpCode(
        code: code,
        remainingSeconds: remaining,
        periodSeconds: config.periodSeconds,
      );
    } finally {
      secretBytes.fillRange(0, secretBytes.length, 0);
    }
  }

  /// Generates RFC 6238 code directly from raw key bytes (useful for RFC test vectors).
  static String generateFromRawKey({
    required Uint8List key,
    required int unixSeconds,
    int digits = 6,
    int periodSeconds = 30,
    TotpAlgorithm algorithm = TotpAlgorithm.sha1,
  }) {
    return _hotp(
      key: key,
      counter: unixSeconds ~/ periodSeconds,
      digits: digits,
      algorithm: algorithm,
    );
  }

  static String _hotp({
    required Uint8List key,
    required int counter,
    required int digits,
    required TotpAlgorithm algorithm,
  }) {
    // 8-byte big-endian counter
    final counterBytes = Uint8List(8);
    var value = counter;
    for (var i = 7; i >= 0; i--) {
      counterBytes[i] = value & 0xFF;
      value = value >> 8;
    }

    final hash = switch (algorithm) {
      TotpAlgorithm.sha1 => sha1,
      TotpAlgorithm.sha256 => sha256,
      TotpAlgorithm.sha512 => sha512,
    };

    final digest = Hmac(hash, key).convert(counterBytes).bytes;
    final offset = digest.last & 0x0F;
    final binary = ((digest[offset] & 0x7F) << 24) |
        ((digest[offset + 1] & 0xFF) << 16) |
        ((digest[offset + 2] & 0xFF) << 8) |
        (digest[offset + 3] & 0xFF);

    final mod = math.pow(10, digits).toInt();
    return (binary % mod).toString().padLeft(digits, '0');
  }
}

const String _b32Alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';

Uint8List? _decodeBase32(String input) {
  final cleaned = input
      .toUpperCase()
      .replaceAll(RegExp(r'[\s\-=]'), '');
  if (cleaned.isEmpty) return null;

  final out = <int>[];
  var buffer = 0;
  var bitsLeft = 0;

  for (var i = 0; i < cleaned.length; i++) {
    final val = _b32Alphabet.indexOf(cleaned[i]);
    if (val < 0) return null;
    buffer = (buffer << 5) | val;
    bitsLeft += 5;
    if (bitsLeft >= 8) {
      bitsLeft -= 8;
      out.add((buffer >> bitsLeft) & 0xFF);
    }
  }
  return out.isEmpty ? null : Uint8List.fromList(out);
}
