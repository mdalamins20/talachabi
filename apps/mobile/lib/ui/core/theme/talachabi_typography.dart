import 'package:flutter/material.dart';

import 'talachabi_colors.dart';

/// Typography and spacing tokens (Spec Sections 5.3 & 5.4).
///
/// Bundled offline fonts:
/// - Inter (Latin UI) with HindSiliguri fallback (Bengali UI, line-height >= 1.5).
/// - JetBrainsMono (passwords, recovery keys, TOTP codes).
class TalachabiTypography {
  const TalachabiTypography._();

  static const String uiFont = 'Inter';
  static const List<String> uiFontFallback = ['HindSiliguri'];
  static const String monoFont = 'JetBrainsMono';

  static TextTheme buildTextTheme(TalachabiColors c, {required bool isBengali}) {
    final primaryFamily = isBengali ? 'HindSiliguri' : uiFont;
    final fallback = isBengali ? const [uiFont] : uiFontFallback;
    // Bengali script needs >= 1.5 line-height so matras/diacritics are never clipped.
    final bodyHeight = isBengali ? 1.55 : 1.5;
    final headingHeight = isBengali ? 1.45 : 1.25;

    return TextTheme(
      displaySmall: TextStyle(
        fontFamily: primaryFamily,
        fontFamilyFallback: fallback,
        fontSize: 28,
        fontWeight: FontWeight.w700,
        height: headingHeight,
        color: c.text,
      ),
      titleLarge: TextStyle(
        fontFamily: primaryFamily,
        fontFamilyFallback: fallback,
        fontSize: 20,
        fontWeight: FontWeight.w600,
        height: headingHeight,
        color: c.text,
      ),
      titleMedium: TextStyle(
        fontFamily: primaryFamily,
        fontFamilyFallback: fallback,
        fontSize: 16,
        fontWeight: FontWeight.w600,
        height: bodyHeight,
        color: c.text,
      ),
      bodyLarge: TextStyle(
        fontFamily: primaryFamily,
        fontFamilyFallback: fallback,
        fontSize: 16,
        fontWeight: FontWeight.w400,
        height: bodyHeight,
        color: c.text,
      ),
      bodyMedium: TextStyle(
        fontFamily: primaryFamily,
        fontFamilyFallback: fallback,
        fontSize: 14,
        fontWeight: FontWeight.w400,
        height: bodyHeight,
        color: c.textMuted,
      ),
      labelLarge: TextStyle(
        fontFamily: primaryFamily,
        fontFamilyFallback: fallback,
        fontSize: 14,
        fontWeight: FontWeight.w500,
        height: bodyHeight,
        color: c.text,
      ),
      bodySmall: TextStyle(
        fontFamily: primaryFamily,
        fontFamilyFallback: fallback,
        fontSize: 12,
        fontWeight: FontWeight.w400,
        height: bodyHeight,
        color: c.textMuted,
      ),
    );
  }

  /// Dedicated monospaced text style for passwords, recovery keys, and codes.
  static TextStyle passwordMono(TalachabiColors c, {double fontSize = 18}) =>
      TextStyle(
        fontFamily: monoFont,
        fontSize: fontSize,
        fontWeight: FontWeight.w500,
        letterSpacing: 0.5,
        height: 1.5,
        color: c.text,
      );
}

/// 8-point-aligned spacing and shape tokens (Spec Section 5.4).
class TalachabiSpace {
  const TalachabiSpace._();

  static const double xxs = 4;
  static const double xs = 8;
  static const double sm = 12;
  static const double md = 16;
  static const double lg = 24;
  static const double xl = 32;

  static const double radiusCard = 12;
  static const double radiusSheet = 16;
  static const double radiusPill = 999;

  /// Minimum interactive touch target (WCAG / Material / Spec Section 5.1).
  static const double minTapTarget = 48;
}
