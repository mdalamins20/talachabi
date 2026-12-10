import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../theme/talachabi_colors.dart';
import '../theme/talachabi_typography.dart';

/// Calm warning or danger banner card (`surface2` fill, 1px border, clear icon).
class WarningCard extends StatelessWidget {
  const WarningCard({
    super.key,
    required this.title,
    required this.body,
    this.isDanger = false,
  });

  final String title;
  final String body;
  final bool isDanger;

  @override
  Widget build(BuildContext context) {
    final c = context.tc;
    final tint = isDanger ? c.danger : c.warning;

    return Container(
      padding: const EdgeInsets.all(TalachabiSpace.md),
      decoration: BoxDecoration(
        color: c.surface2,
        borderRadius: BorderRadius.circular(TalachabiSpace.radiusCard),
        border: Border.all(color: tint.withValues(alpha: 0.45)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            LucideIcons.triangleAlert,
            color: tint,
            size: 22,
          ),
          const SizedBox(width: TalachabiSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        color: c.text,
                        fontWeight: FontWeight.w600,
                      ),
                ),
                const SizedBox(height: TalachabiSpace.xxs),
                Text(
                  body,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
