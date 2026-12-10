import 'package:meta/meta.dart';
import 'package:vault_model/vault_model.dart';

import 'sync_exceptions.dart';
import 'sync_status.dart';

/// Optional cryptographic verification hook run on downloaded remote envelopes
/// before merging (verifies AEAD tags of remote items with the active Vault Key).
typedef RemoteEnvelopeVerifier = Future<void> Function(
  VaultEnvelope remoteEnvelope,
);

/// Outcome of a completed zero-knowledge sync cycle.
@immutable
class VaultSyncOutcome {
  const VaultSyncOutcome({
    required this.mergedEnvelope,
    required this.localChanged,
    required this.remoteChanged,
    required this.etag,
    required this.syncedAt,
  });

  final VaultEnvelope mergedEnvelope;
  final bool localChanged;
  final bool remoteChanged;
  final String etag;
  final DateTime syncedAt;
}

/// Zero-knowledge sync coordinator implementing Spec Section 3.4:
/// 1. Download remote encrypted vault + etag.
/// 2. Verify/decrypt remote items via [remoteVerifier] (if provided).
/// 3. Merge per item (higher `rev`, tie broken by `updatedAt`; tombstones win).
/// 4. Upload merged envelope with Drive `If-Match` etag check.
/// 5. Retry automatically on HTTP 412 concurrent conflict.
class VaultSyncEngine {
  VaultSyncEngine({
    required DriveVaultSyncClient client,
    this.maxConflictRetries = 3,
  }) : _client = client;

  final DriveVaultSyncClient _client;
  final int maxConflictRetries;

  /// Downloads the remote vault for new-device restore (Device B flow).
  /// Returns `null` if the user has not synced any vault to Google Drive yet.
  Future<RemoteVaultSnapshot?> fetchRemoteForRestore() {
    return _client.downloadVault();
  }

  /// Synchronizes [localEnvelope] with Google Drive `appDataFolder`.
  ///
  /// Set [preferLocalHeader] to `true` immediately after changing the master
  /// password or rotating the Recovery Key so the updated key wraps propagate
  /// to the cloud and other devices.
  Future<VaultSyncOutcome> sync({
    required VaultEnvelope localEnvelope,
    RemoteEnvelopeVerifier? remoteVerifier,
    bool preferLocalHeader = false,
  }) async {
    var currentLocal = localEnvelope;
    var anyLocalChanged = false;

    for (var attempt = 0; attempt <= maxConflictRetries; attempt++) {
      final remote = await _client.downloadVault();

      // Case 1: No remote vault yet -> upload local vault directly.
      if (remote == null) {
        try {
          final uploaded = await _client.uploadVault(envelope: currentLocal);
          return VaultSyncOutcome(
            mergedEnvelope: currentLocal,
            localChanged: anyLocalChanged,
            remoteChanged: true,
            etag: uploaded.etag,
            syncedAt: DateTime.now().toUtc(),
          );
        } on SyncConflictException {
          if (attempt == maxConflictRetries) rethrow;
          continue;
        }
      }

      // Case 2: Remote vault exists -> verify AEAD integrity before merging.
      if (remoteVerifier != null) {
        await remoteVerifier(remote.envelope);
      }

      final headersDiffer = !_headersMatch(currentLocal, remote.envelope);
      final remoteActiveCount =
          remote.envelope.items.where((i) => !i.deleted).length;
      final localActiveCount =
          currentLocal.items.where((i) => !i.deleted).length;

      // DECISION (Zero-Knowledge Key Consistency): When headers differ and the
      // remote vault has 0 active items, `remoteVerifier` could not cryptographically
      // prove that remote and local share the same Vault Key (VK).
      // - If local has items and remote is empty, keep local's header & VK.
      // - If both are empty and `!preferLocalHeader`, signal key mismatch so the
      //   caller adopts the remote envelope cleanly and re-unlocks with its VK
      //   instead of pairing local RAM VK with remote disk header.
      if (headersDiffer && remoteActiveCount == 0 && localActiveCount == 0 && !preferLocalHeader) {
        throw const SyncRemoteCorruptedException(
          'Remote empty vault uses a different Vault Key header.',
        );
      }

      final mergeResult = VaultMergeEngine.merge(
        localItems: currentLocal.items,
        remoteItems: remote.envelope.items,
      );

      // DECISION: When local and remote vault headers differ (e.g., after a master
      // password change or recovery key rotation on one device), preserve the local
      // header when [preferLocalHeader] is true or when local has items while remote
      // is empty; otherwise adopt the remote header so the secondary device seamlessly
      // picks up the rotated KEK/recovery wrap.
      final useLocalHeader = !headersDiffer ||
          preferLocalHeader ||
          (remoteActiveCount == 0 && localActiveCount > 0);
      final headerSource = useLocalHeader ? currentLocal : remote.envelope;

      final mergedEnvelope = VaultEnvelope(
        v: headerSource.v,
        kdf: headerSource.kdf,
        wrappedByPassword: headerSource.wrappedByPassword,
        wrappedByRecovery: headerSource.wrappedByRecovery,
        items: mergeResult.mergedItems,
      );

      final localChangedNow =
          mergeResult.localChanged || (headersDiffer && !useLocalHeader);
      final remoteChangedNow =
          mergeResult.remoteChanged || (headersDiffer && useLocalHeader);

      if (localChangedNow) {
        anyLocalChanged = true;
      }

      if (!remoteChangedNow) {
        return VaultSyncOutcome(
          mergedEnvelope: mergedEnvelope,
          localChanged: anyLocalChanged,
          remoteChanged: false,
          etag: remote.etag,
          syncedAt: DateTime.now().toUtc(),
        );
      }

      try {
        final uploaded = await _client.uploadVault(
          envelope: mergedEnvelope,
          knownFileId: remote.fileId,
          expectedEtag: remote.etag,
        );
        return VaultSyncOutcome(
          mergedEnvelope: mergedEnvelope,
          localChanged: anyLocalChanged,
          remoteChanged: true,
          etag: uploaded.etag,
          syncedAt: DateTime.now().toUtc(),
        );
      } on SyncConflictException {
        if (attempt == maxConflictRetries) rethrow;
        // Preserve already-merged local state and re-run against the newer remote.
        currentLocal = mergedEnvelope;
      }
    }

    throw const SyncConflictException(
      'Exceeded maximum sync retries after concurrent remote edits.',
    );
  }

  static bool _headersMatch(VaultEnvelope a, VaultEnvelope b) {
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
}
