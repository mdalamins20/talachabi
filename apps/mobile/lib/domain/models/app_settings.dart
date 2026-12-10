import 'package:flutter/material.dart';

/// Allowed auto-lock timeouts.
/// Spec Section 3.3: "never" is explicitly NOT allowed on mobile (Android/iOS),
/// and is permitted ONLY on desktop (Windows/Linux/macOS).
enum AutoLockDuration {
  immediate(0),
  seconds30(30),
  minute1(60),
  minutes5(300),
  never(-1);

  const AutoLockDuration(this.seconds);
  final int seconds;

  bool get isNever => this == AutoLockDuration.never;

  Duration get duration => Duration(seconds: seconds < 0 ? 0 : seconds);

  static List<AutoLockDuration> allowedFor({required bool isDesktop}) {
    if (isDesktop) return AutoLockDuration.values;
    return const [
      AutoLockDuration.immediate,
      AutoLockDuration.seconds30,
      AutoLockDuration.minute1,
      AutoLockDuration.minutes5,
    ];
  }

  static AutoLockDuration fromSeconds(int value, {bool allowNever = false}) {
    if (value < 0) {
      return allowNever ? AutoLockDuration.never : AutoLockDuration.minute1;
    }
    for (final item in AutoLockDuration.values) {
      if (item.seconds == value) return item;
    }
    return AutoLockDuration.minute1;
  }
}

/// Non-sensitive user preferences stored in `talachabi-prefs.json`.
/// Strictly NEVER stores master password, vault key, recovery key, or item data.
@immutable
class AppSettings {
  const AppSettings({
    this.themeMode = ThemeMode.dark,
    this.localeCode = 'en',
    this.autoLock = AutoLockDuration.minute1,
    this.clipboardTimeoutSeconds = 30,
    this.flagSecureEnabled = true,
    this.biometricEnabled = false,
    this.onboardingCompleted = false,
    this.breachCheckEnabled = false,
  });

  final ThemeMode themeMode;
  final String localeCode;
  final AutoLockDuration autoLock;
  final int clipboardTimeoutSeconds;
  final bool flagSecureEnabled;
  final bool biometricEnabled;
  final bool onboardingCompleted;

  /// Opt-in HIBP k-anonymity breach check (Spec Section 3.5: OFF by default).
  final bool breachCheckEnabled;

  Locale get locale => Locale(localeCode);
  bool get isBengali => localeCode == 'bn';

  AppSettings copyWith({
    ThemeMode? themeMode,
    String? localeCode,
    AutoLockDuration? autoLock,
    int? clipboardTimeoutSeconds,
    bool? flagSecureEnabled,
    bool? biometricEnabled,
    bool? onboardingCompleted,
    bool? breachCheckEnabled,
  }) {
    return AppSettings(
      themeMode: themeMode ?? this.themeMode,
      localeCode: localeCode ?? this.localeCode,
      autoLock: autoLock ?? this.autoLock,
      clipboardTimeoutSeconds:
          clipboardTimeoutSeconds ?? this.clipboardTimeoutSeconds,
      flagSecureEnabled: flagSecureEnabled ?? this.flagSecureEnabled,
      biometricEnabled: biometricEnabled ?? this.biometricEnabled,
      onboardingCompleted: onboardingCompleted ?? this.onboardingCompleted,
      breachCheckEnabled: breachCheckEnabled ?? this.breachCheckEnabled,
    );
  }

  Map<String, dynamic> toJson() => {
        'themeMode': themeMode.name,
        'localeCode': localeCode,
        'autoLockSeconds': autoLock.seconds,
        'clipboardTimeoutSeconds': clipboardTimeoutSeconds,
        'flagSecureEnabled': flagSecureEnabled,
        'biometricEnabled': biometricEnabled,
        'onboardingCompleted': onboardingCompleted,
        'breachCheckEnabled': breachCheckEnabled,
      };

  factory AppSettings.fromJson(
    Map<String, dynamic> json, {
    bool allowDesktopNever = false,
  }) {
    final themeName = json['themeMode'] as String? ?? 'dark';
    final themeMode = switch (themeName) {
      'light' => ThemeMode.light,
      'system' => ThemeMode.system,
      _ => ThemeMode.dark,
    };
    final locale = json['localeCode'] as String? ?? 'en';
    final clipSeconds = (json['clipboardTimeoutSeconds'] as int? ?? 30).clamp(15, 120);

    return AppSettings(
      themeMode: themeMode,
      localeCode: (locale == 'bn') ? 'bn' : 'en',
      autoLock: AutoLockDuration.fromSeconds(
        json['autoLockSeconds'] as int? ?? 60,
        allowNever: allowDesktopNever,
      ),
      clipboardTimeoutSeconds: clipSeconds,
      flagSecureEnabled: json['flagSecureEnabled'] as bool? ?? true,
      biometricEnabled: json['biometricEnabled'] as bool? ?? false,
      onboardingCompleted: json['onboardingCompleted'] as bool? ?? false,
      breachCheckEnabled: json['breachCheckEnabled'] as bool? ?? false,
    );
  }
}
