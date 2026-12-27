import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sync_drive/sync_drive.dart';

import '../data/services/cloud_auth_service.dart';
import 'app_providers.dart';

/// Result returned when attempting to sign in and check Google Drive on a new device.
enum CloudRestoreOutcome {
  cancelled,
  restoredRemoteVault,
  noRemoteVaultFound,
  offline,
  error,
}

/// Manages Google Sign-In / Firebase Auth cloud identity, Google Drive `appDataFolder`
/// synchronization, 3-second debounced auto-sync on edits, and new-device restore.
/// Zero-cost policy: NEVER runs wasteful background polling timers — syncs strictly
/// on vault unlock, local edits, manual tap, or resume after a 10-minute cooldown.
class SyncController extends Notifier<SyncStatus> {
  Timer? _debounceTimer;
  DateTime? _lastSyncCompletedAt;
  bool _syncInFlight = false;
  bool _pendingAfterCurrent = false;
  bool _pendingPreferLocalHeader = false;

  /// Spec Section 3.4: Debounce automatic sync by 3 seconds after vault edits.
  static const Duration defaultDebounce = Duration(seconds: 3);

  /// Minimum cooldown before an automatic app-resume sync runs (preserves Drive API quota).
  static const Duration resumeSyncCooldown = Duration(minutes: 10);

  @override
  SyncStatus build() {
    ref.onDispose(() {
      _debounceTimer?.cancel();
    });
    return const SyncStatus(state: SyncState.localOnly);
  }

  /// Called when the app returns to foreground. Syncs ONLY if unlocked, signed in,
  /// and at least [resumeSyncCooldown] has passed since the last successful sync.
  Future<void> onAppResumed() async {
    if (!state.hasDriveSync) return;
    final last = _lastSyncCompletedAt;
    if (last != null && DateTime.now().difference(last) < resumeSyncCooldown) {
      return;
    }
    await syncNow();
  }

  /// Attempts silent Google session restore at startup without triggering UI prompts.
  Future<void> restoreSessionSilently() async {
    final account =
        await ref.read(cloudAuthGatewayProvider).restoreSessionSilently();
    if (account == null) {
      state = const SyncStatus(state: SyncState.localOnly);
      return;
    }
    state = SyncStatus(
      state: account.hasDriveAccess ? SyncState.synced : SyncState.localOnly,
      accountEmail: account.email,
      identityProvider: account.provider.name,
      driveAccountEmail: account.driveEmail,
      lastSyncedAt: state.lastSyncedAt,
    );
  }

  /// Signs in with Google (`drive.appdata` scope) from Settings to enable cloud sync
  /// on an already-created local vault, then immediately runs a sync cycle.
  Future<bool> signInForSync() async {
    state = state.copyWith(state: SyncState.syncing, errorCode: null);
    final sessionNotifier = ref.read(vaultSessionProvider.notifier);
    sessionNotifier.suspendAutoLock();
    try {
      final account =
          await ref.read(cloudAuthGatewayProvider).signInWithGoogle();
      if (account == null) {
        state = state.copyWith(state: SyncState.localOnly, errorCode: null);
        return false;
      }

      state = SyncStatus(
        state: SyncState.syncing,
        accountEmail: account.email,
        identityProvider: CloudAuthProvider.google.name,
        driveAccountEmail: account.driveEmail ?? account.email,
      );
      await syncNow();
      return true;
    } on SyncOfflineException {
      state = state.copyWith(
        state: SyncState.offline,
        errorCode: 'offline',
      );
      return false;
    } on SyncException catch (e) {
      state = state.copyWith(
        state: SyncState.error,
        errorCode: e.code,
      );
      return false;
    } catch (_) {
      state = state.copyWith(
        state: SyncState.error,
        errorCode: 'sign_in_failed',
      );
      return false;
    } finally {
      sessionNotifier.resumeAutoLock();
    }
  }

  /// Signs in with Apple (identity only; no Drive access).
  /// Spec Section 3.4: Leaves vault in Local-only mode until the user chooses
  /// to link a Google account strictly for Drive sync storage or export backups.
  Future<bool> signInWithApple() async {
    try {
      final account =
          await ref.read(cloudAuthGatewayProvider).signInWithApple();
      if (account == null) return false;

      state = SyncStatus(
        state: account.hasDriveAccess ? SyncState.synced : SyncState.localOnly,
        accountEmail: account.email,
        identityProvider: CloudAuthProvider.apple.name,
        driveAccountEmail: account.driveEmail,
      );
      return true;
    } catch (_) {
      state = state.copyWith(
        state: SyncState.error,
        errorCode: 'apple_sign_in_failed',
      );
      return false;
    }
  }

  /// Links a Google account strictly for `drive.appdata` storage for an Apple user,
  /// then runs a sync cycle immediately (Spec Section 3.4).
  Future<bool> linkGoogleDriveForStorage() async {
    try {
      final account = await ref
          .read(cloudAuthGatewayProvider)
          .linkGoogleForDriveStorage();
      if (account == null) return false;

      state = SyncStatus(
        state: SyncState.syncing,
        accountEmail: account.email,
        identityProvider: account.provider.name,
        driveAccountEmail: account.driveEmail ?? account.email,
      );
      await syncNow();
      return true;
    } on SyncOfflineException {
      state = state.copyWith(
        state: SyncState.offline,
        errorCode: 'offline',
      );
      return false;
    } catch (_) {
      state = state.copyWith(
        state: SyncState.error,
        errorCode: 'sign_in_failed',
      );
      return false;
    }
  }

  /// New-device restore flow (Device B):
  /// Signs in with Google, checks `appDataFolder` for `talachabi-vault.json`,
  /// and if found downloads it locally and transitions the app to Unlock Screen.
  Future<CloudRestoreOutcome> signInAndRestoreRemoteVault() async {
    try {
      final account =
          await ref.read(cloudAuthGatewayProvider).signInWithGoogle();
      if (account == null) return CloudRestoreOutcome.cancelled;

      state = SyncStatus(
        state: SyncState.syncing,
        accountEmail: account.email,
      );

      final engine = ref.read(vaultSyncEngineProvider);
      final remote = await engine.fetchRemoteForRestore();

      if (remote == null) {
        state = SyncStatus(
          state: SyncState.synced,
          accountEmail: account.email,
        );
        return CloudRestoreOutcome.noRemoteVaultFound;
      }

      await ref
          .read(vaultSessionProvider.notifier)
          .adoptRestoredEnvelope(remote.envelope);

      state = SyncStatus(
        state: SyncState.synced,
        accountEmail: account.email,
        lastSyncedAt: DateTime.now().toUtc(),
      );
      return CloudRestoreOutcome.restoredRemoteVault;
    } on SyncOfflineException {
      state = state.copyWith(state: SyncState.offline, errorCode: 'offline');
      return CloudRestoreOutcome.offline;
    } catch (_) {
      state = state.copyWith(state: SyncState.error, errorCode: 'restore_failed');
      return CloudRestoreOutcome.error;
    }
  }

  /// Schedules a debounced cloud sync (default 3s) after local vault modifications.
  void scheduleDebouncedSync({
    bool preferLocalHeader = false,
    Duration? delay,
  }) {
    if (!state.hasDriveSync) return;
    if (preferLocalHeader) {
      _pendingPreferLocalHeader = true;
    }
    _debounceTimer?.cancel();
    _debounceTimer = Timer(delay ?? ref.read(syncDebounceDurationProvider), () {
      syncNow(preferLocalHeader: _pendingPreferLocalHeader);
    });
  }

  /// Runs a full download -> verify -> merge -> upload (with 412 retry) cycle.
  /// Uses an isolated cloned [SecureKey] so auto-lock can never cause a native
  /// Use-After-Free crash while a network call is in flight.
  Future<void> syncNow({bool preferLocalHeader = false}) async {
    if (!state.hasDriveSync) {
      state = state.copyWith(state: SyncState.localOnly);
      return;
    }

    final sessionNotifier = ref.read(vaultSessionProvider.notifier);
    final localEnvelope = sessionNotifier.activeEnvelope;
    final startEpoch = sessionNotifier.sessionEpoch;
    final syncKey = sessionNotifier.cloneActiveVaultKey();

    if (localEnvelope == null || syncKey == null) {
      syncKey?.dispose();
      // Cannot verify/merge while vault is locked; sync will run right after unlock.
      return;
    }

    if (_syncInFlight) {
      syncKey.dispose();
      _pendingAfterCurrent = true;
      if (preferLocalHeader) _pendingPreferLocalHeader = true;
      return;
    }

    _debounceTimer?.cancel();
    _syncInFlight = true;
    final useLocalHeader = preferLocalHeader || _pendingPreferLocalHeader;
    _pendingPreferLocalHeader = false;
    final localActiveCount =
        localEnvelope.items.where((i) => !i.deleted).length;

    state = state.copyWith(
      state: SyncState.syncing,
      errorCode: null,
    );

    try {
      final repo = ref.read(vaultRepositoryProvider);
      final engine = ref.read(vaultSyncEngineProvider);

      final outcome = await engine.sync(
        localEnvelope: localEnvelope,
        preferLocalHeader: useLocalHeader,
        remoteVerifier: (remoteEnv) => repo.verifyRemoteEnvelope(
          remoteEnvelope: remoteEnv,
          activeVaultKey: syncKey,
        ),
      );

      if (outcome.localChanged) {
        await sessionNotifier.applySyncedEnvelope(
          outcome.mergedEnvelope,
          expectedEpoch: startEpoch,
        );
      }

      _lastSyncCompletedAt = DateTime.now();
      state = state.copyWith(
        state: SyncState.synced,
        lastSyncedAt: outcome.syncedAt,
        errorCode: null,
      );
    } on SyncOfflineException {
      state = state.copyWith(
        state: SyncState.offline,
        errorCode: 'offline',
      );
    } on SyncAuthException {
      state = state.copyWith(
        state: SyncState.error,
        errorCode: 'auth_required',
      );
    } on SyncRemoteCorruptedException {
      // DECISION: If this device has an EMPTY local vault (0 active items) and
      // Google Drive already has a cloud vault created on another device (different
      // random Vault Key), automatically adopt the cloud vault and lock cleanly so
      // the user enters their Master Password once to unlock all their synced items.
      if (localActiveCount == 0) {
        final adopted = await _tryAdoptRemoteVault();
        if (adopted) return;
      }
      state = state.copyWith(
        state: SyncState.error,
        errorCode: 'remote_corrupted',
      );
    } on SyncException catch (e) {
      state = state.copyWith(
        state: SyncState.error,
        errorCode: e.code,
      );
    } catch (_) {
      state = state.copyWith(
        state: SyncState.error,
        errorCode: 'sync_failed',
      );
    } finally {
      syncKey.dispose();
      _syncInFlight = false;
      if (_pendingAfterCurrent) {
        _pendingAfterCurrent = false;
        unawaited(syncNow(preferLocalHeader: _pendingPreferLocalHeader));
      }
    }
  }

  Future<bool> _tryAdoptRemoteVault() async {
    try {
      final engine = ref.read(vaultSyncEngineProvider);
      final remote = await engine.fetchRemoteForRestore();
      if (remote == null) return false;
      await ref
          .read(vaultSessionProvider.notifier)
          .adoptRestoredEnvelope(remote.envelope);
      _lastSyncCompletedAt = DateTime.now();
      state = state.copyWith(
        state: SyncState.synced,
        lastSyncedAt: DateTime.now().toUtc(),
        errorCode: null,
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Explicitly replaces the local vault with the encrypted cloud vault on Google Drive
  /// (used when a user has mismatched local vs cloud vaults and chooses cloud restore).
  Future<bool> restoreCloudVaultReplacingLocal() async {
    if (!state.hasDriveSync) return false;
    state = state.copyWith(state: SyncState.syncing, errorCode: null);
    final adopted = await _tryAdoptRemoteVault();
    if (!adopted) {
      state = state.copyWith(
        state: SyncState.error,
        errorCode: 'restore_failed',
      );
    }
    return adopted;
  }

  /// Signs out of Google Drive sync and reverts cleanly to local-only mode.
  Future<void> signOut() async {
    _debounceTimer?.cancel();
    _lastSyncCompletedAt = null;
    _pendingAfterCurrent = false;
    _pendingPreferLocalHeader = false;
    await ref.read(cloudAuthGatewayProvider).signOut();
    state = const SyncStatus(state: SyncState.localOnly);
  }
}

final syncStatusProvider = NotifierProvider<SyncController, SyncStatus>(
  SyncController.new,
);
