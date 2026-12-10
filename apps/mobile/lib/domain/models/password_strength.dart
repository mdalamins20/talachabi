import 'dart:math' as math;

import 'package:core_crypto/core_crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:zxcvbnm/languages/common.dart' as zxcvbn_common;
import 'package:zxcvbnm/zxcvbnm.dart';

/// 5-level password strength analysis backed locally by `zxcvbnm` (offline)
/// with an O(1) cryptographic entropy fast-path for CSPRNG-generated secrets.
@immutable
class PasswordStrengthResult {
  const PasswordStrengthResult({
    required this.score,
    required this.crackTimeDisplay,
    required this.hasCommonPattern,
    required this.isShort,
  });

  /// 0 = Very weak, 1 = Weak, 2 = Fair, 3 = Strong, 4 = Very strong.
  final int score;
  final String crackTimeDisplay;
  final bool hasCommonPattern;
  final bool isShort;

  static const PasswordStrengthResult empty = PasswordStrengthResult(
    score: 0,
    crackTimeDisplay: '< 1s',
    hasCommonPattern: false,
    isShort: true,
  );
}

class PasswordStrengthEvaluator {
  PasswordStrengthEvaluator._();

  // `zxcvbnm` rebuilds its ranked dictionary map inside `options.copyWith()` on
  // every evaluation. Keeping only `zxcvbn_common.dictionaries` (common
  // passwords + diceware) avoids re-hashing 100k+ Wikipedia/name entries on the
  // UI thread (15x-25x faster) while still detecting common passwords, l33t
  // substitutions, keyboard walks, repeats, sequences, and dates.
  static Zxcvbnm? _zxcvbnInstance;
  static Zxcvbnm get _zxcvbn => _zxcvbnInstance ??= Zxcvbnm(
        dictionaries: zxcvbn_common.dictionaries,
      );

  /// Cap input sent to `zxcvbnm` to prevent O(N^2)/O(2^L) l33t stalls on
  /// 65-128 character secrets.
  static const int _maxZxcvbnInputLength = 64;

  /// Bounded in-memory cache keyed by input hash (never stores plaintext passwords
  /// in cache keys; wiped immediately on vault lock via [clearCache]).
  static const int _maxCacheEntries = 256;
  static final Map<int, PasswordStrengthResult> _cache = {};

  static void clearCache() => _cache.clear();

  /// O(1) exact cryptographic strength for libsodium CSPRNG character passwords.
  /// Runs in < 0.01 ms so dragging the 8-128 length slider stays at 120 FPS.
  static PasswordStrengthResult evaluateGeneratedPassword(
    PasswordGenOptions options,
  ) {
    final length = options.length.clamp(8, 128);
    var poolSize = 0;
    if (options.uppercase) poolSize += options.avoidAmbiguous ? 24 : 26;
    if (options.lowercase) poolSize += options.avoidAmbiguous ? 25 : 26;
    if (options.digits) poolSize += options.avoidAmbiguous ? 8 : 10;
    if (options.symbols) poolSize += options.avoidAmbiguous ? 14 : 26;
    if (poolSize == 0) poolSize = options.avoidAmbiguous ? 25 : 26;

    final entropyBits = length * (math.log(poolSize) / math.ln2);
    return _fromEntropyBits(entropyBits, isShort: length < 12);
  }

  /// O(1) exact cryptographic strength for libsodium CSPRNG passphrases.
  static PasswordStrengthResult evaluateGeneratedPassphrase(
    PassphraseGenOptions options,
  ) {
    final wordCount = options.wordCount.clamp(3, 12);
    var entropyBits =
        wordCount * (math.log(talachabiWordlist.length) / math.ln2);
    if (options.includeNumber) {
      // Uniform digit (0-9) placed at one of `wordCount` positions.
      entropyBits += math.log(10 * wordCount) / math.ln2;
    }
    return _fromEntropyBits(entropyBits, isShort: wordCount < 4);
  }

  static PasswordStrengthResult _fromEntropyBits(
    double bits, {
    required bool isShort,
  }) {
    // Offline slow-hashing estimate at 1e4 guesses/sec (matches zxcvbn scale).
    // log10(guesses) = bits * log10(2).
    final guessesLog10 = bits * 0.3010299956639812;
    final int score;
    final String crackDisplay;
    if (guessesLog10 < 3) {
      score = 0;
      crackDisplay = 'less than a second';
    } else if (guessesLog10 < 6) {
      score = 1;
      crackDisplay = 'minutes';
    } else if (guessesLog10 < 8) {
      score = 2;
      crackDisplay = 'hours';
    } else if (guessesLog10 < 10) {
      score = 3;
      crackDisplay = 'months';
    } else {
      score = 4;
      crackDisplay = guessesLog10 >= 14 ? 'centuries' : 'years';
    }

    return PasswordStrengthResult(
      score: score,
      crackTimeDisplay: crackDisplay,
      hasCommonPattern: false,
      isShort: isShort,
    );
  }

  static PasswordStrengthResult evaluate(
    String password, {
    List<String> userInputs = const [],
  }) {
    if (password.isEmpty) return PasswordStrengthResult.empty;

    final cacheKey = Object.hash(
      password,
      password.length,
      Object.hashAll(userInputs),
    );
    final cached = _cache[cacheKey];
    if (cached != null) return cached;

    final sample = password.length > _maxZxcvbnInputLength
        ? password.substring(0, _maxZxcvbnInputLength)
        : password;
    final result = userInputs.isEmpty
        ? _zxcvbn(sample)
        : _zxcvbn(sample, userInputs);
    final crackDisplay =
        result.crackTimesDisplay.offlineSlowHashing1e4PerSecond;
    final warning = result.feedback.warning;

    final evaluated = PasswordStrengthResult(
      score: result.score.clamp(0, 4),
      crackTimeDisplay: crackDisplay,
      hasCommonPattern: warning != null && warning.isNotEmpty,
      isShort: password.length < 12,
    );

    if (_cache.length >= _maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
    _cache[cacheKey] = evaluated;
    return evaluated;
  }
}
