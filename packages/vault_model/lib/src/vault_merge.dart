import 'vault_envelope.dart';

/// Result of a deterministic per-item merge between local and remote vaults.
class VaultMergeResult {
  const VaultMergeResult({
    required this.mergedItems,
    required this.localChanged,
    required this.remoteChanged,
  });

  final List<EncryptedVaultItem> mergedItems;
  final bool localChanged;
  final bool remoteChanged;
}

/// Deterministic, zero-knowledge conflict resolver for encrypted vault items.
///
/// Rules (Spec Section 3.4):
/// 1. Higher `rev` wins.
/// 2. If `rev` is equal, higher `updatedAt` wins.
/// 3. If both `rev` and `updatedAt` are equal, tombstones (`deleted: true`) win
///    to prevent deleted secrets from resurrecting; otherwise lexicographically
///    greater `ct` guarantees identical convergence on all devices.
class VaultMergeEngine {
  const VaultMergeEngine._();

  static VaultMergeResult merge({
    required List<EncryptedVaultItem> localItems,
    required List<EncryptedVaultItem> remoteItems,
  }) {
    final localMap = {for (final item in localItems) item.id: item};
    final remoteMap = {for (final item in remoteItems) item.id: item};
    final allIds = <String>{...localMap.keys, ...remoteMap.keys}.toList()
      ..sort();

    final merged = <EncryptedVaultItem>[];
    var localChanged = false;
    var remoteChanged = false;

    for (final id in allIds) {
      final local = localMap[id];
      final remote = remoteMap[id];

      if (local != null && remote == null) {
        merged.add(local);
        remoteChanged = true;
      } else if (remote != null && local == null) {
        merged.add(remote);
        localChanged = true;
      } else if (local != null && remote != null) {
        final winner = _pickWinner(local, remote);
        merged.add(winner);
        if (winner != local) localChanged = true;
        if (winner != remote) remoteChanged = true;
      }
    }

    return VaultMergeResult(
      mergedItems: merged,
      localChanged: localChanged,
      remoteChanged: remoteChanged,
    );
  }

  static EncryptedVaultItem _pickWinner(
    EncryptedVaultItem a,
    EncryptedVaultItem b,
  ) {
    if (a == b) return a;
    if (a.rev != b.rev) {
      return a.rev > b.rev ? a : b;
    }
    if (a.updatedAt != b.updatedAt) {
      return a.updatedAt > b.updatedAt ? a : b;
    }
    if (a.deleted != b.deleted) {
      return a.deleted ? a : b;
    }
    return a.ctB64.compareTo(b.ctB64) >= 0 ? a : b;
  }
}
