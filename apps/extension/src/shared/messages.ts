import type {
  ExtensionSettings,
  SyncState,
  VaultItem,
} from '../vault/types';

export interface PendingSaveCandidate {
  origin: string;
  hostname: string;
  url: string;
  username: string;
  password: string;
  capturedAt: number;
}

export interface PopupStateSnapshot {
  hasVault: boolean;
  unlocked: boolean;
  items: VaultItem[];
  settings: ExtensionSettings;
  syncState: SyncState;
  syncErrorCode?: string | null;
  accountEmail: string | null;
  lastSyncedAt: number | null;
  pendingSave: PendingSaveCandidate | null;
  oauthClientId?: string;
}

export type RuntimeRequest =
  | { type: 'GET_STATE' }
  | { type: 'CREATE_VAULT'; masterPassword: string }
  | { type: 'UNLOCK_PASSWORD'; masterPassword: string }
  | { type: 'LOCK_VAULT' }
  | {
      type: 'SAVE_LOGIN';
      title: string;
      username: string;
      password: string;
      url: string;
      notes?: string;
      itemId?: string;
    }
  | { type: 'DELETE_ITEM'; itemId: string }
  | { type: 'FILL_IN_ACTIVE_TAB'; itemId: string; tabId: number; tabUrl: string }
  | { type: 'SIGN_IN_GOOGLE' }
  | { type: 'SYNC_NOW' }
  | { type: 'SIGN_OUT_GOOGLE' }
  | { type: 'SET_OAUTH_CLIENT_ID'; clientId: string }
  | { type: 'EXPORT_ENCRYPTED_VAULT' }
  | { type: 'IMPORT_ENCRYPTED_VAULT'; envelopeJson: string }
  | { type: 'UPDATE_SETTINGS'; patch: Partial<ExtensionSettings> }
  | { type: 'DISMISS_PENDING_SAVE' }
  | {
      type: 'CAPTURE_SAVE_CANDIDATE';
      origin: string;
      hostname: string;
      url: string;
      username: string;
      password: string;
    };

export type ContentFillMessage = {
  type: 'TALACHABI_FILL_FORM';
  expectedDomain: string;
  username: string;
  password: string;
};

export interface RuntimeResponse<T = unknown> {
  ok: boolean;
  data?: T;
  error?: string;
}
