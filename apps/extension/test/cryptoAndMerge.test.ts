import { describe, expect, it } from 'vitest';
import {
  CryptoError,
  KEY_BYTES,
  SALT_BYTES,
  decryptItemJson,
  deriveKek,
  derivePendingSaveKeypair,
  encryptItemJson,
  generateEphemeralBoxKeypair,
  generatePassphrase,
  generatePassword,
  getSodium,
  sealPendingLoginJson,
  toBase64,
  unsealPendingLoginJson,
  unsealWithKeypair,
  unwrapVaultKeyWithPassword,
  wrapVaultKeyWithPassword,
  zeroBytes,
} from '../src/crypto/coreCrypto';
import { mergeVaultItems } from '../src/vault/merge';
import type { EncryptedVaultItem } from '../src/vault/types';

describe('Extension libsodium crypto guarantees', () => {
  it('rejects wrong password and tampered AAD cleanly', async () => {
    const sodium = await getSodium();
    const kdf = {
      alg: 'argon2id' as const,
      salt: toBase64(sodium, sodium.randombytes_buf(SALT_BYTES)),
      mem: 8192,
      iter: 2,
      par: 1,
    };
    const vk = sodium.randombytes_buf(KEY_BYTES);
    const rightKek = deriveKek(sodium, 'right-master-pw', kdf);
    const wrongKek = deriveKek(sodium, 'wrong-master-pw', kdf);
    const wrapped = wrapVaultKeyWithPassword(sodium, vk, rightKek);

    expect(() => unwrapVaultKeyWithPassword(sodium, wrapped, wrongKek)).toThrow(
      CryptoError,
    );

    const blob = encryptItemJson(sodium, '{"title":"Bank"}', vk, 'id-1', 2);
    expect(() => decryptItemJson(sodium, blob, vk, 'id-2', 2)).toThrow(
      CryptoError,
    );
    expect(() => decryptItemJson(sodium, blob, vk, 'id-1', 1)).toThrow(
      CryptoError,
    );

    zeroBytes(vk);
    expect(Array.from(vk).every((b) => b === 0)).toBe(true);
  });

  it('generates CSPRNG passwords & passphrases within bounds', async () => {
    const sodium = await getSodium();
    const pw = generatePassword(sodium, {
      length: 28,
      uppercase: true,
      lowercase: true,
      digits: true,
      symbols: true,
      avoidAmbiguous: true,
    });
    expect(pw.length).toBe(28);
    expect(/[0OIl1]/.test(pw)).toBe(false);

    const phrase = generatePassphrase(sodium, {
      wordCount: 6,
      separator: '-',
      capitalize: true,
      includeNumber: true,
    });
    expect(phrase.split('-').length).toBe(6);
    expect(/[0-9]/.test(phrase)).toBe(true);
  });

  it('seals pending logins with X25519 public key while locked and unseals only with matching VK', async () => {
    const sodium = await getSodium();
    const vk = sodium.randombytes_buf(KEY_BYTES);
    const wrongVk = sodium.randombytes_buf(KEY_BYTES);
    const kp = derivePendingSaveKeypair(sodium, vk);
    const payload = JSON.stringify({
      title: 'example.com',
      username: 'user@example.com',
      password: 'S3cure!LoginPass',
      urls: ['https://example.com'],
    });

    const sealedB64 = sealPendingLoginJson(
      sodium,
      payload,
      toBase64(sodium, kp.publicKey),
    );
    expect(sealedB64).not.toContain('S3cure!LoginPass');
    expect(unsealPendingLoginJson(sodium, sealedB64, vk)).toBe(payload);
    expect(() => unsealPendingLoginJson(sodium, sealedB64, wrongVk)).toThrow(
      CryptoError,
    );

    zeroBytes(vk);
    zeroBytes(wrongVk);
    zeroBytes(kp.privateKey);
  });

  it('seals and unseals ephemeral X25519 QR device pairing payloads', async () => {
    const sodium = await getSodium();
    const targetKp = generateEphemeralBoxKeypair(sodium);
    const wrongKp = generateEphemeralBoxKeypair(sodium);
    const payload = JSON.stringify({ v: 1, vkB64: 'test-vk-b64' });

    const sealed = sealPendingLoginJson(
      sodium,
      payload,
      toBase64(sodium, targetKp.publicKey),
    );
    expect(sealed).not.toContain('test-vk-b64');
    expect(
      unsealWithKeypair(sodium, sealed, targetKp.publicKey, targetKp.privateKey),
    ).toBe(payload);
    expect(() =>
      unsealWithKeypair(sodium, sealed, wrongKp.publicKey, wrongKp.privateKey),
    ).toThrow(CryptoError);

    zeroBytes(targetKp.privateKey);
    zeroBytes(wrongKp.privateKey);
  });
});

describe('Deterministic VaultMerge parity', () => {
  const item = (
    id: string,
    rev: number,
    updatedAt: number,
    deleted = false,
    ct = 'ct',
  ): EncryptedVaultItem => ({
    id,
    rev,
    updatedAt,
    deleted,
    nonce: 'nonce',
    ct,
  });

  it('resolves rev, updatedAt tie-break, and tombstones identically to Dart', () => {
    const local = [
      item('a', 2, 1000, false, 'local-old'),
      item('b', 3, 2000, false, 'local-live'),
      item('c', 1, 1500, false, 'local-only'),
    ];
    const remote = [
      item('a', 2, 1500, false, 'remote-newer'),
      item('b', 3, 2000, true, 'remote-tombstone'),
      item('d', 1, 1600, false, 'remote-only'),
    ];

    const res = mergeVaultItems(local, remote);
    const byId = new Map(res.mergedItems.map((i) => [i.id, i]));
    expect(byId.get('a')?.ct).toBe('remote-newer');
    expect(byId.get('b')?.deleted).toBe(true);
    expect(byId.get('c')?.ct).toBe('local-only');
    expect(byId.get('d')?.ct).toBe('remote-only');
    expect(res.localChanged).toBe(true);
    expect(res.remoteChanged).toBe(true);
  });
});
