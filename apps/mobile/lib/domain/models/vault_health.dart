import 'package:flutter/foundation.dart';
import 'package:vault_model/vault_model.dart';

import 'password_strength.dart';

/// Complete 5-category zero-knowledge password health summary (Spec Section 3.5):
/// weak, reused, old, breached (opt-in HIBP), and missing 2FA (TOTP).
@immutable
class VaultHealthSummary {
  const VaultHealthSummary({
    required this.totalLogins,
    required this.score,
    required this.weakItems,
    required this.reusedItems,
    required this.oldItems,
    required this.breachedItems,
    required this.missing2faItems,
  });

  final int totalLogins;

  /// Overall health score from 0 to 100.
  final int score;
  final List<VaultItem> weakItems;
  final List<VaultItem> reusedItems;
  final List<VaultItem> oldItems;
  final List<VaultItem> breachedItems;
  final List<VaultItem> missing2faItems;

  static VaultHealthSummary analyze(
    List<VaultItem> items, {
    Map<String, int> breachedCountsById = const {},
    DateTime? now,
  }) {
    final logins = items
        .where((i) => !i.deleted && i.type == VaultItemType.login)
        .toList(growable: false);

    if (logins.isEmpty) {
      return const VaultHealthSummary(
        totalLogins: 0,
        score: 100,
        weakItems: [],
        reusedItems: [],
        oldItems: [],
        breachedItems: [],
        missing2faItems: [],
      );
    }

    final currentSec =
        (now ?? DateTime.now().toUtc()).millisecondsSinceEpoch ~/ 1000;
    const oneYearSec = 365 * 24 * 3600;

    final weak = <VaultItem>[];
    final old = <VaultItem>[];
    final breached = <VaultItem>[];
    final missing2fa = <VaultItem>[];
    final passwordBuckets = <String, List<VaultItem>>{};

    for (final item in logins) {
      final pw = item.login?.password ?? '';
      if (pw.isNotEmpty) {
        final strength = PasswordStrengthEvaluator.evaluateFast(
          pw,
          userInputs: [item.title, item.login?.username ?? ''],
        );
        if (strength.score <= 1) {
          weak.add(item);
        }
        passwordBuckets.putIfAbsent(pw, () => []).add(item);
      } else {
        weak.add(item);
      }

      if (item.updatedAt > 0 && (currentSec - item.updatedAt) > oneYearSec) {
        old.add(item);
      }

      if ((breachedCountsById[item.id] ?? 0) > 0) {
        breached.add(item);
      }

      final has2fa = (item.login?.totpSecret ?? '').trim().isNotEmpty ||
          item.login?.passkey != null;
      if (!has2fa) {
        missing2fa.add(item);
      }
    }

    final reused = <VaultItem>[];
    for (final bucket in passwordBuckets.values) {
      if (bucket.length > 1) {
        reused.addAll(bucket);
      }
    }

    final penaltyRatio = ((breached.length * 1.4) +
            (weak.length * 1.0) +
            (reused.length * 0.7) +
            (old.length * 0.3) +
            (missing2fa.length * 0.15)) /
        logins.length;
    final computedScore = (100 - (penaltyRatio * 55)).round().clamp(0, 100);

    return VaultHealthSummary(
      totalLogins: logins.length,
      score: computedScore,
      weakItems: weak,
      reusedItems: reused,
      oldItems: old,
      breachedItems: breached,
      missing2faItems: missing2fa,
    );
  }
}
