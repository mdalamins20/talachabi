import 'package:flutter/material.dart';

import '../../../domain/models/password_strength.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../theme/talachabi_colors.dart';
import '../theme/talachabi_typography.dart';

/// Accessible 5-level password strength bar (always pairs color with text label).
class StrengthMeterBar extends StatelessWidget {
  const StrengthMeterBar({
    super.key,
    required this.result,
    this.showDetails = true,
  });

  final PasswordStrengthResult result;
  final bool showDetails;

  static String labelForScore(AppLocalizations l10n, int score) {
    return switch (score.clamp(0, 4)) {
      0 => l10n.strengthVeryWeak,
      1 => l10n.strengthWeak,
      2 => l10n.strengthFair,
      3 => l10n.strengthStrong,
      _ => l10n.strengthVeryStrong,
    };
  }

  @override
  Widget build(BuildContext context) {
    final c = context.tc;
    final l10n = AppLocalizations.of(context);
    final activeColor = TalachabiColors.strengthColor(result.score);
    final label = labelForScore(l10n, result.score);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    final String tip;
    if (result.score >= 3) {
      tip = l10n.strengthTipGood;
    } else if (result.hasCommonPattern) {
      tip = l10n.strengthTipAvoidCommon;
    } else {
      tip = l10n.strengthTipAddLength;
    }

    return Semantics(
      label: '$label. ${l10n.crackTimeEstimate(result.crackTimeDisplay)}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              for (var i = 0; i < 5; i++) ...[
                Expanded(
                  child: AnimatedContainer(
                    duration: reduceMotion
                        ? Duration.zero
                        : const Duration(milliseconds: 180),
                    curve: Curves.easeOut,
                    height: 6,
                    decoration: BoxDecoration(
                      color: i <= result.score ? activeColor : c.surface2,
                      borderRadius: BorderRadius.circular(
                        TalachabiSpace.radiusPill,
                      ),
                    ),
                  ),
                ),
                if (i < 4) const SizedBox(width: 6),
              ],
            ],
          ),
          const SizedBox(height: TalachabiSpace.xs),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                label,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: activeColor,
                      fontWeight: FontWeight.w600,
                    ),
              ),
              if (showDetails)
                Flexible(
                  child: Text(
                    l10n.crackTimeEstimate(result.crackTimeDisplay),
                    style: Theme.of(context).textTheme.bodySmall,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                  ),
                ),
            ],
          ),
          if (showDetails) ...[
            const SizedBox(height: TalachabiSpace.xxs),
            Text(
              tip,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ],
      ),
    );
  }
}
