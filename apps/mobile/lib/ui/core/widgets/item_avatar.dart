import 'package:flutter/material.dart';

/// Circular letter avatar colored deterministically from the item's title hash.
class ItemAvatar extends StatelessWidget {
  const ItemAvatar({
    super.key,
    required this.title,
    this.size = 44,
  });

  final String title;
  final double size;

  static const List<Color> _palette = [
    Color(0xFFF2B134),
    Color(0xFF2DD4BF),
    Color(0xFF60A5FA),
    Color(0xFFA78BFA),
    Color(0xFF34D399),
    Color(0xFFFB923C),
    Color(0xFFF472B6),
  ];

  @override
  Widget build(BuildContext context) {
    final trimmed = title.trim();
    final letter = trimmed.isNotEmpty ? trimmed[0].toUpperCase() : '?';
    var hash = 0;
    for (final unit in trimmed.codeUnits) {
      hash = (hash * 31 + unit) & 0x7FFFFFFF;
    }
    final accent = _palette[hash % _palette.length];

    return Material(
      type: MaterialType.transparency,
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: accent.withValues(alpha: 0.16),
          shape: BoxShape.circle,
          border: Border.all(color: accent.withValues(alpha: 0.4)),
        ),
        child: Text(
          letter,
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                color: accent,
                fontWeight: FontWeight.w700,
              ),
        ),
      ),
    );
  }
}
