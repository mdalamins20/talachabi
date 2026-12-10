import 'package:flutter/material.dart';

/// Talachabi Design System color tokens (Spec Section 5.2).
/// Verified for WCAG AA (>= 4.5:1 body contrast) in both Dark and Light themes.
@immutable
class TalachabiColors extends ThemeExtension<TalachabiColors> {
  const TalachabiColors({
    required this.bg,
    required this.surface,
    required this.surface2,
    required this.border,
    required this.primary,
    required this.onPrimary,
    required this.accent,
    required this.text,
    required this.textMuted,
    required this.success,
    required this.warning,
    required this.danger,
  });

  final Color bg;
  final Color surface;
  final Color surface2;
  final Color border;
  final Color primary;
  final Color onPrimary;
  final Color accent;
  final Color text;
  final Color textMuted;
  final Color success;
  final Color warning;
  final Color danger;

  /// Default Dark Theme tokens.
  static const TalachabiColors dark = TalachabiColors(
    bg: Color(0xFF0E1116),
    surface: Color(0xFF161B22),
    surface2: Color(0xFF1F2630),
    border: Color(0xFF2A3340),
    primary: Color(0xFFF2B134),
    onPrimary: Color(0xFF1A1405),
    accent: Color(0xFF2DD4BF),
    text: Color(0xFFE8ECF1),
    textMuted: Color(0xFF98A2B3),
    success: Color(0xFF3DD68C),
    warning: Color(0xFFF5A524),
    danger: Color(0xFFF2555A),
  );

  /// Light Theme tokens (primary darkened to #B7770B for WCAG AA contrast).
  static const TalachabiColors light = TalachabiColors(
    bg: Color(0xFFF7F8FA),
    surface: Color(0xFFFFFFFF),
    surface2: Color(0xFFEEF1F5),
    border: Color(0xFFDDE2E9),
    primary: Color(0xFFB7770B),
    onPrimary: Color(0xFFFFFFFF),
    accent: Color(0xFF0F9F8F),
    text: Color(0xFF0F1720),
    textMuted: Color(0xFF5B6778),
    success: Color(0xFF1F9D61),
    warning: Color(0xFFC77700),
    danger: Color(0xFFD1343A),
  );

  /// 5-level password strength scale colors (Spec Section 5.2).
  /// Always pair with a localized text label for accessibility.
  static const List<Color> strengthScale = [
    Color(0xFFF2555A), // 0: Very weak
    Color(0xFFF5853F), // 1: Weak
    Color(0xFFF5C542), // 2: Fair
    Color(0xFF7ED957), // 3: Strong
    Color(0xFF2DD4BF), // 4: Very strong
  ];

  static Color strengthColor(int score) =>
      strengthScale[score.clamp(0, strengthScale.length - 1)];

  @override
  TalachabiColors copyWith({
    Color? bg,
    Color? surface,
    Color? surface2,
    Color? border,
    Color? primary,
    Color? onPrimary,
    Color? accent,
    Color? text,
    Color? textMuted,
    Color? success,
    Color? warning,
    Color? danger,
  }) {
    return TalachabiColors(
      bg: bg ?? this.bg,
      surface: surface ?? this.surface,
      surface2: surface2 ?? this.surface2,
      border: border ?? this.border,
      primary: primary ?? this.primary,
      onPrimary: onPrimary ?? this.onPrimary,
      accent: accent ?? this.accent,
      text: text ?? this.text,
      textMuted: textMuted ?? this.textMuted,
      success: success ?? this.success,
      warning: warning ?? this.warning,
      danger: danger ?? this.danger,
    );
  }

  @override
  TalachabiColors lerp(ThemeExtension<TalachabiColors>? other, double t) {
    if (other is! TalachabiColors) return this;
    return TalachabiColors(
      bg: Color.lerp(bg, other.bg, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surface2: Color.lerp(surface2, other.surface2, t)!,
      border: Color.lerp(border, other.border, t)!,
      primary: Color.lerp(primary, other.primary, t)!,
      onPrimary: Color.lerp(onPrimary, other.onPrimary, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      text: Color.lerp(text, other.text, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      success: Color.lerp(success, other.success, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
    );
  }
}

extension TalachabiThemeContext on BuildContext {
  TalachabiColors get tc =>
      Theme.of(this).extension<TalachabiColors>() ?? TalachabiColors.dark;
}
