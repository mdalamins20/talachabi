import {
  decryptItemJson,
  type SodiumSumoInstance,
} from '../crypto/coreCrypto';
import { mergeVaultItems } from '../vault/merge';
import type { VaultEnvelope } from '../vault/types';
import { DriveSyncError, type DriveVaultClient } from './driveClient';

export interface SyncOutcome {
  mergedEnvelope: VaultEnvelope;
  localChanged: boolean;
  remoteChanged: boolean;
  etag: string;
  syncedAt: number;
}

function headersMatch(a: VaultEnvelope, b: VaultEnvelope): boolean {
  return (
    a.v === b.v &&
    a.kdf.alg === b.kdf.alg &&
    a.kdf.salt === b.kdf.salt &&
    a.kdf.mem === b.kdf.mem &&
    a.kdf.iter === b.kdf.iter &&
    a.kdf.par === b.kdf.par &&
    a.wrappedByPassword.nonce === b.wrappedByPassword.nonce &&
    a.wrappedByPassword.ct === b.wrappedByPassword.ct &&
    a.wrappedByRecovery.nonce === b.wrappedByRecovery.nonce &&
    a.wrappedByRecovery.ct === b.wrappedByRecovery.ct
  );
}

/**
 * Verifies every active item in a downloaded remote envelope decrypts cleanly
 * with the user's active Vault Key (XChaCha20-Poly1305 AEAD + AAD check).
 */
export function verifyRemoteEnvelopeItems(
  sodium: SodiumSumoInstance,
  remoteEnvelope: VaultEnvelope,
  vaultKey: Uint8Array,
): void {
  for (const enc of remoteEnvelope.items) {
    if (enc.deleted) continue;
    try {
      decryptItemJson(
        sodium,
        { nonce: enc.nonce, ct: enc.ct },
        vaultKey,
        enc.id,
        enc.rev,
        remoteEnvelope.v,
      );
    } catch {
      throw new DriveSyncError(
        'remote_corrupted',
        'Remote vault item failed AEAD verification.',
      );
    }
  }
}

export async function syncVaultWithDrive(params: {
  client: DriveVaultClient;
  localEnvelope: VaultEnvelope;
  sodium: SodiumSumoInstance;
  vaultKey: Uint8Array;
  preferLocalHeader?: boolean;
  maxRetries?: number;
}): Promise<SyncOutcome> {
  const maxRetries = params.maxRetries ?? 3;
  let currentLocal = params.localEnvelope;
  let anyLocalChanged = false;

  for (let attempt = 0; attempt <= maxRetries; attempt++) {
    const remote = await params.client.downloadVault();

    if (!remote) {
      try {
        const up = await params.client.uploadVault({ envelope: currentLocal });
        return {
          mergedEnvelope: currentLocal,
          localChanged: anyLocalChanged,
          remoteChanged: true,
          etag: up.etag,
          syncedAt: Date.now(),
        };
      } catch (err) {
        if (err instanceof DriveSyncError && err.code === 'conflict' && attempt < maxRetries) {
          continue;
        }
        throw err;
      }
    }

    verifyRemoteEnvelopeItems(params.sodium, remote.envelope, params.vaultKey);

    const diffHeader = !headersMatch(currentLocal, remote.envelope);
    const remoteActiveCount = remote.envelope.items.filter((i) => !i.deleted).length;
    const localActiveCount = currentLocal.items.filter((i) => !i.deleted).length;

    if (
      diffHeader &&
      remoteActiveCount === 0 &&
      localActiveCount === 0 &&
      !params.preferLocalHeader
    ) {
      throw new DriveSyncError(
        'remote_corrupted',
        'Remote empty vault uses a different Vault Key header.',
      );
    }

    const mergeResult = mergeVaultItems(
      currentLocal.items,
      remote.envelope.items,
    );
    const useLocalHeader =
      !diffHeader ||
      Boolean(params.preferLocalHeader) ||
      (remoteActiveCount === 0 && localActiveCount > 0);
    const headerSrc = useLocalHeader ? currentLocal : remote.envelope;

    const mergedEnvelope: VaultEnvelope = {
      v: headerSrc.v,
      kdf: headerSrc.kdf,
      wrappedByPassword: headerSrc.wrappedByPassword,
      wrappedByRecovery: headerSrc.wrappedByRecovery,
      items: mergeResult.mergedItems,
    };

    const localChangedNow =
      mergeResult.localChanged || (diffHeader && !useLocalHeader);
    const remoteChangedNow =
      mergeResult.remoteChanged || (diffHeader && useLocalHeader);

    if (localChangedNow) anyLocalChanged = true;

    if (!remoteChangedNow) {
      return {
        mergedEnvelope,
        localChanged: anyLocalChanged,
        remoteChanged: false,
        etag: remote.etag,
        syncedAt: Date.now(),
      };
    }

    try {
      const up = await params.client.uploadVault({
        envelope: mergedEnvelope,
        knownFileId: remote.fileId,
        expectedEtag: remote.etag,
      });
      return {
        mergedEnvelope,
        localChanged: anyLocalChanged,
        remoteChanged: true,
        etag: up.etag,
        syncedAt: Date.now(),
      };
    } catch (err) {
      if (err instanceof DriveSyncError && err.code === 'conflict' && attempt < maxRetries) {
        currentLocal = mergedEnvelope;
        continue;
      }
      throw err;
    }
  }

  throw new DriveSyncError('conflict', 'Exceeded maximum conflict retries.');
}
