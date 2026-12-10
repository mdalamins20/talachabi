import 'dart:async';

import 'package:flutter/services.dart';

/// Platform security bridge for Android FLAG_SECURE, sensitive clipboard with
/// auto-clear, non-blocking root detection, and boot count verification.
class PlatformSecurityService {
  PlatformSecurityService({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('com.talachabi/security');

  final MethodChannel _channel;
  Timer? _clipboardClearTimer;

  /// Enables or disables Android `FLAG_SECURE` (blocks screenshots & recents preview).
  Future<void> setSecureScreen(bool enabled) async {
    try {
      await _channel.invokeMethod<bool>('setSecureScreen', {
        'enabled': enabled,
      });
    } on MissingPluginException {
      // Non-Android / unit test environment: gracefully no-op.
    } on PlatformException {
      // Ignore unsupported platform state without crashing vault UX.
    }
  }

  /// Copies [text] with the OS sensitive clipboard flag and schedules automatic
  /// clearing after [clearAfterSeconds] (default 30s).
  Future<void> copySensitive(
    String text, {
    required int clearAfterSeconds,
  }) async {
    _clipboardClearTimer?.cancel();

    var usedNative = false;
    try {
      usedNative = await _channel.invokeMethod<bool>(
            'copySensitiveToClipboard',
            {'text': text},
          ) ??
          false;
    } on MissingPluginException {
      usedNative = false;
    } on PlatformException {
      usedNative = false;
    }

    if (!usedNative) {
      await Clipboard.setData(ClipboardData(text: text));
    }

    if (clearAfterSeconds > 0) {
      _clipboardClearTimer = Timer(
        Duration(seconds: clearAfterSeconds),
        () => clearClipboardIfMatches(text),
      );
    }
  }

  /// Clears clipboard only if it still holds [expected] so user's later copies aren't wiped.
  Future<void> clearClipboardIfMatches(String expected) async {
    try {
      final cleared = await _channel.invokeMethod<bool>(
            'clearClipboardIfMatches',
            {'expected': expected},
          ) ??
          false;
      if (cleared) return;
    } on MissingPluginException {
      // Fall through to Flutter Clipboard API.
    } on PlatformException {
      // Fall through to Flutter Clipboard API.
    }

    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      if (data?.text == expected) {
        await Clipboard.setData(const ClipboardData(text: ''));
      }
    } catch (_) {
      // Never throw on background clipboard cleanup.
    }
  }

  /// Non-blocking check for common root/jailbreak indicators (warn only, never block).
  Future<bool> isDeviceCompromised() async {
    try {
      return await _channel.invokeMethod<bool>('isDeviceCompromised') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Returns OS boot count when supported (Android N+), or -1 if unavailable.
  Future<int> getBootCount() async {
    try {
      return await _channel.invokeMethod<int>('getBootCount') ?? -1;
    } on MissingPluginException {
      return -1;
    } on PlatformException {
      return -1;
    }
  }

  void dispose() {
    _clipboardClearTimer?.cancel();
  }
}
