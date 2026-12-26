import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:vault_model/vault_model.dart';

/// Pending request delivered from Android's `TalachabiAutofillService`.
sealed class AutofillPendingRequest {
  const AutofillPendingRequest({required this.target});
  final AutofillTarget target;
}

/// Request to authenticate and fill credentials into a matched Android app or web page.
@immutable
final class AutofillFillRequest extends AutofillPendingRequest {
  const AutofillFillRequest({
    required super.target,
    required this.hasUsernameField,
    required this.hasPasswordField,
  });

  final bool hasUsernameField;
  final bool hasPasswordField;
}

/// Request triggered by Android's native "Save to Talachabi?" prompt.
@immutable
final class AutofillSaveRequest extends AutofillPendingRequest {
  const AutofillSaveRequest({
    required super.target,
    required this.username,
    required this.password,
  });

  final String username;
  final String password;

  /// Never expose secret password in logs or `toString()`.
  @override
  String toString() =>
      'AutofillSaveRequest(target: ${target.displayTarget})';
}

/// Abstract bridge over Android's `com.talachabi/autofill` MethodChannel.
abstract interface class AutofillBridgeGateway {
  void setIncomingRequestListener(
    void Function(AutofillPendingRequest request)? listener,
  );

  Future<AutofillPendingRequest?> getPendingRequest();

  Future<bool> completeFill({
    required String username,
    required String password,
    required String title,
  });

  Future<void> cancelAutofill();

  Future<bool> isAutofillServiceEnabled();

  Future<bool> openAutofillSettings();
}

/// Production MethodChannel implementation talking to `MainActivity.kt`.
class MethodChannelAutofillBridge implements AutofillBridgeGateway {
  MethodChannelAutofillBridge({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('com.talachabi/autofill') {
    _channel.setMethodCallHandler(_handleNativeCall);
  }

  final MethodChannel _channel;
  void Function(AutofillPendingRequest request)? _listener;

  @override
  void setIncomingRequestListener(
    void Function(AutofillPendingRequest request)? listener,
  ) {
    _listener = listener;
  }

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    if (call.method == 'onAutofillRequest' && call.arguments is Map) {
      final parsed = parsePayload(
        Map<String, dynamic>.from(call.arguments as Map),
      );
      if (parsed != null) {
        _listener?.call(parsed);
      }
    }
    return null;
  }

  @override
  Future<AutofillPendingRequest?> getPendingRequest() async {
    try {
      final raw = await _channel.invokeMethod<dynamic>(
        'getPendingAutofillRequest',
      );
      if (raw is! Map) return null;
      return parsePayload(Map<String, dynamic>.from(raw));
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  @override
  Future<bool> completeFill({
    required String username,
    required String password,
    required String title,
  }) async {
    try {
      return await _channel.invokeMethod<bool>('completeAutofillFill', {
            'username': username,
            'password': password,
            'title': title,
          }) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<void> cancelAutofill() async {
    try {
      await _channel.invokeMethod<bool>('cancelAutofill');
    } on MissingPluginException {
      // No-op on non-Android / tests.
    } on PlatformException {
      // Ignore platform cancel errors.
    }
  }

  @override
  Future<bool> isAutofillServiceEnabled() async {
    try {
      return await _channel.invokeMethod<bool>('isAutofillServiceEnabled') ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<bool> openAutofillSettings() async {
    try {
      return await _channel.invokeMethod<bool>('openAutofillSettings') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @visibleForTesting
  static AutofillPendingRequest? parsePayload(Map<String, dynamic> raw) {
    final mode = raw['mode'] as String?;
    final pkg = raw['packageName'] as String?;
    final appName = raw['appName'] as String?;
    final webDomain = raw['webDomain'] as String?;
    final isBrowser = raw['isBrowser'] as bool? ?? false;

    final target = AutofillTarget(
      packageName: pkg,
      appName: appName,
      webDomain: webDomain,
      isBrowser: isBrowser,
    );

    if (mode == 'fill') {
      return AutofillFillRequest(
        target: target,
        hasUsernameField: raw['hasUsernameField'] as bool? ?? false,
        hasPasswordField: raw['hasPasswordField'] as bool? ?? false,
      );
    }
    if (mode == 'save') {
      return AutofillSaveRequest(
        target: target,
        username: raw['username'] as String? ?? '',
        password: raw['password'] as String? ?? '',
      );
    }
    return null;
  }
}
