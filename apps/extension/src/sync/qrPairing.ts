import {
  fromBase64,
  generateEphemeralBoxKeypair,
  generatePairingSessionId,
  toBase64UrlNoPad,
  unsealWithKeypair,
  zeroBytes,
  type SodiumSumoInstance,
} from '../crypto/coreCrypto';
import type { VaultEnvelope } from '../vault/types';

const FIRESTORE_PAIRING_BASE =
  'https://firestore.googleapis.com/v1/projects/talachabi-vault-2026/databases/(default)/documents/qr_pairing';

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
  envelope: VaultEnvelope;
  vaultKey: Uint8Array;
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
  if (res.status === 404) return null;
  if (!res.ok) {
    throw new Error(`pairing_poll_http_${res.status}`);
  }

  // Burn-after-reading immediately.
  void fetch(url, { method: 'DELETE' }).catch(() => {});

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
    vkB64?: string;
    accountEmail?: string;
  };
  if (!parsed.envelope || !parsed.vkB64) {
    throw new Error('invalid_paired_payload');
  }
  const vaultKey = fromBase64(sodium, parsed.vkB64);
  return {
    envelope: parsed.envelope,
    vaultKey,
    accountEmail: parsed.accountEmail ?? null,
  };
}
