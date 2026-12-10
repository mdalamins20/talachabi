import type { EncryptedVaultItem } from './types';

export interface VaultMergeResult {
  mergedItems: EncryptedVaultItem[];
  localChanged: boolean;
  remoteChanged: boolean;
}

function itemsEqual(a: EncryptedVaultItem, b: EncryptedVaultItem): boolean {
  return (
    a.id === b.id &&
    a.rev === b.rev &&
    a.updatedAt === b.updatedAt &&
    a.deleted === b.deleted &&
    a.nonce === b.nonce &&
    a.ct === b.ct
  );
}

function pickWinner(
  a: EncryptedVaultItem,
  b: EncryptedVaultItem,
): EncryptedVaultItem {
  if (itemsEqual(a, b)) return a;
  if (a.rev !== b.rev) return a.rev > b.rev ? a : b;
  if (a.updatedAt !== b.updatedAt) return a.updatedAt > b.updatedAt ? a : b;
  if (a.deleted !== b.deleted) return a.deleted ? a : b;
  return a.ct >= b.ct ? a : b;
}

/**
 * Deterministic per-item merge identical to Dart `VaultMergeEngine`:
 * 1. Higher `rev` wins.
 * 2. Tie broken by higher `updatedAt`.
 * 3. Tombstones (`deleted: true`) win over live records on equal rev+timestamp.
 * 4. Lexicographic `ct` guarantees identical convergence across mobile & Chrome.
 */
export function mergeVaultItems(
  localItems: readonly EncryptedVaultItem[],
  remoteItems: readonly EncryptedVaultItem[],
): VaultMergeResult {
  const localMap = new Map(localItems.map((i) => [i.id, i]));
  const remoteMap = new Map(remoteItems.map((i) => [i.id, i]));
  const allIds = Array.from(new Set([...localMap.keys(), ...remoteMap.keys()])).sort();

  const mergedItems: EncryptedVaultItem[] = [];
  let localChanged = false;
  let remoteChanged = false;

  for (const id of allIds) {
    const local = localMap.get(id);
    const remote = remoteMap.get(id);

    if (local && !remote) {
      mergedItems.push(local);
      remoteChanged = true;
    } else if (remote && !local) {
      mergedItems.push(remote);
      localChanged = true;
    } else if (local && remote) {
      const winner = pickWinner(local, remote);
      mergedItems.push(winner);
      if (!itemsEqual(winner, local)) localChanged = true;
      if (!itemsEqual(winner, remote)) remoteChanged = true;
    }
  }

  return { mergedItems, localChanged, remoteChanged };
}
