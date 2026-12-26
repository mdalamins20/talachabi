import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:vault_model/vault_model.dart';

import '../data/services/autofill_bridge_service.dart';
import 'app_providers.dart';

/// Result returned when attempting to fill a selected login via Android Autofill.
enum AutofillFillOutcome {
  filled,
  domainMismatchBlocked,
  biometricRejected,
  cancelled,
}

@immutable
class AutofillState {
  const AutofillState({
    this.pendingRequest,
    this.serviceEnabled = false,
  });

  final AutofillPendingRequest? pendingRequest;
  final bool serviceEnabled;

  bool get hasPendingFill => pendingRequest is AutofillFillRequest;
  bool get hasPendingSave => pendingRequest is AutofillSaveRequest;

  AutofillState copyWith({
    Object? pendingRequest = _sentinel,
    bool? serviceEnabled,
  }) {
    return AutofillState(
      pendingRequest: identical(pendingRequest, _sentinel)
          ? this.pendingRequest
          : pendingRequest as AutofillPendingRequest?,
      serviceEnabled: serviceEnabled ?? this.serviceEnabled,
    );
  }
}

const Object _sentinel = Object();

final autofillBridgeProvider = Provider<AutofillBridgeGateway>(
  (ref) => MethodChannelAutofillBridge(),
);

/// Manages Android Autofill fill/save requests, strict domain/package verification,
/// and mandatory biometric verification before returning credentials.
class AutofillController extends Notifier<AutofillState> {
  @override
  AutofillState build() {
    final bridge = ref.read(autofillBridgeProvider);
    bridge.setIncomingRequestListener((req) {
      state = state.copyWith(pendingRequest: req);
    });
    ref.onDispose(() => bridge.setIncomingRequestListener(null));
    return const AutofillState();
  }

  Future<void> initialize() async {
    final bridge = ref.read(autofillBridgeProvider);
    final enabled = await bridge.isAutofillServiceEnabled();
    final pending = await bridge.getPendingRequest();
    state = state.copyWith(
      serviceEnabled: enabled,
      pendingRequest: pending ?? state.pendingRequest,
    );
  }

  Future<void> refreshServiceStatus() async {
    final enabled =
        await ref.read(autofillBridgeProvider).isAutofillServiceEnabled();
    state = state.copyWith(serviceEnabled: enabled);
  }

  Future<bool> openAndroidAutofillSettings() async {
    final ok = await ref.read(autofillBridgeProvider).openAutofillSettings();
    return ok;
  }

  /// Strict fail-closed match list for the active [AutofillFillRequest].
  List<VaultItem> matchingLogins(List<VaultItem> allItems) {
    final req = state.pendingRequest;
    if (req is! AutofillFillRequest) return const [];
    return AutofillMatcher.findMatches(allItems, req.target);
  }

  /// Double-checks domain/package match, enforces biometric prompt if available on device
  /// (unless [skipRedundantBiometric] is true because the user JUST authenticated to unlock
  /// for this autofill request), and delivers the selected login to Android's Autofill Dataset.
  Future<AutofillFillOutcome> authenticateAndFill({
    required VaultItem item,
    required String biometricReason,
    bool skipRedundantBiometric = false,
  }) async {
    final req = state.pendingRequest;
    if (req is! AutofillFillRequest) return AutofillFillOutcome.cancelled;

    // Defense-in-depth: re-verify strict domain/package match right before filling.
    final verified = AutofillMatcher.findMatches([item], req.target);
    if (verified.isEmpty) {
      return AutofillFillOutcome.domainMismatchBlocked;
    }

    // Spec Phase 3: Biometric prompt before filling whenever device supports biometrics,
    // without forcing a redundant second prompt seconds after the user already unlocked.
    if (!skipRedundantBiometric) {
      final bio = ref.read(biometricKeyServiceProvider);
      if (await bio.isBiometricAvailable()) {
        final ok = await bio.verifyBiometricPresence(
          localizedReason: biometricReason,
        );
        if (!ok) return AutofillFillOutcome.biometricRejected;
      }
    }

    final login = item.login;
    final filled = await ref.read(autofillBridgeProvider).completeFill(
          username: login?.username ?? '',
          password: login?.password ?? '',
          title: item.title,
        );

    if (filled) {
      state = state.copyWith(pendingRequest: null);
      return AutofillFillOutcome.filled;
    }
    return AutofillFillOutcome.cancelled;
  }

  /// Clears a consumed or dismissed save request (wiping secrets from state).
  void clearPendingRequest() {
    state = state.copyWith(pendingRequest: null);
  }

  /// Cancels an active Android Autofill fill session cleanly.
  Future<void> cancelFill() async {
    state = state.copyWith(pendingRequest: null);
    await ref.read(autofillBridgeProvider).cancelAutofill();
  }
}

final autofillProvider = NotifierProvider<AutofillController, AutofillState>(
  AutofillController.new,
);
