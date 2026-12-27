import 'dart:async';
import 'dart:convert';

import 'package:core_crypto/core_crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sodium/sodium_sumo.dart';
import 'package:sync_drive/sync_drive.dart';
import 'package:vault_model/vault_model.dart';

import '../data/repositories/vault_repository.dart';
import '../data/services/autofill_bridge_service.dart';
import '../data/services/biometric_key_service.dart';
import '../data/services/cloud_auth_service.dart';
import '../data/services/desktop_google_oauth_service.dart';
import '../data/services/hibp_breach_service.dart';
import '../data/services/local_vault_storage.dart';
import '../data/services/platform_security_service.dart';
import '../data/services/qr_pairing_service.dart';
import '../data/services/recovery_pdf_service.dart';
import '../data/services/settings_storage_service.dart';
import '../domain/models/app_settings.dart';
import '../domain/models/password_strength.dart';
import 'autofill_controller.dart';
import 'sync_controller.dart';

/// Overridden at app startup with initialized `SodiumSumo` from `sodium_libs`.
final sodiumProvider = Provider<SodiumSumo>(
  (ref) => throw UnimplementedError('sodiumProvider must be overridden at startup'),
);

final coreCryptoProvider = Provider<CoreCrypto>(
  (ref) => CoreCrypto(ref.watch(sodiumProvider)),
);

final platformSecurityProvider = Provider<PlatformSecurityService>((ref) {
  final service = PlatformSecurityService();
  ref.onDispose(service.dispose);
  return service;
});

final localVaultStorageProvider = Provider<LocalVaultStorage>(
  (ref) => LocalVaultStorage(),
);

final settingsStorageProvider = Provider<SettingsStorageService>(
  (ref) => SettingsStorageService(),
);

final biometricKeyServiceProvider = Provider<BiometricKeyService>(
  (ref) => BiometricKeyService(
    crypto: ref.watch(coreCryptoProvider),
    platformSecurity: ref.watch(platformSecurityProvider),
  ),
);

final recoveryPdfServiceProvider = Provider<RecoveryPdfService>(
  (ref) => const RecoveryPdfService(),
);

final qrPairingServiceProvider = Provider<QrPairingService>(
  (ref) => QrPairingService(
    crypto: ref.watch(coreCryptoProvider),
    storage: ref.watch(localVaultStorageProvider),
  ),
);

final hibpBreachServiceProvider = Provider<HibpBreachService>(
  (ref) => HibpBreachService(),
);

final vaultRepositoryProvider = Provider<VaultRepository>(
  (ref) => VaultRepository(
    crypto: ref.watch(coreCryptoProvider),
    storage: ref.watch(localVaultStorageProvider),
  ),
);

final desktopGoogleOAuthProvider = Provider<DesktopGoogleOAuthService>(
  (ref) => DesktopGoogleOAuthService(crypto: ref.watch(coreCryptoProvider)),
);

final cloudAuthGatewayProvider = Provider<CloudAuthGateway>(
  (ref) => GoogleFirebaseAuthGateway(
    desktopOAuth: ref.watch(desktopGoogleOAuthProvider),
  ),
);

final driveSyncClientProvider = Provider<DriveVaultSyncClient>(
  (ref) => GoogleDriveAppDataClient(
    accessTokenProvider: () =>
        ref.read(cloudAuthGatewayProvider).getDriveAccessToken(),
  ),
);

final vaultSyncEngineProvider = Provider<VaultSyncEngine>(
  (ref) => VaultSyncEngine(client: ref.watch(driveSyncClientProvider)),
);

/// Overridable in tests so debounced auto-sync can be verified rapidly.
final syncDebounceDurationProvider = Provider<Duration>(
  (ref) => SyncController.defaultDebounce,
);

/// True on Windows, Linux, and macOS desktop platforms (overridable in tests).
final isDesktopPlatformProvider = Provider<bool>((ref) {
  return defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.linux ||
      defaultTargetPlatform == TargetPlatform.macOS;
});

/// Incremented by desktop `Ctrl/Cmd + F` shortcut to focus the Vault search bar.
class _SearchFocusTriggerNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void trigger() => state++;
}

final vaultSearchFocusTriggerProvider =
    NotifierProvider<_SearchFocusTriggerNotifier, int>(
  _SearchFocusTriggerNotifier.new,
);

/// Manages non-sensitive app preferences (Theme, Locale, Auto-lock, Clipboard, FLAG_SECURE).
class SettingsNotifier extends Notifier<AppSettings> {
  @override
  AppSettings build() => const AppSettings();

  Future<void> load() async {
    final isDesktop = ref.read(isDesktopPlatformProvider);
    final loaded = await ref
        .read(settingsStorageProvider)
        .load(allowDesktopNever: isDesktop);
    state = loaded;
    await ref.read(platformSecurityProvider).setSecureScreen(
          loaded.flagSecureEnabled,
        );
  }

  Future<void> _persist(AppSettings next) async {
    state = next;
    await ref.read(settingsStorageProvider).save(next);
  }

  Future<void> setThemeMode(ThemeMode mode) =>
      _persist(state.copyWith(themeMode: mode));

  Future<void> setLocaleCode(String code) =>
      _persist(state.copyWith(localeCode: code == 'bn' ? 'bn' : 'en'));

  Future<void> setAutoLock(AutoLockDuration duration) {
    final isDesktop = ref.read(isDesktopPlatformProvider);
    final safeDuration = (!isDesktop && duration.isNever)
        ? AutoLockDuration.minute1
        : duration;
    return _persist(state.copyWith(autoLock: safeDuration));
  }

  Future<void> setClipboardTimeout(int seconds) =>
      _persist(state.copyWith(clipboardTimeoutSeconds: seconds));

  Future<void> setFlagSecure(bool enabled) async {
    await ref.read(platformSecurityProvider).setSecureScreen(enabled);
    await _persist(state.copyWith(flagSecureEnabled: enabled));
  }

  Future<void> setBiometricEnabled(bool enabled) =>
      _persist(state.copyWith(biometricEnabled: enabled));

  Future<void> completeOnboarding() =>
      _persist(state.copyWith(onboardingCompleted: true));

  Future<void> setBreachCheckEnabled(bool enabled) =>
      _persist(state.copyWith(breachCheckEnabled: enabled));
}

final settingsProvider = NotifierProvider<SettingsNotifier, AppSettings>(
  SettingsNotifier.new,
);

/// Lifecycle phase of the local zero-knowledge vault session.
enum VaultSessionPhase {
  loading,
  noVault,
  awaitingRecoveryConfirmation,
  locked,
  unlocked,
}

/// Immutable snapshot of the vault session state exposed to UI widgets.
/// Never contains the master password or raw Vault Key bytes.
@immutable
class VaultSessionState {
  const VaultSessionState({
    this.phase = VaultSessionPhase.loading,
    this.items = const [],
    this.pendingRecoveryKey,
    this.isBusy = false,
    this.failedAttempts = 0,
    this.lockoutUntil,
    this.isDeviceCompromised = false,
    this.biometricReady = false,
    this.biometricAvailableOnDevice = false,
    this.unlockedViaRecoveryKey = false,
    this.justLinkedViaQr = false,
  });

  final VaultSessionPhase phase;
  final List<VaultItem> items;

  /// Populated ONLY once during initial vault creation or explicit key rotation,
  /// then cleared immediately after the user confirms saving it.
  final String? pendingRecoveryKey;
  final bool isBusy;
  final int failedAttempts;
  final DateTime? lockoutUntil;
  final bool isDeviceCompromised;
  final bool biometricReady;
  final bool biometricAvailableOnDevice;
  final bool unlockedViaRecoveryKey;
  final bool justLinkedViaQr;

  List<VaultItem> get credentialItems => items
      .where((i) => !i.deleted && i.type != VaultItemType.folder)
      .toList(growable: false);

  List<VaultItem> get folders => items
      .where((i) => !i.deleted && i.type == VaultItemType.folder)
      .toList(growable: false);

  int get remainingLockoutSeconds {
    if (lockoutUntil == null) return 0;
    final diff = lockoutUntil!.difference(DateTime.now()).inSeconds;
    return diff > 0 ? diff : 0;
  }

  VaultSessionState copyWith({
    VaultSessionPhase? phase,
    List<VaultItem>? items,
    Object? pendingRecoveryKey = _sentinel,
    bool? isBusy,
    int? failedAttempts,
    Object? lockoutUntil = _sentinel,
    bool? isDeviceCompromised,
    bool? biometricReady,
    bool? biometricAvailableOnDevice,
    bool? unlockedViaRecoveryKey,
    bool? justLinkedViaQr,
  }) {
    return VaultSessionState(
      phase: phase ?? this.phase,
      items: items ?? this.items,
      pendingRecoveryKey: identical(pendingRecoveryKey, _sentinel)
          ? this.pendingRecoveryKey
          : pendingRecoveryKey as String?,
      isBusy: isBusy ?? this.isBusy,
      failedAttempts: failedAttempts ?? this.failedAttempts,
      lockoutUntil: identical(lockoutUntil, _sentinel)
          ? this.lockoutUntil
          : lockoutUntil as DateTime?,
      isDeviceCompromised: isDeviceCompromised ?? this.isDeviceCompromised,
      biometricReady: biometricReady ?? this.biometricReady,
      biometricAvailableOnDevice:
          biometricAvailableOnDevice ?? this.biometricAvailableOnDevice,
      unlockedViaRecoveryKey:
          unlockedViaRecoveryKey ?? this.unlockedViaRecoveryKey,
      justLinkedViaQr: justLinkedViaQr ?? this.justLinkedViaQr,
    );
  }
}

const Object _sentinel = Object();

/// Owns the active in-memory [SecureKey] (VK), encrypted [VaultEnvelope],
/// idle/background auto-lock timers, and exponential unlock rate limiting.
class VaultSessionNotifier extends Notifier<VaultSessionState> {
  SecureKey? _vaultKey;
  VaultEnvelope? _envelope;
  Timer? _idleTimer;
  Timer? _revocationTimer;
  Timer? _linkedSyncDebounceTimer;
  bool _linkedSyncInFlight = false;
  bool _linkedSyncPendingAfter = false;
  bool _linkedSyncPreferLocalHeader = false;
  bool _qrApproveInFlight = false;
  DateTime? _backgroundedAt;
  DateTime? _lastActivityResetAt;
  DateTime? _lastAuthenticatedAt;
  int _sessionEpoch = 0;
  int _autoLockSuspendCount = 0;
  bool _disposed = false;

  /// Temporarily suspends background auto-lock while an in-app native activity
  /// (e.g. ZXing QR Camera Scanner or Google Sign-In dialog) covers MainActivity.
  void suspendAutoLock() {
    _autoLockSuspendCount++;
  }

  /// Restores background auto-lock after the temporary native activity closes.
  void resumeAutoLock() {
    if (_autoLockSuspendCount > 0) {
      _autoLockSuspendCount--;
    }
    _backgroundedAt = null;
    if (state.phase == VaultSessionPhase.unlocked) {
      _resetIdleTimer();
    }
  }

  /// True for 45 seconds immediately after unlocking via Master Password or Biometrics,
  /// allowing Android Autofill to avoid asking for a redundant second prompt.
  bool get recentlyAuthenticatedForAutofill {
    final ts = _lastAuthenticatedAt;
    if (ts == null) return false;
    return DateTime.now().difference(ts) <= const Duration(seconds: 45);
  }

  /// Exposed strictly for [SyncController] within the app layer.
  VaultEnvelope? get activeEnvelope => _envelope;
  SecureKey? get activeVaultKey => _vaultKey;
  int get sessionEpoch => _sessionEpoch;

  /// Returns an isolated native [SecureKey] clone owned by the caller (who MUST
  /// dispose it in a `finally` block). Prevents libsodium Use-After-Free crashes
  /// if auto-lock disposes `_vaultKey` while an async cloud sync is in flight.
  SecureKey? cloneActiveVaultKey() {
    final vk = _vaultKey;
    if (vk == null || state.phase != VaultSessionPhase.unlocked) return null;
    try {
      return vk.copy();
    } catch (_) {
      return null;
    }
  }

  @override
  VaultSessionState build() {
    ref.onDispose(() {
      _disposed = true;
      _idleTimer?.cancel();
      _revocationTimer?.cancel();
      _linkedSyncDebounceTimer?.cancel();
      _disposeKeyMaterial();
    });
    return const VaultSessionState();
  }

  Future<void> initialize({
    Duration minSplashDuration = const Duration(milliseconds: 350),
  }) async {
    final minDelay = Future<void>.delayed(minSplashDuration);
    await ref.read(settingsProvider.notifier).load();
    await ref.read(syncStatusProvider.notifier).restoreSessionSilently();
    await ref.read(autofillProvider.notifier).initialize();
    final repo = ref.read(vaultRepositoryProvider);
    final platform = ref.read(platformSecurityProvider);
    final bio = ref.read(biometricKeyServiceProvider);

    final hasVault = await repo.hasVault();
    final ownLinkedId =
        hasVault ? await ref.read(localVaultStorageProvider).readOwnLinkedDeviceId() : null;
    if (hasVault && ownLinkedId != null) {
      final revoked = await ref
          .read(qrPairingServiceProvider)
          .checkOwnDeviceRevoked(ownLinkedId);
      if (revoked) {
        await _wipeLocalForRemoteLogout();
        await minDelay;
        state = state.copyWith(
          phase: VaultSessionPhase.noVault,
          isDeviceCompromised: await platform.isDeviceCompromised(),
          biometricAvailableOnDevice: await bio.isBiometricAvailable(),
          biometricReady: false,
          failedAttempts: 0,
        );
        return;
      }
    }

    final compromised = await platform.isDeviceCompromised();
    final bioAvailable = await bio.isBiometricAvailable();
    final bioReady = hasVault &&
        ref.read(settingsProvider).biometricEnabled &&
        await bio.canUseBiometricUnlockNow();
    final failed = await bio.getFailedAttempts();
    await minDelay;

    state = state.copyWith(
      phase: hasVault ? VaultSessionPhase.locked : VaultSessionPhase.noVault,
      isDeviceCompromised: compromised,
      biometricAvailableOnDevice: bioAvailable,
      biometricReady: bioReady,
      failedAttempts: failed,
    );
  }

  /// Persists a remote encrypted vault downloaded on a new device (Device B)
  /// or adopted when replacing an empty local vault, and transitions straight
  /// to the Unlock screen so the user can enter their Master Password.
  Future<void> adoptRestoredEnvelope(VaultEnvelope remoteEnvelope) async {
    _idleTimer?.cancel();
    _lastActivityResetAt = null;
    _sessionEpoch++;
    _disposeKeyMaterial();
    _envelope = remoteEnvelope;
    await ref.read(qrPairingServiceProvider).saveOwnLinkedDeviceId(null);
    await ref.read(qrPairingServiceProvider).saveSyncRoomId(null);
    await ref.read(localVaultStorageProvider).clearSealedPendingLogins();
    await ref.read(localVaultStorageProvider).deleteSealPublicKey();
    await ref.read(biometricKeyServiceProvider).clearBiometricKey();
    _revocationTimer?.cancel();
    await ref.read(vaultRepositoryProvider).saveRestoredEnvelope(remoteEnvelope);
    await ref.read(settingsProvider.notifier).completeOnboarding();
    state = state.copyWith(
      phase: VaultSessionPhase.locked,
      items: const [],
      pendingRecoveryKey: null,
      failedAttempts: 0,
      lockoutUntil: null,
      biometricReady: false,
    );
  }

  /// Replaces the local encrypted vault with a merged cloud envelope and refreshes RAM items.
  /// Guards against race conditions when auto-lock occurs during an in-flight sync.
  Future<void> applySyncedEnvelope(
    VaultEnvelope mergedEnvelope, {
    int? expectedEpoch,
  }) async {
    if (expectedEpoch != null && _sessionEpoch != expectedEpoch) return;
    final vkCopy = cloneActiveVaultKey();
    if (vkCopy == null) return;

    try {
      final refreshedItems = await ref
          .read(vaultRepositoryProvider)
          .persistMergedEnvelopeAndDecrypt(
            envelope: mergedEnvelope,
            vaultKey: vkCopy,
          );
      if ((expectedEpoch != null && _sessionEpoch != expectedEpoch) ||
          state.phase != VaultSessionPhase.unlocked) {
        return;
      }
      _envelope = mergedEnvelope;
      state = state.copyWith(items: refreshedItems);
    } finally {
      vkCopy.dispose();
    }
  }

  /// Creates a new local vault and transitions to the one-time Recovery Key screen.
  Future<void> createVault(String masterPassword) async {
    state = state.copyWith(isBusy: true);
    try {
      final repo = ref.read(vaultRepositoryProvider);
      final created = await repo.createVault(masterPassword: masterPassword);

      _sessionEpoch++;
      _disposeKeyMaterial();
      _vaultKey = created.vaultKey;
      _envelope = created.envelope;
      await ref.read(qrPairingServiceProvider).saveOwnLinkedDeviceId(null);
      await ref.read(qrPairingServiceProvider).saveSyncRoomId(null);
      await ref.read(localVaultStorageProvider).clearSealedPendingLogins();
      _revocationTimer?.cancel();
      await _persistSealPublicKey(created.vaultKey);

      await ref.read(settingsProvider.notifier).completeOnboarding();
      await ref.read(biometricKeyServiceProvider).recordMasterPasswordUnlock(
            vaultKey: created.vaultKey,
            biometricEnabled: false,
          );

      state = state.copyWith(
        phase: VaultSessionPhase.awaitingRecoveryConfirmation,
        items: const [],
        pendingRecoveryKey: created.formattedRecoveryKey,
        isBusy: false,
        failedAttempts: 0,
        lockoutUntil: null,
      );
      _resetIdleTimer();
    } catch (_) {
      state = state.copyWith(isBusy: false);
      rethrow;
    }
  }

  /// Clears the one-time Recovery Key from memory and enters the unlocked vault.
  void confirmRecoveryKeySaved() {
    state = state.copyWith(
      phase: VaultSessionPhase.unlocked,
      pendingRecoveryKey: null,
    );
    _resetIdleTimer();
    if (ref.read(syncStatusProvider).isSignedIn) {
      unawaited(
        ref.read(syncStatusProvider.notifier).syncNow(preferLocalHeader: true),
      );
    }
  }

  /// Unlocks with Master Password. Applies exponential delay after 5 consecutive failures.
  Future<bool> unlockWithPassword(String masterPassword) async {
    if (state.remainingLockoutSeconds > 0) return false;
    state = state.copyWith(isBusy: true);

    final repo = ref.read(vaultRepositoryProvider);
    final bio = ref.read(biometricKeyServiceProvider);

    try {
      if (await checkRemoteRevocationNow()) return false;
      final unlocked = await repo.unlockWithPassword(
        masterPassword: masterPassword,
      );
      _sessionEpoch++;
      _disposeKeyMaterial();
      _vaultKey = unlocked.vaultKey;
      _envelope = unlocked.envelope;
      _lastAuthenticatedAt = DateTime.now();
      await _persistSealPublicKey(unlocked.vaultKey);

      final bioEnabled = ref.read(settingsProvider).biometricEnabled;
      await bio.recordMasterPasswordUnlock(
        vaultKey: unlocked.vaultKey,
        biometricEnabled: bioEnabled,
      );

      state = state.copyWith(
        phase: VaultSessionPhase.unlocked,
        items: unlocked.items,
        isBusy: false,
        failedAttempts: 0,
        lockoutUntil: null,
        justLinkedViaQr: false,
      );
      _resetIdleTimer();
      _startRevocationWatchIfLinked();
      await _flushSealedPendingLogins();
      unawaited(ref.read(syncStatusProvider.notifier).syncNow());
      unawaited(syncLinkedVaultNow());
      return true;
    } on AuthenticationFailedException {
      final attempts = await bio.recordFailedAttempt();
      final delaySec = BiometricKeyService.backoffDelaySeconds(attempts);
      state = state.copyWith(
        isBusy: false,
        failedAttempts: attempts,
        lockoutUntil: delaySec > 0
            ? DateTime.now().add(Duration(seconds: delaySec))
            : null,
        biometricReady: attempts < BiometricKeyService.maxFailedAttemptsBeforeMasterPassword &&
            state.biometricReady,
      );
      return false;
    } catch (_) {
      state = state.copyWith(isBusy: false);
      rethrow;
    }
  }

  /// Unlocks using the user's 52-character Base32 Recovery Key.
  Future<bool> unlockWithRecoveryKey(String formattedRecoveryKey) async {
    if (state.remainingLockoutSeconds > 0) return false;
    state = state.copyWith(isBusy: true);

    final repo = ref.read(vaultRepositoryProvider);
    try {
      if (await checkRemoteRevocationNow()) return false;
      final unlocked = await repo.unlockWithRecoveryKey(
        formattedRecoveryKey: formattedRecoveryKey,
      );
      _sessionEpoch++;
      _disposeKeyMaterial();
      _vaultKey = unlocked.vaultKey;
      _envelope = unlocked.envelope;
      _lastAuthenticatedAt = DateTime.now();
      await _persistSealPublicKey(unlocked.vaultKey);
      await ref.read(biometricKeyServiceProvider).resetFailedAttempts();

      state = state.copyWith(
        phase: VaultSessionPhase.unlocked,
        items: unlocked.items,
        isBusy: false,
        failedAttempts: 0,
        lockoutUntil: null,
        unlockedViaRecoveryKey: true,
        justLinkedViaQr: false,
      );
      _resetIdleTimer();
      _startRevocationWatchIfLinked();
      await _flushSealedPendingLogins();
      unawaited(ref.read(syncStatusProvider.notifier).syncNow());
      unawaited(syncLinkedVaultNow());
      return true;
    } on CryptoException {
      final attempts =
          await ref.read(biometricKeyServiceProvider).recordFailedAttempt();
      final delaySec = BiometricKeyService.backoffDelaySeconds(attempts);
      state = state.copyWith(
        isBusy: false,
        failedAttempts: attempts,
        lockoutUntil: delaySec > 0
            ? DateTime.now().add(Duration(seconds: delaySec))
            : null,
      );
      return false;
    } catch (_) {
      state = state.copyWith(isBusy: false);
      rethrow;
    }
  }

  /// Unlocks with native OS biometrics if policy allows (not rebooted, <=7d, <5 failures).
  Future<bool> unlockWithBiometrics(String localizedReason) async {
    if (!state.biometricReady) return false;
    state = state.copyWith(isBusy: true);

    final bio = ref.read(biometricKeyServiceProvider);
    final repo = ref.read(vaultRepositoryProvider);

    try {
      if (await checkRemoteRevocationNow()) return false;
      final vk = await bio.authenticateAndRetrieveVaultKey(
        localizedReason: localizedReason,
      );
      if (vk == null) {
        final stillReady = await bio.canUseBiometricUnlockNow();
        state = state.copyWith(isBusy: false, biometricReady: stillReady);
        return false;
      }

      final unlocked = await repo.unlockWithVaultKey(vaultKey: vk);
      _sessionEpoch++;
      _disposeKeyMaterial();
      _vaultKey = unlocked.vaultKey;
      _envelope = unlocked.envelope;
      _lastAuthenticatedAt = DateTime.now();
      await _persistSealPublicKey(unlocked.vaultKey);

      state = state.copyWith(
        phase: VaultSessionPhase.unlocked,
        items: unlocked.items,
        isBusy: false,
        justLinkedViaQr: false,
      );
      _resetIdleTimer();
      _startRevocationWatchIfLinked();
      await _flushSealedPendingLogins();
      unawaited(ref.read(syncStatusProvider.notifier).syncNow());
      unawaited(syncLinkedVaultNow());
      return true;
    } catch (_) {
      await bio.clearBiometricKey();
      state = state.copyWith(isBusy: false, biometricReady: false);
      return false;
    }
  }

  /// Immediately zeroes the Vault Key and wipes decrypted items from RAM.
  void lock() {
    _idleTimer?.cancel();
    _revocationTimer?.cancel();
    _linkedSyncDebounceTimer?.cancel();
    _lastActivityResetAt = null;
    _lastAuthenticatedAt = null;
    _sessionEpoch++;
    PasswordStrengthEvaluator.clearCache();
    _disposeKeyMaterial();

    if (state.phase == VaultSessionPhase.unlocked ||
        state.phase == VaultSessionPhase.awaitingRecoveryConfirmation) {
      state = state.copyWith(
        phase: VaultSessionPhase.locked,
        items: const [],
        pendingRecoveryKey: null,
        isBusy: false,
        unlockedViaRecoveryKey: false,
      );
      _refreshBiometricReadiness();
    }
  }

  Future<void> _refreshBiometricReadiness() async {
    try {
      final enabled = ref.read(settingsProvider).biometricEnabled;
      if (!enabled) {
        if (_disposed) return;
        state = state.copyWith(biometricReady: false);
        return;
      }
      final ready = await ref
          .read(biometricKeyServiceProvider)
          .canUseBiometricUnlockNow();
      if (_disposed) return;
      state = state.copyWith(biometricReady: ready);
    } catch (_) {
      // Never crash on background biometric state refresh.
    }
  }

  /// Called by `AppLifecycleListener` when the app leaves foreground / screen turns off.
  void onAppBackgrounded() {
    if (state.phase != VaultSessionPhase.unlocked) return;
    if (_autoLockSuspendCount > 0) return;
    final timeout = ref.read(settingsProvider).autoLock;
    if (timeout.isNever && ref.read(isDesktopPlatformProvider)) {
      return;
    }
    if (timeout == AutoLockDuration.immediate) {
      lock();
    } else {
      _backgroundedAt = DateTime.now();
    }
  }

  /// Called when the app returns to foreground. Locks if elapsed >= configured timeout,
  /// and enforces remote revocation even when currently on UnlockScreen (locked).
  void onAppResumed() {
    if (state.phase == VaultSessionPhase.locked) {
      unawaited(checkRemoteRevocationNow());
      return;
    }
    if (state.phase != VaultSessionPhase.unlocked) return;
    final bg = _backgroundedAt;
    _backgroundedAt = null;
    final timeout = ref.read(settingsProvider).autoLock;
    if (bg != null && !(timeout.isNever && ref.read(isDesktopPlatformProvider))) {
      if (DateTime.now().difference(bg) >= timeout.duration) {
        lock();
        return;
      }
    }
    _resetIdleTimer();
    unawaited(checkRemoteRevocationNow());
    unawaited(syncLinkedVaultNow());
  }

  /// Resets the in-app idle timer on user pointer/keyboard activity (throttled to
  /// avoid reallocating a Timer on every single touch/scroll event).
  void registerUserActivity() {
    if (state.phase != VaultSessionPhase.unlocked) return;
    final now = DateTime.now();
    if (_lastActivityResetAt != null &&
        now.difference(_lastActivityResetAt!) < const Duration(seconds: 3)) {
      return;
    }
    _lastActivityResetAt = now;
    _resetIdleTimer();
  }

  void _resetIdleTimer() {
    _idleTimer?.cancel();
    final timeout = ref.read(settingsProvider).autoLock;
    if (timeout.isNever && ref.read(isDesktopPlatformProvider)) {
      return;
    }
    // For "immediate on background" (0s), still enforce a 5-minute active idle floor
    // so an unlocked phone left unattended locks automatically.
    final idleDuration = timeout == AutoLockDuration.immediate
        ? const Duration(minutes: 5)
        : timeout.duration;
    _idleTimer = Timer(idleDuration, lock);
  }

  /// Adds or updates a vault item (encrypts with VK + atomic write).
  Future<VaultItem> saveItem(VaultItem item) async {
    final vk = _vaultKey;
    final env = _envelope;
    if (vk == null || env == null) {
      throw StateError('Vault is locked.');
    }

    final result = await ref.read(vaultRepositoryProvider).saveItem(
          currentEnvelope: env,
          item: item,
          vaultKey: vk,
        );
    _envelope = result.envelope;

    final updatedList = List<VaultItem>.from(state.items);
    final idx = updatedList.indexWhere((e) => e.id == result.savedItem.id);
    if (idx >= 0) {
      updatedList[idx] = result.savedItem;
    } else {
      updatedList.add(result.savedItem);
    }
    updatedList.sort(
      (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
    );

    state = state.copyWith(items: updatedList);
    _resetIdleTimer();
    ref.read(syncStatusProvider.notifier).scheduleDebouncedSync();
    _scheduleLinkedSyncDebounced();
    return result.savedItem;
  }

  /// Creates an encrypted folder item (max depth 1).
  Future<VaultItem> createFolder(String name) async {
    final nowSec = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
    final folder = VaultItem(
      id: VaultItem.generateId(),
      type: VaultItemType.folder,
      title: name.trim(),
      createdAt: nowSec,
      updatedAt: nowSec,
    );
    return saveItem(folder);
  }

  Future<void> toggleFavorite(VaultItem item) async {
    await saveItem(item.copyWith(favorite: !item.favorite));
  }

  Future<void> deleteItem(String id) async {
    final vk = _vaultKey;
    final env = _envelope;
    if (vk == null || env == null) {
      throw StateError('Vault is locked.');
    }

    _envelope = await ref.read(vaultRepositoryProvider).deleteItem(
          currentEnvelope: env,
          itemId: id,
          vaultKey: vk,
        );

    final nextList = state.items.where((e) => e.id != id).toList(growable: false);
    state = state.copyWith(items: nextList);
    _resetIdleTimer();
    ref.read(syncStatusProvider.notifier).scheduleDebouncedSync();
    _scheduleLinkedSyncDebounced();
  }

  /// Imports a batch of parsed [VaultItem]s (Bitwarden/Chrome/LastPass/1Password)
  /// and encrypts all items in a single atomic disk write + single debounced sync.
  Future<int> importItems(List<VaultItem> imported) async {
    if (imported.isEmpty) return 0;
    final vk = _vaultKey;
    final env = _envelope;
    if (vk == null || env == null) {
      throw StateError('Vault is locked.');
    }

    final result = await ref.read(vaultRepositoryProvider).saveItemsBatch(
          currentEnvelope: env,
          items: imported,
          vaultKey: vk,
        );
    _envelope = result.envelope;

    final updatedById = <String, VaultItem>{
      for (final existing in state.items) existing.id: existing,
    };
    for (final saved in result.savedItems) {
      updatedById[saved.id] = saved;
    }
    final updatedList = updatedById.values.toList()
      ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));

    state = state.copyWith(items: updatedList);
    _resetIdleTimer();
    ref.read(syncStatusProvider.notifier).scheduleDebouncedSync();
    _scheduleLinkedSyncDebounced();
    return result.savedItems.length;
  }

  /// Exports the encrypted `talachabi-vault.json` string (zero-knowledge safe).
  String? exportEncryptedVaultJson() => _envelope?.toJsonString();

  /// Exports decrypted vault items as RFC 4180 plain CSV (call ONLY after loud warning!).
  String exportPlainCsv() => VaultImportExport.exportPlainCsv(state.items);

  /// Re-wraps VK with a new master password without touching encrypted items.
  Future<void> changeMasterPassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    final vk = _vaultKey;
    final env = _envelope;
    if (vk == null || env == null) {
      throw StateError('Vault is locked.');
    }

    _envelope = await ref.read(vaultRepositoryProvider).changeMasterPassword(
          currentEnvelope: env,
          currentPassword: currentPassword,
          newPassword: newPassword,
          activeVaultKey: vk,
          skipCurrentVerification: state.unlockedViaRecoveryKey,
        );
    if (state.unlockedViaRecoveryKey) {
      state = state.copyWith(unlockedViaRecoveryKey: false);
    }

    await ref.read(biometricKeyServiceProvider).recordMasterPasswordUnlock(
          vaultKey: vk,
          biometricEnabled: ref.read(settingsProvider).biometricEnabled,
        );
    ref
        .read(syncStatusProvider.notifier)
        .scheduleDebouncedSync(preferLocalHeader: true);
    _scheduleLinkedSyncDebounced(preferLocalHeader: true);
  }

  /// Generates and stores a new Recovery Key wrap, returning the formatted key once.
  Future<String> rotateRecoveryKey() async {
    final vk = _vaultKey;
    final env = _envelope;
    if (vk == null || env == null) {
      throw StateError('Vault is locked.');
    }

    final result = await ref.read(vaultRepositoryProvider).rotateRecoveryKey(
          currentEnvelope: env,
          activeVaultKey: vk,
        );
    _envelope = result.envelope;
    ref
        .read(syncStatusProvider.notifier)
        .scheduleDebouncedSync(preferLocalHeader: true);
    _scheduleLinkedSyncDebounced(preferLocalHeader: true);
    return result.formattedRecoveryKey;
  }

  /// Enables or disables biometric unlock while the vault is currently unlocked.
  Future<bool> toggleBiometrics(bool enabled) async {
    final bio = ref.read(biometricKeyServiceProvider);
    if (!enabled) {
      await bio.clearBiometricKey();
      await ref.read(settingsProvider.notifier).setBiometricEnabled(false);
      state = state.copyWith(biometricReady: false);
      return true;
    }

    final vk = _vaultKey;
    if (vk == null || !await bio.isBiometricAvailable()) return false;

    await bio.recordMasterPasswordUnlock(
      vaultKey: vk,
      biometricEnabled: true,
    );
    await ref.read(settingsProvider.notifier).setBiometricEnabled(true);
    state = state.copyWith(biometricReady: true);
    return true;
  }

  /// Persists the public-only X25519 key so Autofill can seal new logins without
  /// requiring the Master Password while the vault is locked.
  Future<void> _persistSealPublicKey(SecureKey vaultKey) async {
    try {
      final kp = ref.read(coreCryptoProvider).derivePendingSaveKeyPair(vaultKey);
      try {
        await ref
            .read(localVaultStorageProvider)
            .writeSealPublicKey(base64Encode(kp.publicKey));
      } finally {
        kp.secretKey.dispose();
      }
    } catch (_) {
      // Non-fatal: sealed quick-save simply stays unavailable until next unlock.
    }
  }

  /// Seals a captured Android Autofill login using the stored X25519 public key
  /// without asking for the Master Password. Automatically unseals & syncs on next unlock.
  Future<bool> sealPendingAutofillSave(AutofillSaveRequest req) async {
    final pubB64 = await ref.read(localVaultStorageProvider).readSealPublicKey();
    if (pubB64 == null || pubB64.isEmpty) return false;
    final canonical = req.target.canonicalUrl;
    final payload = jsonEncode(<String, dynamic>{
      'title': req.target.displayTarget,
      'username': req.username,
      'password': req.password,
      'urls': <String>[
        if (canonical.isNotEmpty) canonical,
      ],
      'capturedAt': DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000,
    });
    final sealed = ref.read(coreCryptoProvider).sealPendingJson(
          publicKey: base64Decode(pubB64),
          jsonPayload: payload,
        );
      await ref.read(localVaultStorageProvider).appendSealedPendingLogin(sealed);
    return true;
  }

  /// Target Device: Persists the QR-transferred encrypted vault locally, records
  /// this device's linked ID for remote logout, and transitions cleanly to the
  /// Master Password Unlock screen so the user unwraps the Vault Key locally.
  Future<void> completeQrLogin(PairedVaultTransfer transfer) async {
    final storage = ref.read(localVaultStorageProvider);
    final qrService = ref.read(qrPairingServiceProvider);

    transfer.vaultKey?.dispose();
    _idleTimer?.cancel();
    _revocationTimer?.cancel();
    _sessionEpoch++;
    _disposeKeyMaterial();
    _envelope = transfer.envelope;

    await storage.writeEnvelope(transfer.envelope);
    await storage.clearSealedPendingLogins();
    await storage.deleteSealPublicKey();
    await ref.read(biometricKeyServiceProvider).clearBiometricKey();
    await qrService.saveOwnLinkedDeviceId(transfer.deviceId);
    await qrService.saveSyncRoomId(transfer.syncRoomId);
    await ref.read(settingsProvider.notifier).completeOnboarding();

    state = state.copyWith(
      phase: VaultSessionPhase.locked,
      items: const [],
      pendingRecoveryKey: null,
      isBusy: false,
      failedAttempts: 0,
      lockoutUntil: null,
      biometricReady: false,
      justLinkedViaQr: true,
    );
  }

  /// Mobile Approver: Enforces max 4 linked devices, seals ONLY the encrypted
  /// vault envelope to the target device's X25519 public key (never transmitting
  /// raw VK), and records the linked device for remote logout management.
  Future<List<LinkedDeviceRecord>> approveQrPairing(
    QrPairingRequest request,
  ) async {
    final env = _envelope;
    if (env == null || state.phase != VaultSessionPhase.unlocked) {
      throw StateError('Vault must be unlocked to link a device.');
    }
    if (_qrApproveInFlight) {
      throw StateError('Pairing approval already in progress.');
    }
    _qrApproveInFlight = true;
    try {
      final qrService = ref.read(qrPairingServiceProvider);
      final existing = await qrService.loadLinkedDevices();
      if (existing.any((d) => d.deviceId == request.sessionId)) {
        return existing;
      }
      if (existing.length >= QrPairingService.maxLinkedDevices) {
        throw StateError('device_limit_reached');
      }
      final email = ref.read(syncStatusProvider).accountEmail;
      final roomId = await qrService.getOrCreateSyncRoomId();
      await qrService.approvePairing(
        request: request,
        envelope: env,
        syncRoomId: roomId,
        accountEmail: email,
      );
      // Seed the shared zero-knowledge sync room so future edits auto-sync immediately.
      unawaited(
        qrService
            .uploadLinkedVault(roomId: roomId, envelope: env)
            .catchError((_) {}),
      );
      _startRevocationWatchIfLinked();
      return qrService.recordLinkedDevice(
        LinkedDeviceRecord(
          deviceId: request.sessionId,
          deviceLabel: request.deviceLabel,
          linkedAtEpochSec:
              DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000,
        ),
      );
    } finally {
      _qrApproveInFlight = false;
    }
  }

  static bool _envelopeHeadersMatch(VaultEnvelope a, VaultEnvelope b) {
    return a.v == b.v &&
        a.kdf.alg == b.kdf.alg &&
        a.kdf.saltB64 == b.kdf.saltB64 &&
        a.kdf.mem == b.kdf.mem &&
        a.kdf.iter == b.kdf.iter &&
        a.kdf.par == b.kdf.par &&
        a.wrappedByPassword.nonceB64 == b.wrappedByPassword.nonceB64 &&
        a.wrappedByPassword.ctB64 == b.wrappedByPassword.ctB64 &&
        a.wrappedByRecovery.nonceB64 == b.wrappedByRecovery.nonceB64 &&
        a.wrappedByRecovery.ctB64 == b.wrappedByRecovery.ctB64;
  }

  void _scheduleLinkedSyncDebounced({bool preferLocalHeader = false}) {
    if (preferLocalHeader) _linkedSyncPreferLocalHeader = true;
    _linkedSyncDebounceTimer?.cancel();
    _linkedSyncDebounceTimer = Timer(const Duration(seconds: 3), () {
      unawaited(syncLinkedVaultNow(preferLocalHeader: _linkedSyncPreferLocalHeader));
    });
  }

  /// Zero-knowledge 2-way WhatsApp-style auto-sync between the primary phone and
  /// all QR-linked devices via `vault_sync/{syncRoomId}` (no Gmail needed!).
  Future<void> syncLinkedVaultNow({bool preferLocalHeader = false}) async {
    if (_disposed || state.phase != VaultSessionPhase.unlocked) return;
    final roomId = await ref.read(localVaultStorageProvider).readSyncRoomId();
    if (roomId == null || roomId.isEmpty) return;

    if (_linkedSyncInFlight) {
      _linkedSyncPendingAfter = true;
      if (preferLocalHeader) _linkedSyncPreferLocalHeader = true;
      return;
    }

    final startEpoch = _sessionEpoch;
    final localEnv = _envelope;
    final vkCopy = cloneActiveVaultKey();
    if (localEnv == null || vkCopy == null) {
      vkCopy?.dispose();
      return;
    }

    _linkedSyncInFlight = true;
    final useLocalHeader = preferLocalHeader || _linkedSyncPreferLocalHeader;
    _linkedSyncPreferLocalHeader = false;

    try {
      final qrService = ref.read(qrPairingServiceProvider);
      final repo = ref.read(vaultRepositoryProvider);
      final remote = await qrService.downloadLinkedVault(roomId);

      if (remote == null) {
        await qrService.uploadLinkedVault(roomId: roomId, envelope: localEnv);
        return;
      }

      await repo.verifyRemoteEnvelope(
        remoteEnvelope: remote,
        activeVaultKey: vkCopy,
      );

      final latestLocal = _envelope ?? localEnv;
      final headersDiffer = !_envelopeHeadersMatch(latestLocal, remote);
      final remoteActiveCount = remote.items.where((i) => !i.deleted).length;
      final localActiveCount = latestLocal.items.where((i) => !i.deleted).length;

      // Guard against accepting an unrelated empty remote header with a different VK.
      if (headersDiffer &&
          remoteActiveCount == 0 &&
          localActiveCount == 0 &&
          !useLocalHeader) {
        return;
      }

      final mergeResult = VaultMergeEngine.merge(
        localItems: latestLocal.items,
        remoteItems: remote.items,
      );
      final adoptLocalHeader =
          !headersDiffer ||
          useLocalHeader ||
          (remoteActiveCount == 0 && localActiveCount > 0);
      final headerSrc = adoptLocalHeader ? latestLocal : remote;
      final mergedEnvelope = VaultEnvelope(
        v: headerSrc.v,
        kdf: headerSrc.kdf,
        wrappedByPassword: headerSrc.wrappedByPassword,
        wrappedByRecovery: headerSrc.wrappedByRecovery,
        items: mergeResult.mergedItems,
      );

      final localChanged =
          mergeResult.localChanged || (headersDiffer && !adoptLocalHeader);
      final remoteChanged =
          mergeResult.remoteChanged || (headersDiffer && adoptLocalHeader);

      if (localChanged) {
        await applySyncedEnvelope(
          mergedEnvelope,
          expectedEpoch: startEpoch,
        );
      }
      if (remoteChanged) {
        await qrService.uploadLinkedVault(
          roomId: roomId,
          envelope: mergedEnvelope,
        );
      }
    } catch (_) {
      // Offline or transient network error — keep local vault untouched.
    } finally {
      vkCopy.dispose();
      _linkedSyncInFlight = false;
      if (_linkedSyncPendingAfter && !_disposed) {
        _linkedSyncPendingAfter = false;
        unawaited(
          syncLinkedVaultNow(preferLocalHeader: _linkedSyncPreferLocalHeader),
        );
      }
    }
  }

  void _startRevocationWatchIfLinked() {
    _revocationTimer?.cancel();
    _revocationTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) {
        unawaited(checkRemoteRevocationNow());
        unawaited(syncLinkedVaultNow());
      },
    );
  }

  /// Checks whether this QR-linked device was remotely revoked by the primary phone.
  /// Returns `true` and immediately wipes the local vault if revoked.
  Future<bool> checkRemoteRevocationNow() async {
    if (_disposed) return false;
    final storage = ref.read(localVaultStorageProvider);
    final ownId = await storage.readOwnLinkedDeviceId();
    final roomId = await storage.readSyncRoomId();
    if ((ownId == null || ownId.isEmpty) && (roomId == null || roomId.isEmpty)) {
      _revocationTimer?.cancel();
      return false;
    }
    if (ownId == null || ownId.isEmpty) return false;
    final qrService = ref.read(qrPairingServiceProvider);
    final revoked = await qrService.checkOwnDeviceRevoked(ownId);
    if (!revoked || _disposed) return false;
    await _wipeLocalForRemoteLogout();
    state = state.copyWith(
      phase: VaultSessionPhase.noVault,
      items: const [],
      pendingRecoveryKey: null,
      isBusy: false,
      biometricReady: false,
      unlockedViaRecoveryKey: false,
      justLinkedViaQr: false,
    );
    return true;
  }

  Future<void> _wipeLocalForRemoteLogout() async {
    _idleTimer?.cancel();
    _revocationTimer?.cancel();
    _linkedSyncDebounceTimer?.cancel();
    _sessionEpoch++;
    PasswordStrengthEvaluator.clearCache();
    _disposeKeyMaterial();
    _envelope = null;
    final storage = ref.read(localVaultStorageProvider);
    await storage.deleteVault();
    await storage.clearSealedPendingLogins();
    await storage.deleteSealPublicKey();
    await ref.read(biometricKeyServiceProvider).clearBiometricKey();
    await ref.read(qrPairingServiceProvider).saveOwnLinkedDeviceId(null);
    await ref.read(qrPairingServiceProvider).saveSyncRoomId(null);
  }

  /// Unseals any logins saved without password while locked, saves them into the
  /// encrypted vault, and schedules Drive sync.
  Future<void> _flushSealedPendingLogins() async {
    final vk = _vaultKey;
    if (vk == null) return;
    final storage = ref.read(localVaultStorageProvider);
    final sealedList = await storage.readSealedPendingLogins();
    if (sealedList.isEmpty) return;

    final crypto = ref.read(coreCryptoProvider);
    final toImport = <VaultItem>[];
    for (final b64 in sealedList) {
      try {
        final raw = crypto.unsealPendingJson(
          vaultKey: vk,
          base64Ciphertext: b64,
        );
        final map = jsonDecode(raw) as Map<String, dynamic>;
        final nowSec = (map['capturedAt'] as int?) ??
            (DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000);
        final title = (map['title'] as String?)?.trim();
        final username = (map['username'] as String?) ?? '';
        final password = (map['password'] as String?) ?? '';
        final urls = (map['urls'] is List)
            ? (map['urls'] as List).whereType<String>().toList()
            : const <String>[];
        if (password.isEmpty) continue;
        toImport.add(
          VaultItem(
            id: VaultItem.generateId(),
            type: VaultItemType.login,
            title: (title == null || title.isEmpty) ? 'Saved login' : title,
            createdAt: nowSec,
            updatedAt: nowSec,
            login: LoginData(
              username: username,
              password: password,
              urls: urls,
            ),
          ),
        );
      } catch (_) {
        // Skip unreadable entries (e.g. if vault was recreated with a new VK).
      }
    }
    await storage.clearSealedPendingLogins();
    if (toImport.isNotEmpty) {
      await importItems(toImport);
    }
  }

  void _disposeKeyMaterial() {
    _vaultKey?.dispose();
    _vaultKey = null;
  }
}

final vaultSessionProvider =
    NotifierProvider<VaultSessionNotifier, VaultSessionState>(
  VaultSessionNotifier.new,
);
