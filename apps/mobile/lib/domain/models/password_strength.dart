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

  static const Set<String> _commonWeakPasswords = {
    '123456',
    '12345678',
    '123456789',
    '1234567890',
    'password',
    'password1',
    'password123',
    'qwerty',
    'qwerty123',
    'abc123',
    '111111',
    '000000',
    'admin',
    'admin123',
    'welcome',
    'letmein',
    'iloveyou',
    'monkey',
    'dragon',
    'football',
    'bangladesh',
    'dhaka123',
    'pass1234',
    'test1234',
  };

  static final RegExp _seqWeakPattern = RegExp(
    r'(0123|1234|2345|3456|4567|5678|6789|abcd|bcde|qwer|asdf|zxcv|aaaa|1111|0000)',
    caseSensitive: false,
  );

  /// Ultra-fast O(N) (< 0.02 ms) strength evaluator for batch Health Report analysis.
  /// Avoids `zxcvbnm` dictionary re-hashing on the UI thread (eliminates Desktop &
  /// Mobile hangs) while accurately flagging short, common, sequential, low-entropy,
  /// and username/title-reusing passwords.
  static PasswordStrengthResult evaluateFast(
    String password, {
    List<String> userInputs = const [],
  }) {
    if (password.isEmpty) return PasswordStrengthResult.empty;

    final lower = password.toLowerCase();
    final len = password.length;

    // 1. Instant rejection of known weak/common passwords
    if (_commonWeakPasswords.contains(lower)) {
      return const PasswordStrengthResult(
        score: 0,
        crackTimeDisplay: 'less than a second',
        hasCommonPattern: true,
        isShort: true,
      );
    }

    // 2. Check character classes & unique characters
    var hasLower = false;
    var hasUpper = false;
    var hasDigit = false;
    var hasSymbol = false;
    final uniqueChars = <int>{};
    for (var i = 0; i < len; i++) {
      final code = password.codeUnitAt(i);
      uniqueChars.add(code);
      if (code >= 97 && code <= 122) {
        hasLower = true;
      } else if (code >= 65 && code <= 90) {
        hasUpper = true;
      } else if (code >= 48 && code <= 57) {
        hasDigit = true;
      } else {
        hasSymbol = true;
      }
    }

    var pool = 0;
    if (hasLower) pool += 26;
    if (hasUpper) pool += 26;
    if (hasDigit) pool += 10;
    if (hasSymbol) pool += 32;
    if (pool == 0) pool = 26;

    // Effective length discounts heavy character repetition
    final uniqueRatio = uniqueChars.length / len;
    var effectiveBits = len * (math.log(pool) / math.ln2);
    if (uniqueRatio < 0.5) {
      effectiveBits *= (0.4 + uniqueRatio);
    }

    var hasPattern = false;
    if (_seqWeakPattern.hasMatch(lower)) {
      hasPattern = true;
      effectiveBits -= 14;
    }

    // 3. Penalize passwords containing site title or username tokens (>= 3 chars)
    for (final input in userInputs) {
      final token = input.trim().toLowerCase();
      if (token.length < 3) continue;
      final localPart = token.contains('@') ? token.split('@').first : token;
      if ((localPart.length >= 3 && lower.contains(localPart)) ||
          lower.contains(token)) {
        hasPattern = true;
        effectiveBits -= 18;
        break;
      }
    }

    // 4. Short password cap (< 8 chars can never be Strong)
    if (len < 6) {
      effectiveBits = math.min(effectiveBits, 10);
    } else if (len < 8) {
      effectiveBits = math.min(effectiveBits, 19);
    } else if (len < 10 && !hasSymbol) {
      effectiveBits = math.min(effectiveBits, 26);
    }

    final base = _fromEntropyBits(
      math.max(0, effectiveBits),
      isShort: len < 12,
    );
    return PasswordStrengthResult(
      score: base.score,
      crackTimeDisplay: base.crackTimeDisplay,
      hasCommonPattern: hasPattern,
      isShort: base.isShort,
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
    // Never pass userInputs into `zxcvbnm` directly — zxcvbnm rebuilds its entire
    // 40k-word ranked dictionary map on every call with userInputs (causes UI hangs).
    // Instead run cached zxcvbnm once and apply O(1) user-input penalty below.
    final result = _zxcvbn(sample);
    final crackDisplay =
        result.crackTimesDisplay.offlineSlowHashing1e4PerSecond;
    final warning = result.feedback.warning;

    var adjustedScore = result.score.clamp(0, 4);
    var hasPattern = warning != null && warning.isNotEmpty;
    if (userInputs.isNotEmpty) {
      final lower = sample.toLowerCase();
      for (final raw in userInputs) {
        final token = raw.trim().toLowerCase();
        if (token.length < 3) continue;
        final part = token.contains('@') ? token.split('@').first : token;
        if ((part.length >= 3 && lower.contains(part)) || lower.contains(token)) {
          hasPattern = true;
          adjustedScore = math.min(adjustedScore, 1);
          break;
        }
      }
    }

    final evaluated = PasswordStrengthResult(
      score: adjustedScore,
      crackTimeDisplay: crackDisplay,
      hasCommonPattern: hasPattern,
      isShort: password.length < 12,
    );

    if (_cache.length >= _maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
    _cache[cacheKey] = evaluated;
    return evaluated;
  }
}
