import _sodium from 'libsodium-wrappers-sumo';
import { TALACHABI_WORDLIST } from './wordlist';

export type SodiumSumoInstance = typeof _sodium;

let sodiumReadyPromise: Promise<SodiumSumoInstance> | null = null;

export function getSodium(): Promise<SodiumSumoInstance> {
  if (!sodiumReadyPromise) {
    sodiumReadyPromise = _sodium.ready.then(() => _sodium);
  }
  return sodiumReadyPromise;
}

export class CryptoError extends Error {
  constructor(
    public readonly code:
      | 'auth_failed'
      | 'invalid_format'
      | 'unsupported_kdf',
    message: string,
  ) {
    super(message);
    this.name = 'CryptoError';
  }
}

export interface KdfParams {
  alg: 'argon2id';
  salt: string; // Standard base64 (16 bytes)
  mem: number; // KiB (default 65536 = 64 MiB)
  iter: number; // default 3
  par: number; // libsodium fixed lanes = 1
}

export interface CipherBlob {
  nonce: string; // Standard base64 (24 bytes)
  ct: string; // Standard base64
}

export const VAULT_VERSION = 1;
export const KEY_BYTES = 32;
export const SALT_BYTES = 16;
export const NONCE_BYTES = 24;
export const DEFAULT_KDF_MEM_KIB = 65536;
export const DEFAULT_KDF_ITER = 3;
// DECISION: libsodium crypto_pwhash Argon2id fixes parallelism to 1 across both
// Dart sodium_libs and JS libsodium-wrappers-sumo for byte-identical key derivation.
export const DEFAULT_KDF_PAR = 1;
export const MIN_SAFE_MEM_KIB = 8192;
export const MIN_SAFE_ITER = 2;

const textEncoder = new TextEncoder();
const textDecoder = new TextDecoder();

export function zeroBytes(buf: Uint8Array | null | undefined): void {
  if (!buf) return;
  buf.fill(0);
}

export function toBase64(sodium: SodiumSumoInstance, bytes: Uint8Array): string {
  return sodium.to_base64(bytes, sodium.base64_variants.ORIGINAL);
}

export function fromBase64(sodium: SodiumSumoInstance, b64: string): Uint8Array {
  try {
    return sodium.from_base64(b64, sodium.base64_variants.ORIGINAL);
  } catch {
    throw new CryptoError('invalid_format', 'Invalid base64 payload.');
  }
}

export function validateKdfParams(
  sodium: SodiumSumoInstance,
  params: KdfParams,
): Uint8Array {
  if (params.alg !== 'argon2id') {
    throw new CryptoError('unsupported_kdf', `Unsupported KDF: ${params.alg}`);
  }
  const salt = fromBase64(sodium, params.salt);
  if (salt.length !== SALT_BYTES) {
    throw new CryptoError(
      'invalid_format',
      `KDF salt must be ${SALT_BYTES} bytes.`,
    );
  }
  if (params.par !== 1) {
    throw new CryptoError('unsupported_kdf', `libsodium Argon2id requires par=1.`);
  }
  if (params.mem < MIN_SAFE_MEM_KIB || params.iter < MIN_SAFE_ITER) {
    throw new CryptoError('unsupported_kdf', 'Unsafe KDF parameters rejected.');
  }
  return salt;
}

export function wrapPasswordAad(version = VAULT_VERSION): Uint8Array {
  return textEncoder.encode(`talachabi:v${version}:wrap:password`);
}

export function wrapRecoveryAad(version = VAULT_VERSION): Uint8Array {
  return textEncoder.encode(`talachabi:v${version}:wrap:recovery`);
}

export function itemAad(
  itemId: string,
  rev: number,
  version = VAULT_VERSION,
): Uint8Array {
  return textEncoder.encode(`talachabi:v${version}:item:${itemId}:${rev}`);
}

export function deriveKek(
  sodium: SodiumSumoInstance,
  masterPassword: string,
  params: KdfParams,
): Uint8Array {
  const salt = validateKdfParams(sodium, params);
  const pwBytes = textEncoder.encode(masterPassword);
  try {
    return sodium.crypto_pwhash(
      KEY_BYTES,
      pwBytes,
      salt,
      params.iter,
      params.mem * 1024,
      sodium.crypto_pwhash_ALG_ARGON2ID13,
    );
  } finally {
    zeroBytes(pwBytes);
  }
}

export function encryptAeadWithNonce(
  sodium: SodiumSumoInstance,
  plaintext: Uint8Array,
  key: Uint8Array,
  nonce: Uint8Array,
  aad?: Uint8Array,
): CipherBlob {
  if (key.length !== KEY_BYTES) {
    throw new CryptoError('invalid_format', 'AEAD key must be 32 bytes.');
  }
  if (nonce.length !== NONCE_BYTES) {
    throw new CryptoError('invalid_format', 'AEAD nonce must be 24 bytes.');
  }
  const ct = sodium.crypto_aead_xchacha20poly1305_ietf_encrypt(
    plaintext,
    aad ?? null,
    null,
    nonce,
    key,
  );
  return {
    nonce: toBase64(sodium, nonce),
    ct: toBase64(sodium, ct),
  };
}

export function decryptAead(
  sodium: SodiumSumoInstance,
  blob: CipherBlob,
  key: Uint8Array,
  aad?: Uint8Array,
): Uint8Array {
  const nonce = fromBase64(sodium, blob.nonce);
  const ct = fromBase64(sodium, blob.ct);
  if (nonce.length !== NONCE_BYTES) {
    throw new CryptoError('invalid_format', 'AEAD nonce must be 24 bytes.');
  }
  try {
    return sodium.crypto_aead_xchacha20poly1305_ietf_decrypt(
      null,
      ct,
      aad ?? null,
      nonce,
      key,
    );
  } catch {
    throw new CryptoError('auth_failed', 'Authentication failed.');
  }
}

export function wrapVaultKeyWithPassword(
  sodium: SodiumSumoInstance,
  vaultKey: Uint8Array,
  kek: Uint8Array,
  version = VAULT_VERSION,
): CipherBlob {
  const nonce = sodium.randombytes_buf(NONCE_BYTES);
  return encryptAeadWithNonce(
    sodium,
    vaultKey,
    kek,
    nonce,
    wrapPasswordAad(version),
  );
}

export function unwrapVaultKeyWithPassword(
  sodium: SodiumSumoInstance,
  wrapped: CipherBlob,
  kek: Uint8Array,
  version = VAULT_VERSION,
): Uint8Array {
  const vk = decryptAead(sodium, wrapped, kek, wrapPasswordAad(version));
  if (vk.length !== KEY_BYTES) {
    zeroBytes(vk);
    throw new CryptoError('auth_failed', 'Unwrapped key length invalid.');
  }
  return vk;
}

export function wrapVaultKeyWithRecoveryKey(
  sodium: SodiumSumoInstance,
  vaultKey: Uint8Array,
  recoveryKeyBytes: Uint8Array,
  version = VAULT_VERSION,
): CipherBlob {
  const nonce = sodium.randombytes_buf(NONCE_BYTES);
  return encryptAeadWithNonce(
    sodium,
    vaultKey,
    recoveryKeyBytes,
    nonce,
    wrapRecoveryAad(version),
  );
}

export function unwrapVaultKeyWithRecoveryKey(
  sodium: SodiumSumoInstance,
  wrapped: CipherBlob,
  recoveryKeyBytes: Uint8Array,
  version = VAULT_VERSION,
): Uint8Array {
  const vk = decryptAead(
    sodium,
    wrapped,
    recoveryKeyBytes,
    wrapRecoveryAad(version),
  );
  if (vk.length !== KEY_BYTES) {
    zeroBytes(vk);
    throw new CryptoError('auth_failed', 'Unwrapped key length invalid.');
  }
  return vk;
}

export function encryptItemJson(
  sodium: SodiumSumoInstance,
  payloadJson: string,
  vaultKey: Uint8Array,
  itemId: string,
  rev: number,
  version = VAULT_VERSION,
): CipherBlob {
  const plain = textEncoder.encode(payloadJson);
  try {
    const nonce = sodium.randombytes_buf(NONCE_BYTES);
    return encryptAeadWithNonce(
      sodium,
      plain,
      vaultKey,
      nonce,
      itemAad(itemId, rev, version),
    );
  } finally {
    zeroBytes(plain);
  }
}

export function decryptItemJson(
  sodium: SodiumSumoInstance,
  blob: CipherBlob,
  vaultKey: Uint8Array,
  itemId: string,
  rev: number,
  version = VAULT_VERSION,
): string {
  const plain = decryptAead(
    sodium,
    blob,
    vaultKey,
    itemAad(itemId, rev, version),
  );
  try {
    return textDecoder.decode(plain);
  } finally {
    zeroBytes(plain);
  }
}

// RFC 4648 Base32 (no padding) matching Dart RecoveryKeyCodec byte-for-byte.
const BASE32_ALPHABET = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';

export function encodeRecoveryKey(bytes: Uint8Array): string {
  if (bytes.length !== KEY_BYTES) {
    throw new CryptoError('invalid_format', 'Recovery key must be 32 bytes.');
  }
  let raw = '';
  let buffer = 0;
  let bitsLeft = 0;

  for (const byte of bytes) {
    buffer = (buffer << 8) | (byte & 0xff);
    bitsLeft += 8;
    while (bitsLeft >= 5) {
      bitsLeft -= 5;
      raw += BASE32_ALPHABET[(buffer >> bitsLeft) & 0x1f];
    }
  }
  if (bitsLeft > 0) {
    raw += BASE32_ALPHABET[(buffer << (5 - bitsLeft)) & 0x1f];
  }

  const groups: string[] = [];
  for (let i = 0; i < raw.length; i += 4) {
    groups.push(raw.slice(i, i + 4));
  }
  return groups.join('-');
}

export function decodeRecoveryKey(formatted: string): Uint8Array {
  const withoutIndices = formatted.replace(
    /(?:^|[\s,;]+)(?:0?[1-9]|1[0-3])\s*[.):]\s*/g,
    ' ',
  );
  const cleaned = withoutIndices.toUpperCase().replace(/[\s\-–—_]+/g, '');
  if (cleaned.length !== 52) {
    throw new CryptoError(
      'invalid_format',
      `Recovery key must have 52 Base32 chars, got ${cleaned.length}.`,
    );
  }
  const out = new Uint8Array(KEY_BYTES);
  let buffer = 0;
  let bitsLeft = 0;
  let outIdx = 0;

  for (let i = 0; i < cleaned.length; i++) {
    const val = BASE32_ALPHABET.indexOf(cleaned[i]);
    if (val < 0) {
      throw new CryptoError('invalid_format', 'Invalid Base32 character.');
    }
    buffer = (buffer << 5) | val;
    bitsLeft += 5;
    if (bitsLeft >= 8) {
      bitsLeft -= 8;
      if (outIdx < KEY_BYTES) {
        out[outIdx++] = (buffer >> bitsLeft) & 0xff;
      }
    }
  }
  if (bitsLeft > 0 && (buffer & ((1 << bitsLeft) - 1)) !== 0) {
    throw new CryptoError('invalid_format', 'Non-canonical trailing bits.');
  }
  if (outIdx !== KEY_BYTES) {
    throw new CryptoError('invalid_format', 'Incomplete recovery key.');
  }
  return out;
}

export interface PasswordGenOptions {
  length: number;
  uppercase: boolean;
  lowercase: boolean;
  digits: boolean;
  symbols: boolean;
  avoidAmbiguous: boolean;
}

export interface PassphraseGenOptions {
  wordCount: number;
  separator: string;
  capitalize: boolean;
  includeNumber: boolean;
}

const UPPER_ALL = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ';
const UPPER_CLEAR = 'ABCDEFGHJKLMNPQRSTUVWXYZ';
const LOWER_ALL = 'abcdefghijklmnopqrstuvwxyz';
const LOWER_CLEAR = 'abcdefghijkmnopqrstuvwxyz';
const DIGITS_ALL = '0123456789';
const DIGITS_CLEAR = '23456789';
const SYMBOLS_ALL = '!@#$%^&*()-_=+[]{}|;:,.<>?';
const SYMBOLS_CLEAR = '!@#$%^&*-_=+?';

/**
 * CSPRNG password generator using libsodium randombytes_uniform ONLY.
 */
export function generatePassword(
  sodium: SodiumSumoInstance,
  options: PasswordGenOptions,
): string {
  const length = Math.max(8, Math.min(128, Math.round(options.length)));
  const pools: string[] = [];
  if (options.uppercase) {
    pools.push(options.avoidAmbiguous ? UPPER_CLEAR : UPPER_ALL);
  }
  if (options.lowercase) {
    pools.push(options.avoidAmbiguous ? LOWER_CLEAR : LOWER_ALL);
  }
  if (options.digits) {
    pools.push(options.avoidAmbiguous ? DIGITS_CLEAR : DIGITS_ALL);
  }
  if (options.symbols) {
    pools.push(options.avoidAmbiguous ? SYMBOLS_CLEAR : SYMBOLS_ALL);
  }
  if (pools.length === 0) {
    pools.push(options.avoidAmbiguous ? LOWER_CLEAR : LOWER_ALL);
  }

  const combined = pools.join('');
  const chars: string[] = [];

  for (const pool of pools) {
    if (chars.length < length) {
      chars.push(pool[sodium.randombytes_uniform(pool.length)]);
    }
  }
  while (chars.length < length) {
    chars.push(combined[sodium.randombytes_uniform(combined.length)]);
  }

  // Unbiased Fisher-Yates shuffle
  for (let i = chars.length - 1; i > 0; i--) {
    const j = sodium.randombytes_uniform(i + 1);
    const tmp = chars[i];
    chars[i] = chars[j];
    chars[j] = tmp;
  }
  return chars.join('');
}

export function generatePassphrase(
  sodium: SodiumSumoInstance,
  options: PassphraseGenOptions,
): string {
  const count = Math.max(3, Math.min(12, Math.round(options.wordCount)));
  const words: string[] = [];
  for (let i = 0; i < count; i++) {
    let w =
      TALACHABI_WORDLIST[sodium.randombytes_uniform(TALACHABI_WORDLIST.length)];
    if (options.capitalize && w.length > 0) {
      w = w[0].toUpperCase() + w.slice(1);
    }
    words.push(w);
  }
  if (options.includeNumber && words.length > 0) {
    const idx = sodium.randombytes_uniform(words.length);
    const digit = sodium.randombytes_uniform(10);
    words[idx] = `${words[idx]}${digit}`;
  }
  return words.join(options.separator);
}

const SEAL_DOMAIN_TAG = textEncoder.encode('talachabi:v1:pending-save-box-seed');

/**
 * Deterministically derives an X25519 keypair from the Vault Key (VK) using
 * BLAKE2b keyed hash so pending logins can be encrypted with `crypto_box_seal`
 * even while the vault is locked (zero plaintext on disk, no master password
 * needed to save), and unsealed strictly once VK is unwrapped.
 */
export function derivePendingSaveKeypair(
  sodium: SodiumSumoInstance,
  vaultKey: Uint8Array,
): { publicKey: Uint8Array; privateKey: Uint8Array } {
  const seed = sodium.crypto_generichash(32, SEAL_DOMAIN_TAG, vaultKey);
  try {
    const kp = sodium.crypto_box_seed_keypair(seed);
    return { publicKey: kp.publicKey, privateKey: kp.privateKey };
  } finally {
    zeroBytes(seed);
  }
}

export function sealPendingLoginJson(
  sodium: SodiumSumoInstance,
  payloadJson: string,
  publicKeyB64: string,
): string {
  const pubKey = fromBase64(sodium, publicKeyB64);
  const plain = textEncoder.encode(payloadJson);
  try {
    const sealed = sodium.crypto_box_seal(plain, pubKey);
    return toBase64(sodium, sealed);
  } finally {
    zeroBytes(plain);
  }
}

export function unsealPendingLoginJson(
  sodium: SodiumSumoInstance,
  sealedB64: string,
  vaultKey: Uint8Array,
): string {
  const kp = derivePendingSaveKeypair(sodium, vaultKey);
  try {
    return unsealWithKeypair(sodium, sealedB64, kp.publicKey, kp.privateKey);
  } finally {
    zeroBytes(kp.privateKey);
  }
}

export function generateEphemeralBoxKeypair(sodium: SodiumSumoInstance): {
  publicKey: Uint8Array;
  privateKey: Uint8Array;
} {
  const kp = sodium.crypto_box_keypair();
  return { publicKey: kp.publicKey, privateKey: kp.privateKey };
}

export function generatePairingSessionId(sodium: SodiumSumoInstance): string {
  return sodium.to_base64(
    sodium.randombytes_buf(24),
    sodium.base64_variants.URLSAFE_NO_PADDING,
  );
}

export function toBase64UrlNoPad(
  sodium: SodiumSumoInstance,
  bytes: Uint8Array,
): string {
  return sodium.to_base64(bytes, sodium.base64_variants.URLSAFE_NO_PADDING);
}

export function unsealWithKeypair(
  sodium: SodiumSumoInstance,
  sealedB64: string,
  publicKey: Uint8Array,
  privateKey: Uint8Array,
): string {
  const sealed = fromBase64(sodium, sealedB64);
  try {
    const plain = sodium.crypto_box_seal_open(sealed, publicKey, privateKey);
    try {
      return textDecoder.decode(plain);
    } finally {
      zeroBytes(plain);
    }
  } catch {
    throw new CryptoError('auth_failed', 'Failed to unseal paired payload.');
  }
}
