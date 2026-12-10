import 'package:flutter/foundation.dart';
import 'package:zxcvbnm/languages/common.dart' as zxcvbn_common;
import 'package:zxcvbnm/languages/en.dart' as zxcvbn_en;
import 'package:zxcvbnm/zxcvbnm.dart';

/// 5-level password strength analysis backed locally by `zxcvbnm` (offline).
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

  static Zxcvbnm? _zxcvbnInstance;
  static Zxcvbnm get _zxcvbn => _zxcvbnInstance ??= Zxcvbnm(
        dictionaries: {
          ...zxcvbn_common.dictionaries,
          ...zxcvbn_en.dictionaries,
        },
      );

  /// Bounded in-memory cache keyed by input hash (never stores plaintext passwords
  /// in cache keys; wiped immediately on vault lock via [clearCache]).
  static const int _maxCacheEntries = 64;
  static final Map<int, PasswordStrengthResult> _cache = {};

  static void clearCache() => _cache.clear();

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

    final result = _zxcvbn(password, userInputs);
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
