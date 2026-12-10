import type { CipherBlob, KdfParams } from '../crypto/coreCrypto';

export interface EncryptedVaultItem {
  id: string;
  rev: number;
  updatedAt: number;
  deleted: boolean;
  nonce: string;
  ct: string;
}

/**
 * Exact byte-compatible JSON v1 vault file shared with Flutter (`talachabi-vault.json`).
 */
export interface VaultEnvelope {
  v: 1;
  kdf: KdfParams;
  wrappedByPassword: CipherBlob;
  wrappedByRecovery: CipherBlob;
  items: EncryptedVaultItem[];
}

export type VaultItemType =
  | 'login'
  | 'card'
  | 'note'
  | 'identity'
  | 'wifi'
  | 'api_key'
  | 'folder';

export interface CustomField {
  label: string;
  value: string;
  hidden?: boolean;
}

export interface PasswordHistoryEntry {
  password: string;
  changedAt: number;
}

export interface LoginData {
  username: string;
  password: string;
  urls: string[];
  totpSecret?: string;
}

export interface VaultItem {
  id: string;
  type: VaultItemType;
  title: string;
  folderId?: string | null;
  tags: string[];
  favorite: boolean;
  createdAt: number;
  updatedAt: number;
  notes: string;
  customFields: CustomField[];
  passwordHistory: PasswordHistoryEntry[];
  login?: LoginData;
  rev: number;
  deleted: boolean;
}

export type SyncState = 'localOnly' | 'synced' | 'syncing' | 'offline' | 'error';

export interface ExtensionSettings {
  theme: 'dark' | 'light';
  locale: 'en' | 'bn';
  autoLockMinutes: 1 | 5 | 15 | 30;
  clipboardClearSeconds: 15 | 30 | 60;
}

export const DEFAULT_EXTENSION_SETTINGS: ExtensionSettings = {
  theme: 'dark',
  locale: 'en',
  autoLockMinutes: 15,
  clipboardClearSeconds: 30,
};
