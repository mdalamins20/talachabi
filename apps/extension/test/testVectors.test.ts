import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';
import {
  decodeRecoveryKey,
  decryptItemJson,
  deriveKek,
  encodeRecoveryKey,
  encryptAeadWithNonce,
  fromBase64,
  getSodium,
  itemAad,
  toBase64,
  unwrapVaultKeyWithPassword,
  unwrapVaultKeyWithRecoveryKey,
  type CipherBlob,
  type KdfParams,
} from '../src/crypto/coreCrypto';

interface TestVectorsDoc {
  schemaVersion: number;
  kdfCases: Array<{
    name: string;
    password: string;
    kdf: KdfParams;
    expectedKekB64: string;
  }>;
  recoveryKeyCase: {
    rawBytesB64: string;
    encodedBase32: string;
  };
  wrapVaultKeyCase: {
    version: number;
    vaultKeyB64: string;
    kekB64: string;
    recoveryKeyB64: string;
    wrappedByPassword: CipherBlob;
    wrappedByRecovery: CipherBlob;
  };
  itemAeadCase: {
    version: number;
    itemId: string;
    rev: number;
    vaultKeyB64: string;
    plaintextUtf8: string;
    encrypted: CipherBlob;
  };
}

describe('Shared cross-platform docs/TEST_VECTORS.json (Dart <-> TypeScript byte-identical parity)', () => {
  it('matches every KDF, Recovery Key, VK Wrap, and Item AEAD vector byte-for-byte', async () => {
    const sodium = await getSodium();
    const vectorsPath = resolve(__dirname, '../../../docs/TEST_VECTORS.json');
    const vectors = JSON.parse(
      readFileSync(vectorsPath, 'utf-8'),
    ) as TestVectorsDoc;

    expect(vectors.schemaVersion).toBe(1);

    // 1. Argon2id KDF vectors (including UTF-8 Bengali password & 64 MiB mobile defaults)
    for (const c of vectors.kdfCases) {
      const kek = deriveKek(sodium, c.password, c.kdf);
      expect(toBase64(sodium, kek)).toBe(c.expectedKekB64);
    }

    // 2. Recovery Key RFC 4648 Base32 vector
    const recRaw = fromBase64(sodium, vectors.recoveryKeyCase.rawBytesB64);
    expect(encodeRecoveryKey(recRaw)).toBe(
      vectors.recoveryKeyCase.encodedBase32,
    );
    expect(decodeRecoveryKey(vectors.recoveryKeyCase.encodedBase32)).toEqual(
      recRaw,
    );

    // 3. Vault Key wrapping vectors (password KEK + recovery key)
    const wrap = vectors.wrapVaultKeyCase;
    const expectedVk = fromBase64(sodium, wrap.vaultKeyB64);
    const kek = fromBase64(sodium, wrap.kekB64);
    const recKey = fromBase64(sodium, wrap.recoveryKeyB64);

    const unwrappedPw = unwrapVaultKeyWithPassword(
      sodium,
      wrap.wrappedByPassword,
      kek,
      wrap.version,
    );
    const unwrappedRec = unwrapVaultKeyWithRecoveryKey(
      sodium,
      wrap.wrappedByRecovery,
      recKey,
      wrap.version,
    );
    expect(unwrappedPw).toEqual(expectedVk);
    expect(unwrappedRec).toEqual(expectedVk);

    // 4. Item XChaCha20-Poly1305 AEAD + AAD binding vector
    const itemCase = vectors.itemAeadCase;
    const vk = fromBase64(sodium, itemCase.vaultKeyB64);
    const decrypted = decryptItemJson(
      sodium,
      itemCase.encrypted,
      vk,
      itemCase.itemId,
      itemCase.rev,
      itemCase.version,
    );
    expect(decrypted).toBe(itemCase.plaintextUtf8);

    // Deterministic re-encryption with the same nonce produces byte-identical ciphertext!
    const reEnc = encryptAeadWithNonce(
      sodium,
      new TextEncoder().encode(itemCase.plaintextUtf8),
      vk,
      fromBase64(sodium, itemCase.encrypted.nonce),
      itemAad(itemCase.itemId, itemCase.rev, itemCase.version),
    );
    expect(reEnc.ct).toBe(itemCase.encrypted.ct);
  });
});
