import {
  fromBase64,
  generateEphemeralBoxKeypair,
  generatePairingSessionId,
  toBase64UrlNoPad,
  unsealWithKeypair,
  zeroBytes,
  type SodiumSumoInstance,
} from '../crypto/coreCrypto';
import { mergeVaultItems } from '../vault/merge';
import type { VaultEnvelope } from '../vault/types';
import { verifyRemoteEnvelopeItems } from './syncEngine';

const FIRESTORE_PAIRING_BASE =
  'https://firestore.googleapis.com/v1/projects/talachabi-vault-2026/databases/(default)/documents/qr_pairing';
const FIRESTORE_REVOCATION_BASE =
  'https://firestore.googleapis.com/v1/projects/talachabi-vault-2026/databases/(default)/documents/device_revocations';
const FIRESTORE_VAULT_SYNC_BASE =
  'https://firestore.googleapis.com/v1/projects/talachabi-vault-2026/databases/(default)/documents/vault_sync';

export const QR_PAIRING_TTL_MS = 3 * 60 * 1000;

export interface QrPairingSession {
  sessionId: string;
  publicKey: Uint8Array;
  privateKey: Uint8Array;
  deviceLabel: string;
  qrUri: string;
  expiresAtMs: number;
}

export interface PairedVaultResult {
  deviceId: string;
  envelope: VaultEnvelope;
  syncRoomId?: string | null;
  vaultKey?: Uint8Array;
  accountEmail: string | null;
}

export function createQrPairingSession(
  sodium: SodiumSumoInstance,
  deviceLabel: string,
): QrPairingSession {
  const sessionId = generatePairingSessionId(sodium);
  const kp = generateEphemeralBoxKeypair(sodium);
  const pkB64Url = toBase64UrlNoPad(sodium, kp.publicKey);
  const params = new URLSearchParams({
    v: '1',
    s: sessionId,
    pk: pkB64Url,
    d: deviceLabel,
  });
  return {
    sessionId,
    publicKey: kp.publicKey,
    privateKey: kp.privateKey,
    deviceLabel,
    qrUri: `talachabi://pair?${params.toString()}`,
    expiresAtMs: Date.now() + QR_PAIRING_TTL_MS,
  };
}

export function disposeQrPairingSession(session: QrPairingSession | null): void {
  if (!session) return;
  zeroBytes(session.privateKey);
}

/**
 * Polls the ephemeral Firestore relay once. When Mobile approves and uploads
 * the X25519 sealed-box ciphertext, deletes it immediately (burn-after-reading)
 * and unseals `{ envelope, vkB64, accountEmail }` strictly in client RAM.
 */
export async function pollQrPairingOnce(
  sodium: SodiumSumoInstance,
  session: QrPairingSession,
): Promise<PairedVaultResult | null> {
  if (Date.now() >= session.expiresAtMs) return null;

  const url = `${FIRESTORE_PAIRING_BASE}/${encodeURIComponent(session.sessionId)}`;
  const res = await fetch(url, { cache: 'no-store' });
  // Firestore REST returns 403 or 404 before the mobile sender creates the doc.
  if (res.status === 404 || res.status === 403) return null;
  if (!res.ok) {
    throw new Error(`pairing_poll_http_${res.status}`);
  }

  const doc = (await res.json()) as {
    fields?: { ct?: { stringValue?: string } };
  };
  const ct = doc.fields?.ct?.stringValue;
  if (!ct) return null;

  const plainJson = unsealWithKeypair(
    sodium,
    ct,
    session.publicKey,
    session.privateKey,
  );
  const parsed = JSON.parse(plainJson) as {
    v?: number;
    envelope?: VaultEnvelope;
    syncRoomId?: string;
    vkB64?: string;
    accountEmail?: string;
  };
  if (!parsed.envelope) {
    throw new Error('invalid_paired_payload');
  }
  const vaultKey = parsed.vkB64 ? fromBase64(sodium, parsed.vkB64) : undefined;

  // Burn-after-reading strictly AFTER unseal & validation succeed.
  void fetch(url, { method: 'DELETE' }).catch(() => {});

  return {
    deviceId: session.sessionId,
    envelope: parsed.envelope,
    syncRoomId: parsed.syncRoomId ?? null,
    vaultKey,
    accountEmail: parsed.accountEmail ?? null,
  };
}

/**
 * Resolves Google's authoritative UTC clock from HTTP Date header so local
 * client clock skew never triggers Firestore 5-minute timestamp validation errors.
 */
async function resolveFirestoreNowIso(): Promise<string> {
  try {
    const res = await fetch('https://firestore.googleapis.com/', {
      method: 'HEAD',
      cache: 'no-store',
    });
    const dateHdr = res.headers.get('date');
    if (dateHdr) {
      const parsed = new Date(dateHdr);
      if (!Number.isNaN(parsed.getTime())) {
        return parsed.toISOString();
      }
    }
  } catch {
    // Fallback to local UTC clock.
  }
  return new Date().toISOString();
}

export async function downloadLinkedVault(
  roomId: string,
): Promise<VaultEnvelope | null> {
  if (!roomId) return null;
  const url = `${FIRESTORE_VAULT_SYNC_BASE}/${encodeURIComponent(roomId)}`;
  const res = await fetch(url, { cache: 'no-store' });
  if (res.status === 404 || res.status === 403) return null;
  if (!res.ok) throw new Error(`linked_sync_get_${res.status}`);
  const doc = (await res.json()) as {
    fields?: { envJson?: { stringValue?: string } };
  };
  const raw = doc.fields?.envJson?.stringValue;
  if (!raw) return null;
  return JSON.parse(raw) as VaultEnvelope;
}

export async function uploadLinkedVault(
  roomId: string,
  envelope: VaultEnvelope,
): Promise<void> {
  if (!roomId) return;
  const envJson = JSON.stringify(envelope);
  if (envJson.length > 940_000) {
    throw new Error('linked_sync_too_large');
  }
  const updatedAtIso = await resolveFirestoreNowIso();
  const url = `${FIRESTORE_VAULT_SYNC_BASE}/${encodeURIComponent(roomId)}`;
  const res = await fetch(url, {
    method: 'PATCH',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({
      fields: {
        v: { integerValue: '1' },
        envJson: { stringValue: envJson },
        updatedAt: { timestampValue: updatedAtIso },
      },
    }),
  });
  if (!res.ok) throw new Error(`linked_sync_patch_${res.status}`);
}

function linkedHeadersMatch(a: VaultEnvelope, b: VaultEnvelope): boolean {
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
 * Zero-knowledge 2-way WhatsApp-style auto-sync via `vault_sync/{roomId}`:
 * downloads encrypted snapshot, verifies every active item with active Vault Key,
 * checks header rotation (master password / recovery key changes), merges by
 * revision/timestamp, and uploads merged encrypted envelope if changed.
 */
export async function syncLinkedVaultRoom(params: {
  sodium: SodiumSumoInstance;
  roomId: string;
  localEnvelope: VaultEnvelope;
  vaultKey: Uint8Array;
  preferLocalHeader?: boolean;
}): Promise<{
  mergedEnvelope: VaultEnvelope;
  localChanged: boolean;
  remoteChanged: boolean;
}> {
  const remote = await downloadLinkedVault(params.roomId);
  if (!remote) {
    await uploadLinkedVault(params.roomId, params.localEnvelope);
    return {
      mergedEnvelope: params.localEnvelope,
      localChanged: false,
      remoteChanged: true,
    };
  }

  verifyRemoteEnvelopeItems(params.sodium, remote, params.vaultKey);

  const headersDiffer = !linkedHeadersMatch(params.localEnvelope, remote);
  const remoteActiveCount = remote.items.filter((i) => !i.deleted).length;
  const localActiveCount = params.localEnvelope.items.filter(
    (i) => !i.deleted,
  ).length;

  // Reject unrelated empty remote header with a different Vault Key.
  if (
    headersDiffer &&
    remoteActiveCount === 0 &&
    localActiveCount === 0 &&
    !params.preferLocalHeader
  ) {
    return {
      mergedEnvelope: params.localEnvelope,
      localChanged: false,
      remoteChanged: false,
    };
  }

  const merge = mergeVaultItems(params.localEnvelope.items, remote.items);
  const useLocalHeader =
    !headersDiffer ||
    Boolean(params.preferLocalHeader) ||
    (remoteActiveCount === 0 && localActiveCount > 0);
  const headerSrc = useLocalHeader ? params.localEnvelope : remote;

  const mergedEnvelope: VaultEnvelope = {
    v: headerSrc.v,
    kdf: headerSrc.kdf,
    wrappedByPassword: headerSrc.wrappedByPassword,
    wrappedByRecovery: headerSrc.wrappedByRecovery,
    items: merge.mergedItems,
  };

  const localChanged = merge.localChanged || (headersDiffer && !useLocalHeader);
  const remoteChanged = merge.remoteChanged || (headersDiffer && useLocalHeader);

  if (remoteChanged) {
    await uploadLinkedVault(params.roomId, mergedEnvelope);
  }
  return {
    mergedEnvelope,
    localChanged,
    remoteChanged,
  };
}

/**
 * Checks whether the primary mobile phone has remotely logged out this linked device.
 * If revoked, deletes the Firestore revocation marker immediately and returns `true`.
 */
export async function checkDeviceRevoked(deviceId: string): Promise<boolean> {
  if (!deviceId) return false;
  const url = `${FIRESTORE_REVOCATION_BASE}/${encodeURIComponent(deviceId)}`;
  try {
    const res = await fetch(url, { cache: 'no-store' });
    if (res.status === 404 || res.status === 403 || !res.ok) return false;
    const doc = (await res.json()) as {
      fields?: { revoked?: { booleanValue?: boolean } };
    };
    if (doc.fields?.revoked?.booleanValue === true) {
      void fetch(url, { method: 'DELETE' }).catch(() => {});
      return true;
    }
  } catch {
    // Offline or transient error: keep local session intact.
  }
  return false;
}
