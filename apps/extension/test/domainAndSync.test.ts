import { describe, expect, it } from 'vitest';
import {
  KEY_BYTES,
  SALT_BYTES,
  VAULT_VERSION,
  deriveKek,
  encryptItemJson,
  getSodium,
  toBase64,
  wrapVaultKeyWithPassword,
  wrapVaultKeyWithRecoveryKey,
} from '../src/crypto/coreCrypto';
import {
  DriveSyncError,
  type DriveVaultClient,
  type RemoteVaultSnapshot,
} from '../src/sync/driveClient';
import { syncVaultWithDrive } from '../src/sync/syncEngine';
import {
  domainsMatch,
  findMatchingLoginsForUrl,
  isSafeFrameForFill,
} from '../src/vault/domainMatch';
import type { VaultEnvelope, VaultItem } from '../src/vault/types';

class FakeDriveClient implements DriveVaultClient {
  stored: VaultEnvelope | null = null;
  etagSeq = 0;
  etag = '';
  uploadAttempts = 0;
  onBeforeNextUpload: (() => void) | null = null;

  seed(env: VaultEnvelope): void {
    this.etagSeq++;
    this.etag = `"etag-${this.etagSeq}"`;
    this.stored = env;
  }

  async downloadVault(): Promise<RemoteVaultSnapshot | null> {
    if (!this.stored) return null;
    return { fileId: 'file-1', etag: this.etag, envelope: this.stored };
  }

  async uploadVault(params: {
    envelope: VaultEnvelope;
    knownFileId?: string;
    expectedEtag?: string;
  }): Promise<{ fileId: string; etag: string }> {
    this.uploadAttempts++;
    if (this.onBeforeNextUpload) {
      const fn = this.onBeforeNextUpload;
      this.onBeforeNextUpload = null;
      fn();
    }
    if (this.stored && params.expectedEtag && params.expectedEtag !== this.etag) {
      throw new DriveSyncError('conflict', '412');
    }
    this.etagSeq++;
    this.etag = `"etag-${this.etagSeq}"`;
    this.stored = params.envelope;
    return { fileId: 'file-1', etag: this.etag };
  }
}

describe('Domain matching & cross-origin iframe security', () => {
  it('matches exact registrable domains and blocks phishing or sibling multi-part TLDs', () => {
    expect(domainsMatch('accounts.github.com', 'github.com')).toBe(true);
    expect(domainsMatch('portal.nagad.com.bd', 'nagad.com.bd')).toBe(true);
    expect(domainsMatch('evil-github.com', 'github.com')).toBe(false);
    expect(domainsMatch('github.com.evil.org', 'github.com')).toBe(false);
    expect(domainsMatch('other.com.bd', 'nagad.com.bd')).toBe(false);
  });

  it('NEVER fills into cross-origin iframes or insecure HTTP sites', () => {
    // Safe top-level HTTPS matching domain
    expect(
      isSafeFrameForFill({
        frameUrl: 'https://github.com/login',
        topOrigin: 'https://github.com',
        isTopFrame: true,
        expectedDomain: 'github.com',
      }),
    ).toBe(true);

    // Cross-origin iframe MUST be blocked even if iframe URL matches domain!
    expect(
      isSafeFrameForFill({
        frameUrl: 'https://github.com/login',
        topOrigin: 'https://evil-wrapper.example',
        isTopFrame: false,
        expectedDomain: 'github.com',
      }),
    ).toBe(false);

    // Cross-origin iframe where SecurityError prevented reading topOrigin -> blocked!
    expect(
      isSafeFrameForFill({
        frameUrl: 'https://github.com/login',
        topOrigin: null,
        isTopFrame: false,
        expectedDomain: 'github.com',
      }),
    ).toBe(false);

    // Insecure HTTP production site -> blocked!
    expect(
      isSafeFrameForFill({
        frameUrl: 'http://github.com/login',
        topOrigin: 'http://github.com',
        isTopFrame: true,
        expectedDomain: 'github.com',
      }),
    ).toBe(false);
  });

  it('filters VaultItem logins strictly for current tab URL', () => {
    const items: VaultItem[] = [
      {
        id: '1',
        type: 'login',
        title: 'GitHub',
        tags: [],
        favorite: false,
        createdAt: 1,
        updatedAt: 1,
        notes: '',
        customFields: [],
        passwordHistory: [],
        login: { username: 'dev', password: 'pw', urls: ['https://github.com'] },
        rev: 1,
        deleted: false,
      },
      {
        id: '2',
        type: 'login',
        title: 'Bank',
        tags: [],
        favorite: false,
        createdAt: 1,
        updatedAt: 1,
        notes: '',
        customFields: [],
        passwordHistory: [],
        login: {
          username: 'acct',
          password: 'pw2',
          urls: ['https://mybank.com.bd'],
        },
        rev: 1,
        deleted: false,
      },
    ];

    expect(
      findMatchingLoginsForUrl(items, 'https://gist.github.com').map((i) => i.id),
    ).toEqual(['1']);
    expect(
      findMatchingLoginsForUrl(items, 'https://evil-github.com'),
    ).toEqual([]);
  });
});

describe('Extension Google Drive appDataFolder sync + 412 conflict retry', () => {
  it('verifies AEAD tags of remote items and retries cleanly on HTTP 412 conflict', async () => {
    const sodium = await getSodium();
    const vk = sodium.randombytes_buf(KEY_BYTES);
    const kdf = {
      alg: 'argon2id' as const,
      salt: toBase64(sodium, sodium.randombytes_buf(SALT_BYTES)),
      mem: 8192,
      iter: 2,
      par: 1,
    };
    const kek = deriveKek(sodium, 'ext-master-pass-2026!', kdf);
    const rec = sodium.randombytes_buf(KEY_BYTES);

    const makeEnv = (items: VaultEnvelope['items']): VaultEnvelope => ({
      v: VAULT_VERSION,
      kdf,
      wrappedByPassword: wrapVaultKeyWithPassword(sodium, vk, kek),
      wrappedByRecovery: wrapVaultKeyWithRecoveryKey(sodium, vk, rec),
      items,
    });

    const encA = encryptItemJson(
      sodium,
      JSON.stringify({ id: 'a', type: 'login', title: 'MobileItem' }),
      vk,
      'a',
      1,
    );
    const encB = encryptItemJson(
      sodium,
      JSON.stringify({ id: 'b', type: 'login', title: 'ChromeItem' }),
      vk,
      'b',
      1,
    );
    const encC = encryptItemJson(
      sodium,
      JSON.stringify({ id: 'c', type: 'login', title: 'ConcurrentMobileItem' }),
      vk,
      'c',
      1,
    );

    const itemA = {
      id: 'a',
      rev: 1,
      updatedAt: 100,
      deleted: false,
      nonce: encA.nonce,
      ct: encA.ct,
    };
    const itemB = {
      id: 'b',
      rev: 1,
      updatedAt: 200,
      deleted: false,
      nonce: encB.nonce,
      ct: encB.ct,
    };
    const itemC = {
      id: 'c',
      rev: 1,
      updatedAt: 250,
      deleted: false,
      nonce: encC.nonce,
      ct: encC.ct,
    };

    const drive = new FakeDriveClient();
    drive.seed(makeEnv([itemA]));

    // Simulate mobile app uploading itemC concurrently right before extension uploads itemB!
    drive.onBeforeNextUpload = () => {
      drive.seed(makeEnv([itemA, itemC]));
    };

    const outcome = await syncVaultWithDrive({
      client: drive,
      localEnvelope: makeEnv([itemA, itemB]),
      sodium,
      vaultKey: vk,
    });

    expect(drive.uploadAttempts).toBe(2);
    expect(outcome.mergedEnvelope.items.map((i) => i.id)).toEqual(['a', 'b', 'c']);
    expect(drive.stored?.items.map((i) => i.id)).toEqual(['a', 'b', 'c']);
  });
});
