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

/**
 * Redacted banner info safe to return to a top-level content script (NEVER includes password).
 */
export interface SafePendingSaveInfo {
  origin: string;
  hostname: string;
  url: string;
  username: string;
}

export interface PageAutofillSummaryItem {
  id: string;
  title: string;
  username: string;
}

export interface PageAutofillStatus {
  hasVault: boolean;
  unlocked: boolean;
  locale: 'en' | 'bn';
  matches: PageAutofillSummaryItem[];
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
  sealedPendingCount?: number;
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
  | {
      /**
       * Saves a login immediately when unlocked, OR seals it via X25519
       * `crypto_box_seal` when locked so users NEVER need to enter their
       * master password just to save a newly entered credential.
       */
      type: 'QUICK_SAVE_LOGIN';
      title: string;
      username: string;
      password: string;
      url: string;
    }
  | { type: 'DELETE_ITEM'; itemId: string }
  | { type: 'FILL_IN_ACTIVE_TAB'; itemId: string; tabId: number; tabUrl: string }
  | { type: 'GET_PAGE_AUTOFILL'; pageUrl?: string }
  | { type: 'GET_PENDING_SAVE'; pageUrl?: string }
  | { type: 'CONFIRM_PENDING_SAVE'; title: string; username: string }
  | { type: 'OPEN_EXTENSION_POPUP' }
  | { type: 'GET_FILL_CREDENTIAL_FOR_PAGE'; itemId: string; pageUrl?: string }
  | { type: 'SIGN_IN_GOOGLE' }
  | { type: 'SYNC_NOW' }
  | { type: 'SIGN_OUT_GOOGLE' }
  | { type: 'SET_OAUTH_CLIENT_ID'; clientId: string }
  | { type: 'EXPORT_ENCRYPTED_VAULT' }
  | { type: 'IMPORT_ENCRYPTED_VAULT'; envelopeJson: string }
  | { type: 'GET_QR_PAIRING_SESSION'; forceRefresh?: boolean }
  | { type: 'POLL_QR_PAIRING_SESSION' }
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
