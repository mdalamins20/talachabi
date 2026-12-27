import {
  DEFAULT_KDF_ITER,
  DEFAULT_KDF_MEM_KIB,
  DEFAULT_KDF_PAR,
  KEY_BYTES,
  SALT_BYTES,
  VAULT_VERSION,
  decryptItemJson,
  deriveKek,
  derivePendingSaveKeypair,
  encodeRecoveryKey,
  encryptItemJson,
  fromBase64,
  getSodium,
  sealPendingLoginJson,
  toBase64,
  unsealPendingLoginJson,
  unwrapVaultKeyWithPassword,
  wrapVaultKeyWithPassword,
  wrapVaultKeyWithRecoveryKey,
  zeroBytes,
  type SodiumSumoInstance,
} from '../crypto/coreCrypto';
import {
  DriveSyncError,
  GoogleDriveAppDataClient,
} from '../sync/driveClient';
import { syncVaultWithDrive } from '../sync/syncEngine';
import {
  checkDeviceRevoked,
  createQrPairingSession,
  disposeQrPairingSession,
  pollQrPairingOnce,
  syncLinkedVaultRoom,
  type QrPairingSession,
} from '../sync/qrPairing';
import { findMatchingLoginsForUrl, registrableDomain } from '../vault/domainMatch';
import {
  DEFAULT_EXTENSION_SETTINGS,
  type EncryptedVaultItem,
  type ExtensionSettings,
  type SyncState,
  type VaultEnvelope,
  type VaultItem,
} from '../vault/types';
import type {
  ContentFillMessage,
  PageAutofillStatus,
  PendingSaveCandidate,
  PopupStateSnapshot,
  RuntimeRequest,
  RuntimeResponse,
} from '../shared/messages';

// STRICT STORAGE BOUNDARY (Spec Phase 4):
// - chrome.storage.local holds ONLY encrypted VaultEnvelope, non-sensitive UI settings,
//   public sealing key (X25519 pubkey only), sealed-box pending login ciphertexts, and sync metadata.
// - chrome.storage.session (RAM-only, TRUSTED_CONTEXTS) holds ONLY active session VK while unlocked
//   and ephemeral pending save prompt. NEVER written to chrome.storage.local!
const LOCAL_ENVELOPE_KEY = 'talachabi_encrypted_envelope';
const LOCAL_SETTINGS_KEY = 'talachabi_settings';
const LOCAL_SYNC_META_KEY = 'talachabi_sync_meta';
const LOCAL_OAUTH_CLIENT_ID_KEY = 'talachabi_oauth_client_id';
const LOCAL_SEAL_PUBKEY_KEY = 'talachabi_seal_pubkey_b64';
const LOCAL_SEALED_QUEUE_KEY = 'talachabi_sealed_pending_logins';
const LOCAL_LINKED_DEVICE_ID_KEY = 'talachabi_linked_device_id';
const LOCAL_SYNC_ROOM_ID_KEY = 'talachabi_sync_room_id';

const SESSION_VK_KEY = 'talachabi_session_vk_b64';
const SESSION_PENDING_SAVE_KEY = 'talachabi_pending_save';
const SESSION_AUTO_SAVE_QUEUE_KEY = 'talachabi_session_autosave_queue';
const SESSION_WEB_AUTH_TOKEN_KEY = 'talachabi_web_auth_token';
const SESSION_QR_PAIRING_KEY = 'talachabi_qr_pairing_session_v1';
const AUTOLOCK_ALARM = 'talachabi_autolock';
const REVOCATION_CHECK_ALARM = 'talachabi_revocation_check';
let lastRevocationCheckMs = 0;
let lastLinkedSyncMs = 0;

interface StoredQrPairingSession {
  sessionId: string;
  publicKeyB64: string;
  privateKeyB64: string;
  deviceLabel: string;
  qrUri: string;
  expiresAtMs: number;
}

async function getOrCreateExtensionQrSession(
  forceRefresh = false,
): Promise<QrPairingSession> {
  const sodium = await getSodium();
  if (!forceRefresh) {
    const res = await chrome.storage.session.get(SESSION_QR_PAIRING_KEY);
    const saved = res[SESSION_QR_PAIRING_KEY] as
      | StoredQrPairingSession
      | undefined;
    if (saved && Date.now() < saved.expiresAtMs - 10_000) {
      return {
        sessionId: saved.sessionId,
        publicKey: fromBase64(sodium, saved.publicKeyB64),
        privateKey: fromBase64(sodium, saved.privateKeyB64),
        deviceLabel: saved.deviceLabel,
        qrUri: saved.qrUri,
        expiresAtMs: saved.expiresAtMs,
      };
    }
  }
  const fresh = createQrPairingSession(sodium, 'Chrome Extension');
  const toStore: StoredQrPairingSession = {
    sessionId: fresh.sessionId,
    publicKeyB64: toBase64(sodium, fresh.publicKey),
    privateKeyB64: toBase64(sodium, fresh.privateKey),
    deviceLabel: fresh.deviceLabel,
    qrUri: fresh.qrUri,
    expiresAtMs: fresh.expiresAtMs,
  };
  await chrome.storage.session.set({ [SESSION_QR_PAIRING_KEY]: toStore });
  return fresh;
}

interface SyncMeta {
  signedIn: boolean;
  accountEmail: string | null;
  lastSyncedAt: number | null;
}

let inMemoryVk: Uint8Array | null = null;
let inMemoryItems: VaultItem[] = [];
let currentSyncState: SyncState = 'localOnly';
let currentSyncErrorCode: string | null = null;

async function configureSessionStorageSecurity(): Promise<void> {
  try {
    await chrome.storage.session.setAccessLevel({
      accessLevel: 'TRUSTED_CONTEXTS',
    });
  } catch {
    // Older Chromium versions without setAccessLevel
  }
}

async function readLinkedDeviceId(): Promise<string | null> {
  const res = await chrome.storage.local.get(LOCAL_LINKED_DEVICE_ID_KEY);
  const val = res[LOCAL_LINKED_DEVICE_ID_KEY];
  return typeof val === 'string' && val.length > 0 ? val : null;
}

async function writeLinkedDeviceId(deviceId: string | null): Promise<void> {
  if (!deviceId) {
    await chrome.storage.local.remove(LOCAL_LINKED_DEVICE_ID_KEY);
    await chrome.alarms.clear(REVOCATION_CHECK_ALARM);
  } else {
    await chrome.storage.local.set({ [LOCAL_LINKED_DEVICE_ID_KEY]: deviceId });
    chrome.alarms.create(REVOCATION_CHECK_ALARM, { periodInMinutes: 1 });
  }
}

async function readSyncRoomId(): Promise<string | null> {
  const res = await chrome.storage.local.get(LOCAL_SYNC_ROOM_ID_KEY);
  const val = res[LOCAL_SYNC_ROOM_ID_KEY];
  return typeof val === 'string' && val.length >= 24 ? val : null;
}

async function writeSyncRoomId(roomId: string | null | undefined): Promise<void> {
  if (!roomId) {
    await chrome.storage.local.remove(LOCAL_SYNC_ROOM_ID_KEY);
  } else {
    await chrome.storage.local.set({ [LOCAL_SYNC_ROOM_ID_KEY]: roomId });
  }
}

async function runLinkedVaultSync(force = false): Promise<void> {
  const now = Date.now();
  if (!force && now - lastLinkedSyncMs < 15_000) return;
  const roomId = await readSyncRoomId();
  if (!roomId) return;
  if (!(await ensureUnlockedFromSession()) || !inMemoryVk) return;
  const localEnv = await readLocalEnvelope();
  if (!localEnv) return;

  lastLinkedSyncMs = now;
  try {
    const sodium = await getSodium();
    const outcome = await syncLinkedVaultRoom({
      sodium,
      roomId,
      localEnvelope: localEnv,
      vaultKey: inMemoryVk,
    });
    if (outcome.localChanged) {
      await writeLocalEnvelope(outcome.mergedEnvelope);
      inMemoryItems = await decryptAllActive(
        sodium,
        outcome.mergedEnvelope,
        inMemoryVk,
      );
      void chrome.runtime
        .sendMessage({ type: 'TALACHABI_STATE_CHANGED' })
        .catch(() => {});
    }
    const meta = await readSyncMeta();
    if (!meta.signedIn) {
      currentSyncState = 'synced';
      currentSyncErrorCode = null;
      await writeSyncMeta({
        ...meta,
        lastSyncedAt: Date.now(),
      });
    }
  } catch {
    // Offline or transient error — keep local vault intact.
  }
}

async function checkAndApplyRemoteRevocation(force = false): Promise<boolean> {
  const now = Date.now();
  if (!force && now - lastRevocationCheckMs < 20_000) return false;
  lastRevocationCheckMs = now;
  const deviceId = await readLinkedDeviceId();
  if (!deviceId) return false;
  const revoked = await checkDeviceRevoked(deviceId);
  if (!revoked) return false;

  zeroBytes(inMemoryVk);
  inMemoryVk = null;
  inMemoryItems = [];
  currentSyncState = 'localOnly';
  currentSyncErrorCode = null;
  await chrome.storage.session.remove([SESSION_VK_KEY, SESSION_PENDING_SAVE_KEY]);
  await chrome.storage.local.remove([
    LOCAL_ENVELOPE_KEY,
    LOCAL_SYNC_META_KEY,
    LOCAL_SEAL_PUBKEY_KEY,
    LOCAL_SEALED_QUEUE_KEY,
    LOCAL_LINKED_DEVICE_ID_KEY,
    LOCAL_SYNC_ROOM_ID_KEY,
  ]);
  await chrome.alarms.clear(AUTOLOCK_ALARM);
  await chrome.alarms.clear(REVOCATION_CHECK_ALARM);
  void chrome.runtime.sendMessage({ type: 'TALACHABI_STATE_CHANGED' }).catch(() => {});
  return true;
}

async function readLocalEnvelope(): Promise<VaultEnvelope | null> {
  const res = await chrome.storage.local.get(LOCAL_ENVELOPE_KEY);
  return (res[LOCAL_ENVELOPE_KEY] as VaultEnvelope | undefined) ?? null;
}

async function writeLocalEnvelope(envelope: VaultEnvelope): Promise<void> {
  await chrome.storage.local.set({ [LOCAL_ENVELOPE_KEY]: envelope });
}

async function readSettings(): Promise<ExtensionSettings> {
  const res = await chrome.storage.local.get(LOCAL_SETTINGS_KEY);
  return {
    ...DEFAULT_EXTENSION_SETTINGS,
    ...((res[LOCAL_SETTINGS_KEY] as Partial<ExtensionSettings> | undefined) ?? {}),
  };
}

async function readSyncMeta(): Promise<SyncMeta> {
  const res = await chrome.storage.local.get(LOCAL_SYNC_META_KEY);
  return {
    signedIn: false,
    accountEmail: null,
    lastSyncedAt: null,
    ...((res[LOCAL_SYNC_META_KEY] as Partial<SyncMeta> | undefined) ?? {}),
  };
}

async function writeSyncMeta(meta: SyncMeta): Promise<void> {
  await chrome.storage.local.set({ [LOCAL_SYNC_META_KEY]: meta });
}

async function readSealPublicKey(): Promise<string | null> {
  const res = await chrome.storage.local.get(LOCAL_SEAL_PUBKEY_KEY);
  return (res[LOCAL_SEAL_PUBKEY_KEY] as string | undefined) ?? null;
}

async function ensureSealPublicKeyStored(
  sodium: SodiumSumoInstance,
  vk: Uint8Array,
): Promise<void> {
  const kp = derivePendingSaveKeypair(sodium, vk);
  try {
    const pubB64 = toBase64(sodium, kp.publicKey);
    await chrome.storage.local.set({ [LOCAL_SEAL_PUBKEY_KEY]: pubB64 });
  } finally {
    zeroBytes(kp.privateKey);
  }
}

async function readSealedQueue(): Promise<string[]> {
  const res = await chrome.storage.local.get(LOCAL_SEALED_QUEUE_KEY);
  const arr = res[LOCAL_SEALED_QUEUE_KEY];
  return Array.isArray(arr) ? arr.filter((x): x is string => typeof x === 'string') : [];
}

async function upsertLoginIntoUnlockedVault(
  sodium: SodiumSumoInstance,
  vk: Uint8Array,
  params: {
    title: string;
    username: string;
    password: string;
    url: string;
    notes?: string;
    itemId?: string;
  },
): Promise<boolean> {
  const envelope = await readLocalEnvelope();
  if (!envelope) return false;

  const nowSec = Math.floor(Date.now() / 1000);
  const cleanUser = params.username.trim();
  const cleanUrl = params.url.trim();
  const domain = cleanUrl ? registrableDomain(cleanUrl) : null;

  let targetId = params.itemId;
  if (!targetId && domain) {
    const matched = inMemoryItems.find(
      (i) =>
        i.type === 'login' &&
        (i.login?.username ?? '').trim().toLowerCase() === cleanUser.toLowerCase() &&
        (i.login?.urls ?? []).some((u) => registrableDomain(u) === domain),
    );
    if (matched) targetId = matched.id;
  }

  const id = targetId ?? crypto.randomUUID();
  const existingIdx = envelope.items.findIndex((e) => e.id === id);
  const nextRev = existingIdx >= 0 ? envelope.items[existingIdx].rev + 1 : 1;
  const existingItem = inMemoryItems.find((i) => i.id === id);

  const history = [...(existingItem?.passwordHistory ?? [])];
  if (
    existingItem?.login?.password &&
    existingItem.login.password !== params.password
  ) {
    history.push({
      password: existingItem.login.password,
      changedAt: nowSec,
    });
  }

  const urls = [...(existingItem?.login?.urls ?? [])];
  if (cleanUrl && !urls.includes(cleanUrl)) {
    urls.unshift(cleanUrl);
  }

  const payloadObj = {
    id,
    type: 'login' as const,
    title: params.title.trim() || existingItem?.title || domain || 'Login',
    tags: existingItem?.tags ?? [],
    favorite: existingItem?.favorite ?? false,
    createdAt: existingItem?.createdAt ?? nowSec,
    updatedAt: nowSec,
    notes: params.notes?.trim() ?? existingItem?.notes ?? '',
    customFields: existingItem?.customFields ?? [],
    passwordHistory: history,
    login: {
      username: cleanUser,
      password: params.password,
      urls,
    },
  };

  const blob = encryptItemJson(
    sodium,
    JSON.stringify(payloadObj),
    vk,
    id,
    nextRev,
    envelope.v,
  );
  const encRecord: EncryptedVaultItem = {
    id,
    rev: nextRev,
    updatedAt: nowSec,
    deleted: false,
    nonce: blob.nonce,
    ct: blob.ct,
  };

  const nextItems = [...envelope.items];
  if (existingIdx >= 0) nextItems[existingIdx] = encRecord;
  else nextItems.push(encRecord);

  const nextEnvelope: VaultEnvelope = { ...envelope, items: nextItems };
  await writeLocalEnvelope(nextEnvelope);
  inMemoryItems = await decryptAllActive(sodium, nextEnvelope, vk);
  return true;
}

async function flushSealedPendingLogins(
  sodium: SodiumSumoInstance,
  vk: Uint8Array,
): Promise<boolean> {
  let mergedAny = false;

  // 1) Flush X25519 sealed-box items persisted in local storage while locked.
  const queue = await readSealedQueue();
  if (queue.length > 0) {
    for (const sealedB64 of queue) {
      try {
        const raw = unsealPendingLoginJson(sodium, sealedB64, vk);
        const parsed = JSON.parse(raw) as {
          title?: string;
          username?: string;
          password?: string;
          url?: string;
        };
        if (parsed.password) {
          const ok = await upsertLoginIntoUnlockedVault(sodium, vk, {
            title: parsed.title ?? '',
            username: parsed.username ?? '',
            password: parsed.password,
            url: parsed.url ?? '',
          });
          if (ok) mergedAny = true;
        }
      } catch {
        // Ignore corrupt or mismatched sealed items.
      }
    }
    await chrome.storage.local.remove(LOCAL_SEALED_QUEUE_KEY);
  }

  // 2) Flush any RAM-only session-queued logins captured before the vault had
  // a sealing public key (e.g., right after Drive restore before first unlock).
  try {
    const sessRes = await chrome.storage.session.get(SESSION_AUTO_SAVE_QUEUE_KEY);
    const sessQueue = Array.isArray(sessRes[SESSION_AUTO_SAVE_QUEUE_KEY])
      ? (sessRes[SESSION_AUTO_SAVE_QUEUE_KEY] as Array<{
          title?: string;
          username?: string;
          password?: string;
          url?: string;
        }>)
      : [];
    if (sessQueue.length > 0) {
      for (const item of sessQueue) {
        if (item.password) {
          const ok = await upsertLoginIntoUnlockedVault(sodium, vk, {
            title: item.title ?? '',
            username: item.username ?? '',
            password: item.password,
            url: item.url ?? '',
          });
          if (ok) mergedAny = true;
        }
      }
      await chrome.storage.session.remove(SESSION_AUTO_SAVE_QUEUE_KEY);
    }
  } catch {
    // Ignore session storage errors.
  }

  return mergedAny;
}

async function scheduleAutoLock(): Promise<void> {
  const settings = await readSettings();
  await chrome.alarms.clear(AUTOLOCK_ALARM);
  await chrome.alarms.create(AUTOLOCK_ALARM, {
    delayInMinutes: settings.autoLockMinutes,
  });
}

async function decryptAllActive(
  sodium: SodiumSumoInstance,
  envelope: VaultEnvelope,
  vk: Uint8Array,
): Promise<VaultItem[]> {
  const items: VaultItem[] = [];
  for (const enc of envelope.items) {
    if (enc.deleted) continue;
    const rawJson = decryptItemJson(
      sodium,
      { nonce: enc.nonce, ct: enc.ct },
      vk,
      enc.id,
      enc.rev,
      envelope.v,
    );
    const parsed = JSON.parse(rawJson) as Omit<VaultItem, 'rev' | 'deleted'>;
    items.push({
      ...parsed,
      tags: parsed.tags ?? [],
      customFields: parsed.customFields ?? [],
      passwordHistory: parsed.passwordHistory ?? [],
      rev: enc.rev,
      deleted: false,
    });
  }
  items.sort((a, b) => a.title.toLowerCase().localeCompare(b.title.toLowerCase()));
  return items;
}

async function ensureUnlockedFromSession(): Promise<boolean> {
  if (inMemoryVk) return true;
  const sessionData = await chrome.storage.session.get(SESSION_VK_KEY);
  const vkB64 = sessionData[SESSION_VK_KEY] as string | undefined;
  if (!vkB64) return false;

  const envelope = await readLocalEnvelope();
  if (!envelope) return false;

  const sodium = await getSodium();
  const vk = fromBase64(sodium, vkB64);
  inMemoryVk = vk;
  inMemoryItems = await decryptAllActive(sodium, envelope, vk);
  // Ensure X25519 public sealing key exists even for vaults unlocked prior to upgrade.
  if (!(await readSealPublicKey())) {
    await ensureSealPublicKeyStored(sodium, vk);
  }
  return true;
}

const ENV_OAUTH_CLIENT_ID = (
  import.meta.env.VITE_GOOGLE_OAUTH_CLIENT_ID ?? ''
).trim();

async function readOAuthClientId(): Promise<string> {
  const res = await chrome.storage.local.get(LOCAL_OAUTH_CLIENT_ID_KEY);
  const stored = (
    (res[LOCAL_OAUTH_CLIENT_ID_KEY] as string | undefined) ?? ''
  ).trim();
  return stored || ENV_OAUTH_CLIENT_ID;
}

async function lockVault(): Promise<void> {
  zeroBytes(inMemoryVk);
  inMemoryVk = null;
  inMemoryItems = [];
  await chrome.storage.session.remove(SESSION_VK_KEY);
  await chrome.alarms.clear(AUTOLOCK_ALARM);
}

async function runWebAuthFlow(
  clientId: string,
  interactive: boolean,
  loginHint?: string | null,
): Promise<string | null> {
  // DECISION: Use chrome.identity.getRedirectURL() with no path suffix so it
  // matches standard Google Cloud Console redirect URI `https://<ext-id>.chromiumapp.org/`.
  const redirectUri = chrome.identity.getRedirectURL();
  const authUrl = new URL('https://accounts.google.com/o/oauth2/v2/auth');
  authUrl.searchParams.set('client_id', clientId);
  authUrl.searchParams.set('redirect_uri', redirectUri);
  authUrl.searchParams.set('response_type', 'token');
  authUrl.searchParams.set(
    'scope',
    'https://www.googleapis.com/auth/drive.appdata email',
  );
  if (loginHint && loginHint.includes('@')) {
    authUrl.searchParams.set('login_hint', loginHint);
  }
  if (!interactive) {
    authUrl.searchParams.set('prompt', 'none');
  } else {
    authUrl.searchParams.set('prompt', 'select_account');
  }

  return new Promise((resolve) => {
    chrome.identity.launchWebAuthFlow(
      { url: authUrl.toString(), interactive },
      (redirectedTo) => {
        if (chrome.runtime.lastError || !redirectedTo) {
          resolve(null);
          return;
        }
        try {
          const hash = new URL(redirectedTo).hash.replace(/^#/, '');
          const params = new URLSearchParams(hash);
          const token = params.get('access_token');
          const expiresIn = Number(params.get('expires_in') ?? '3600');
          if (!token) {
            resolve(null);
            return;
          }
          void chrome.storage.session
            .set({
              [SESSION_WEB_AUTH_TOKEN_KEY]: {
                token,
                expiresAt: Date.now() + expiresIn * 1000,
              },
            })
            .finally(() => resolve(token));
        } catch {
          resolve(null);
        }
      },
    );
  });
}

async function launchWebAuthToken(
  clientId: string,
  interactive: boolean,
  loginHint?: string | null,
): Promise<string | null> {
  const cached = (await chrome.storage.session.get(SESSION_WEB_AUTH_TOKEN_KEY))[
    SESSION_WEB_AUTH_TOKEN_KEY
  ] as { token: string; expiresAt: number } | undefined;
  if (cached && cached.token && Date.now() < cached.expiresAt - 60_000) {
    return cached.token;
  }
  // Always attempt silent refresh first (with login_hint for multi-account Chrome)
  // so extension reload / restart never prompts unnecessarily.
  const silent = await runWebAuthFlow(clientId, false, loginHint);
  if (silent) return silent;
  if (!interactive) return null;
  return runWebAuthFlow(clientId, true, loginHint);
}

async function getGoogleToken(interactive: boolean): Promise<string | null> {
  const customClientId = await readOAuthClientId();
  if (customClientId) {
    const meta = await readSyncMeta();
    return launchWebAuthToken(customClientId, interactive, meta.accountEmail);
  }
  return new Promise((resolve) => {
    chrome.identity.getAuthToken({ interactive }, (result) => {
      if (chrome.runtime.lastError || !result) {
        resolve(null);
        return;
      }
      const token = typeof result === 'string' ? result : result.token;
      resolve(token ?? null);
    });
  });
}

async function fetchGoogleProfileEmail(
  accessToken?: string,
): Promise<string | null> {
  if (accessToken) {
    try {
      const res = await fetch('https://www.googleapis.com/oauth2/v3/userinfo', {
        headers: { Authorization: `Bearer ${accessToken}` },
      });
      if (res.ok) {
        const data = (await res.json()) as { email?: string };
        if (data.email) return data.email;
      }
    } catch {
      // Fall back to Chrome profile info if userinfo request fails.
    }
  }
  return new Promise((resolve) => {
    chrome.identity.getProfileUserInfo({ accountStatus: 'ANY' }, (info) => {
      if (chrome.runtime.lastError || !info?.email) {
        resolve(null);
        return;
      }
      resolve(info.email);
    });
  });
}

async function runCloudSync(
  preferLocalHeader = false,
  allowInteractiveAuth = false,
): Promise<void> {
  const meta = await readSyncMeta();
  if (!meta.signedIn) {
    currentSyncState = 'localOnly';
    currentSyncErrorCode = null;
    return;
  }

  const unlocked = await ensureUnlockedFromSession();
  const envelope = await readLocalEnvelope();
  if (!unlocked || !inMemoryVk || !envelope) return;

  currentSyncState = 'syncing';
  currentSyncErrorCode = null;
  const sodium = await getSodium();
  const client = new GoogleDriveAppDataClient(() =>
    getGoogleToken(allowInteractiveAuth),
  );

  try {
    const outcome = await syncVaultWithDrive({
      client,
      localEnvelope: envelope,
      sodium,
      vaultKey: inMemoryVk,
      preferLocalHeader,
    });

    if (outcome.localChanged) {
      await writeLocalEnvelope(outcome.mergedEnvelope);
      inMemoryItems = await decryptAllActive(
        sodium,
        outcome.mergedEnvelope,
        inMemoryVk,
      );
    }

    await writeSyncMeta({
      ...meta,
      lastSyncedAt: outcome.syncedAt,
    });
    currentSyncState = 'synced';
    currentSyncErrorCode = null;
    void notifyPopupStateChanged();
  } catch (err) {
    if (err instanceof DriveSyncError && err.code === 'offline') {
      currentSyncState = 'offline';
      currentSyncErrorCode = 'offline';
    } else if (err instanceof DriveSyncError && err.code === 'remote_corrupted') {
      // DECISION: If this extension has an EMPTY local vault (0 active items)
      // and Google Drive already holds a vault created on Mobile/Desktop (different
      // random Vault Key), adopt the cloud vault automatically and lock to the
      // Unlock screen so the user enters their Master Password once to sync all items.
      const localActiveCount = envelope.items.filter((i) => !i.deleted).length;
      if (localActiveCount === 0) {
        try {
          const remote = await client.downloadVault();
          if (remote) {
            await lockVault();
            await writeLocalEnvelope(remote.envelope);
            await writeSyncMeta({
              ...meta,
              lastSyncedAt: Date.now(),
            });
            currentSyncState = 'synced';
            currentSyncErrorCode = null;
            void notifyPopupStateChanged();
            return;
          }
        } catch {
          // Fall through to error state if download fails.
        }
      }
      currentSyncState = 'error';
      currentSyncErrorCode = 'remote_corrupted';
    } else if (err instanceof DriveSyncError) {
      currentSyncState = 'error';
      currentSyncErrorCode = err.code;
    } else {
      currentSyncState = 'error';
      currentSyncErrorCode = 'unknown';
    }
    void notifyPopupStateChanged();
  }
}

function notifyPopupStateChanged(): void {
  try {
    void chrome.runtime.sendMessage({ type: 'TALACHABI_STATE_CHANGED' }).catch(() => {
      // No open popup listener — ignore silently.
    });
  } catch {
    // Ignore when no popup is open.
  }
}

async function buildSnapshot(): Promise<PopupStateSnapshot> {
  const unlocked = await ensureUnlockedFromSession();
  const envelope = await readLocalEnvelope();
  const settings = await readSettings();
  const meta = await readSyncMeta();
  const pendingRes = await chrome.storage.session.get(SESSION_PENDING_SAVE_KEY);
  const pendingSave =
    (pendingRes[SESSION_PENDING_SAVE_KEY] as PendingSaveCandidate | undefined) ??
    null;

  const hasLinkedSync = Boolean(await readSyncRoomId());
  if (!meta.signedIn && !hasLinkedSync) {
    currentSyncState = 'localOnly';
  } else if (currentSyncState === 'localOnly') {
    currentSyncState = 'synced';
  }

  const oauthClientId = await readOAuthClientId();
  const sealedQueue = await readSealedQueue();

  return {
    hasVault: envelope !== null,
    unlocked,
    items: unlocked ? inMemoryItems.filter((i) => i.type !== 'folder') : [],
    settings,
    syncState: currentSyncState,
    syncErrorCode: currentSyncErrorCode,
    accountEmail: meta.accountEmail,
    lastSyncedAt: meta.lastSyncedAt,
    pendingSave,
    sealedPendingCount: sealedQueue.length,
    oauthClientId,
  };
}

const CONTENT_SCRIPT_ALLOWED_ACTIONS = new Set<RuntimeRequest['type']>([
  'CAPTURE_SAVE_CANDIDATE',
  'QUICK_SAVE_LOGIN',
  'GET_PENDING_SAVE',
  'CONFIRM_PENDING_SAVE',
  'DISMISS_PENDING_SAVE',
  'GET_PAGE_AUTOFILL',
  'GET_FILL_CREDENTIAL_FOR_PAGE',
  'OPEN_EXTENSION_POPUP',
]);

function isTrustedExtensionPage(sender: chrome.runtime.MessageSender): boolean {
  const extBase = chrome.runtime.getURL('');
  return (
    sender.id === chrome.runtime.id &&
    !sender.tab &&
    typeof sender.url === 'string' &&
    sender.url.startsWith(extBase)
  );
}

function getTopFrameSenderUrl(sender: chrome.runtime.MessageSender): string | null {
  if (sender.id !== chrome.runtime.id) return null;
  if (!sender.tab || sender.frameId !== 0) return null;
  const tabUrl = sender.tab.url;
  if (!tabUrl || (!tabUrl.startsWith('https://') && !tabUrl.startsWith('http://'))) {
    return null;
  }
  return tabUrl;
}

async function handleRequest(
  req: RuntimeRequest,
  sender: chrome.runtime.MessageSender,
): Promise<RuntimeResponse<unknown>> {
  const trustedExt = isTrustedExtensionPage(sender);
  if (!trustedExt) {
    if (!CONTENT_SCRIPT_ALLOWED_ACTIONS.has(req.type)) {
      return { ok: false, error: 'unauthorized_sender' };
    }
    if (!getTopFrameSenderUrl(sender)) {
      return { ok: false, error: 'unsafe_frame' };
    }
  }

  switch (req.type) {
    case 'GET_STATE': {
      await checkAndApplyRemoteRevocation(false);
      await runLinkedVaultSync(false);
      return { ok: true, data: await buildSnapshot() };
    }

    case 'CREATE_VAULT': {
      const sodium = await getSodium();
      const salt = sodium.randombytes_buf(SALT_BYTES);
      const kdf = {
        alg: 'argon2id' as const,
        salt: toBase64(sodium, salt),
        mem: DEFAULT_KDF_MEM_KIB,
        iter: DEFAULT_KDF_ITER,
        par: DEFAULT_KDF_PAR,
      };
      const kek = deriveKek(sodium, req.masterPassword, kdf);
      let vk: Uint8Array | null = null;
      const recoveryRaw = sodium.randombytes_buf(KEY_BYTES);
      try {
        vk = sodium.randombytes_buf(KEY_BYTES);
        const wrappedByPassword = wrapVaultKeyWithPassword(sodium, vk, kek);
        const wrappedByRecovery = wrapVaultKeyWithRecoveryKey(
          sodium,
          vk,
          recoveryRaw,
        );
        const recoveryKeyFormatted = encodeRecoveryKey(recoveryRaw);

        const envelope: VaultEnvelope = {
          v: VAULT_VERSION,
          kdf,
          wrappedByPassword,
          wrappedByRecovery,
          items: [],
        };
        await writeLocalEnvelope(envelope);
        await writeLinkedDeviceId(null);
        await writeSyncRoomId(null);
        await chrome.storage.local.remove(LOCAL_SEALED_QUEUE_KEY);
        await chrome.storage.session.remove(SESSION_AUTO_SAVE_QUEUE_KEY);
        zeroBytes(inMemoryVk);
        inMemoryVk = vk;
        vk = null;
        inMemoryItems = [];
        await chrome.storage.session.set({
          [SESSION_VK_KEY]: toBase64(sodium, inMemoryVk),
        });
        await ensureSealPublicKeyStored(sodium, inMemoryVk);
        await scheduleAutoLock();

        return {
          ok: true,
          data: {
            recoveryKey: recoveryKeyFormatted,
            snapshot: await buildSnapshot(),
          },
        };
      } finally {
        zeroBytes(vk);
        zeroBytes(kek);
        zeroBytes(recoveryRaw);
      }
    }

    case 'UNLOCK_PASSWORD': {
      if (await checkAndApplyRemoteRevocation(true)) {
        return { ok: false, error: 'device_revoked' };
      }
      const sodium = await getSodium();
      const envelope = await readLocalEnvelope();
      if (!envelope) return { ok: false, error: 'no_vault' };
      const kek = deriveKek(sodium, req.masterPassword, envelope.kdf);
      let vk: Uint8Array | null = null;
      try {
        vk = unwrapVaultKeyWithPassword(
          sodium,
          envelope.wrappedByPassword,
          kek,
          envelope.v,
        );
        const decrypted = await decryptAllActive(sodium, envelope, vk);
        zeroBytes(inMemoryVk);
        inMemoryVk = vk;
        vk = null;
        inMemoryItems = decrypted;
        await chrome.storage.session.set({
          [SESSION_VK_KEY]: toBase64(sodium, inMemoryVk),
        });
        await ensureSealPublicKeyStored(sodium, inMemoryVk);
        await flushSealedPendingLogins(sodium, inMemoryVk);
        await scheduleAutoLock();
        void runCloudSync();
        void runLinkedVaultSync(true);
        return { ok: true, data: await buildSnapshot() };
      } catch {
        zeroBytes(vk);
        return { ok: false, error: 'wrong_password' };
      } finally {
        zeroBytes(kek);
      }
    }

    case 'LOCK_VAULT': {
      await lockVault();
      return { ok: true, data: await buildSnapshot() };
    }

    case 'SAVE_LOGIN': {
      const sodium = await getSodium();
      if (!(await ensureUnlockedFromSession()) || !inMemoryVk) {
        return { ok: false, error: 'locked' };
      }
      const ok = await upsertLoginIntoUnlockedVault(sodium, inMemoryVk, {
        title: req.title,
        username: req.username,
        password: req.password,
        url: req.url,
        notes: req.notes,
        itemId: req.itemId,
      });
      if (!ok) return { ok: false, error: 'no_vault' };

      await chrome.storage.session.remove(SESSION_PENDING_SAVE_KEY);
      await chrome.action.setBadgeText({ text: '' });
      await scheduleAutoLock();
      void runCloudSync();
      void runLinkedVaultSync(true);

      return { ok: true, data: await buildSnapshot() };
    }

    case 'QUICK_SAVE_LOGIN': {
      const sodium = await getSodium();
      if ((await ensureUnlockedFromSession()) && inMemoryVk) {
        const ok = await upsertLoginIntoUnlockedVault(sodium, inMemoryVk, {
          title: req.title,
          username: req.username,
          password: req.password,
          url: req.url,
        });
        if (ok) {
          await chrome.storage.session.remove(SESSION_PENDING_SAVE_KEY);
          await chrome.action.setBadgeText({ text: '' });
          await scheduleAutoLock();
          void runCloudSync();
          void runLinkedVaultSync(true);
          return {
            ok: true,
            data: { sealed: false, snapshot: await buildSnapshot() },
          };
        }
      }

      const pubKey = await readSealPublicKey();
      if (pubKey) {
        const sealed = sealPendingLoginJson(
          sodium,
          JSON.stringify({
            title: req.title,
            username: req.username,
            password: req.password,
            url: req.url,
          }),
          pubKey,
        );
        const queue = await readSealedQueue();
        queue.push(sealed);
        await chrome.storage.local.set({ [LOCAL_SEALED_QUEUE_KEY]: queue });
        await chrome.storage.session.remove(SESSION_PENDING_SAVE_KEY);
        await chrome.action.setBadgeText({ text: '' });
        return {
          ok: true,
          data: { sealed: true, snapshot: await buildSnapshot() },
        };
      }

      // Vault not unlocked once yet (no seal pubkey on disk yet): queue safely in
      // RAM-only chrome.storage.session so save NEVER fails with an error and
      // auto-merges into the encrypted vault the instant the user unlocks!
      const sessRes = await chrome.storage.session.get(SESSION_AUTO_SAVE_QUEUE_KEY);
      const sessQueue = Array.isArray(sessRes[SESSION_AUTO_SAVE_QUEUE_KEY])
        ? [...(sessRes[SESSION_AUTO_SAVE_QUEUE_KEY] as unknown[])]
        : [];
      sessQueue.push({
        title: req.title,
        username: req.username,
        password: req.password,
        url: req.url,
      });
      await chrome.storage.session.set({
        [SESSION_AUTO_SAVE_QUEUE_KEY]: sessQueue,
      });
      await chrome.storage.session.remove(SESSION_PENDING_SAVE_KEY);
      await chrome.action.setBadgeBackgroundColor({ color: '#2DD4BF' });
      await chrome.action.setBadgeText({ text: String(sessQueue.length) });
      return {
        ok: true,
        data: {
          sealed: true,
          queuedInSession: true,
          snapshot: await buildSnapshot(),
        },
      };
    }

    case 'GET_PENDING_SAVE': {
      const senderUrl = getTopFrameSenderUrl(sender);
      if (!senderUrl) return { ok: true, data: null };
      let senderOrigin = '';
      try {
        senderOrigin = new URL(senderUrl).origin;
      } catch {
        return { ok: true, data: null };
      }
      const sessRes = await chrome.storage.session.get(SESSION_PENDING_SAVE_KEY);
      const pending = sessRes[SESSION_PENDING_SAVE_KEY] as
        | PendingSaveCandidate
        | undefined;
      if (!pending || Date.now() - pending.capturedAt > 45_000) {
        return { ok: true, data: null };
      }
      // Strict exact origin match + NEVER return raw password to content script!
      if (pending.origin === senderOrigin) {
        return {
          ok: true,
          data: {
            origin: pending.origin,
            hostname: pending.hostname,
            url: pending.url,
            username: pending.username,
          },
        };
      }
      return { ok: true, data: null };
    }

    case 'CONFIRM_PENDING_SAVE': {
      const senderUrl = getTopFrameSenderUrl(sender);
      if (!senderUrl) return { ok: false, error: 'unsafe_frame' };
      let senderOrigin = '';
      try {
        senderOrigin = new URL(senderUrl).origin;
      } catch {
        return { ok: false, error: 'unsafe_frame' };
      }
      const sessRes = await chrome.storage.session.get(SESSION_PENDING_SAVE_KEY);
      const pending = sessRes[SESSION_PENDING_SAVE_KEY] as
        | PendingSaveCandidate
        | undefined;
      if (!pending || pending.origin !== senderOrigin || !pending.password) {
        return { ok: false, error: 'no_pending_save' };
      }
      return handleRequest(
        {
          type: 'QUICK_SAVE_LOGIN',
          title: req.title.trim() || pending.hostname,
          username: req.username.trim(),
          password: pending.password,
          url: pending.url,
        },
        sender,
      );
    }

    case 'OPEN_EXTENSION_POPUP': {
      try {
        await chrome.action.openPopup();
      } catch {
        await chrome.action.setBadgeBackgroundColor({ color: '#F2B134' });
        await chrome.action.setBadgeText({ text: '🔒' });
      }
      return { ok: true };
    }

    case 'GET_PAGE_AUTOFILL': {
      const senderUrl = getTopFrameSenderUrl(sender);
      if (!senderUrl) return { ok: false, error: 'unsafe_frame' };
      const envelope = await readLocalEnvelope();
      const settings = await readSettings();
      const unlocked = await ensureUnlockedFromSession();
      const matches = unlocked
        ? findMatchingLoginsForUrl(inMemoryItems, senderUrl).map((i) => ({
            id: i.id,
            title: i.title,
            username: i.login?.username ?? '',
          }))
        : [];
      const data: PageAutofillStatus = {
        hasVault: envelope !== null,
        unlocked,
        locale: settings.locale,
        matches,
      };
      return { ok: true, data };
    }

    case 'GET_FILL_CREDENTIAL_FOR_PAGE': {
      const senderUrl = getTopFrameSenderUrl(sender);
      if (!senderUrl) return { ok: false, error: 'unsafe_frame' };
      if (!(await ensureUnlockedFromSession())) {
        return { ok: false, error: 'locked' };
      }
      const item = inMemoryItems.find((i) => i.id === req.itemId);
      if (!item?.login) return { ok: false, error: 'not_found' };
      const verified = findMatchingLoginsForUrl([item], senderUrl);
      if (verified.length === 0) {
        return { ok: false, error: 'domain_mismatch' };
      }
      await scheduleAutoLock();
      return {
        ok: true,
        data: {
          username: item.login.username,
          password: item.login.password,
        },
      };
    }

    case 'DELETE_ITEM': {
      const sodium = await getSodium();
      if (!(await ensureUnlockedFromSession()) || !inMemoryVk) {
        return { ok: false, error: 'locked' };
      }
      const envelope = await readLocalEnvelope();
      if (!envelope) return { ok: false, error: 'no_vault' };

      const idx = envelope.items.findIndex((e) => e.id === req.itemId);
      if (idx < 0) return { ok: true, data: await buildSnapshot() };

      const nowSec = Math.floor(Date.now() / 1000);
      const nextRev = envelope.items[idx].rev + 1;
      const blob = encryptItemJson(
        sodium,
        '{"deleted":true}',
        inMemoryVk,
        req.itemId,
        nextRev,
        envelope.v,
      );
      const nextItems = [...envelope.items];
      nextItems[idx] = {
        id: req.itemId,
        rev: nextRev,
        updatedAt: nowSec,
        deleted: true,
        nonce: blob.nonce,
        ct: blob.ct,
      };
      const nextEnvelope: VaultEnvelope = { ...envelope, items: nextItems };
      await writeLocalEnvelope(nextEnvelope);
      inMemoryItems = await decryptAllActive(sodium, nextEnvelope, inMemoryVk);
      await scheduleAutoLock();
      void runCloudSync();
      void runLinkedVaultSync(true);
      return { ok: true, data: await buildSnapshot() };
    }

    case 'FILL_IN_ACTIVE_TAB': {
      if (!(await ensureUnlockedFromSession())) {
        return { ok: false, error: 'locked' };
      }
      const item = inMemoryItems.find((i) => i.id === req.itemId);
      if (!item?.login) return { ok: false, error: 'not_found' };

      // Defense-in-depth: re-verify exact registrable domain before sending credentials!
      const verified = findMatchingLoginsForUrl([item], req.tabUrl);
      if (verified.length === 0) {
        return { ok: false, error: 'domain_mismatch' };
      }
      const expectedDomain = registrableDomain(req.tabUrl);
      if (!expectedDomain) return { ok: false, error: 'domain_mismatch' };

      const fillMsg: ContentFillMessage = {
        type: 'TALACHABI_FILL_FORM',
        expectedDomain,
        username: item.login.username,
        password: item.login.password,
      };

      // Strictly target top frame (frameId: 0) — NEVER send credentials to cross-origin iframes!
      try {
        await chrome.tabs.sendMessage(req.tabId, fillMsg, { frameId: 0 });
        await scheduleAutoLock();
        return { ok: true };
      } catch {
        return { ok: false, error: 'tab_unreachable' };
      }
    }

    case 'SIGN_IN_GOOGLE': {
      const token = await getGoogleToken(true);
      if (!token) return { ok: false, error: 'auth_cancelled' };
      const email = (await fetchGoogleProfileEmail(token)) ?? 'Google Drive';

      await writeSyncMeta({
        signedIn: true,
        accountEmail: email,
        lastSyncedAt: null,
      });

      const localEnvelope = await readLocalEnvelope();
      if (!localEnvelope) {
        // New-device restore directly from Google Drive appDataFolder!
        const client = new GoogleDriveAppDataClient(() => getGoogleToken(false));
        const remote = await client.downloadVault();
        if (remote) {
          await writeLocalEnvelope(remote.envelope);
          currentSyncState = 'synced';
        }
      } else if (await ensureUnlockedFromSession()) {
        await runCloudSync();
      }
      return { ok: true, data: await buildSnapshot() };
    }

    case 'SYNC_NOW': {
      await runCloudSync(false, true);
      await runLinkedVaultSync(true);
      return { ok: true, data: await buildSnapshot() };
    }

    case 'SIGN_OUT_GOOGLE': {
      const token = await getGoogleToken(false);
      if (token) {
        await new Promise<void>((resolve) =>
          chrome.identity.removeCachedAuthToken({ token }, () => resolve()),
        );
      }
      await chrome.storage.session.remove(SESSION_WEB_AUTH_TOKEN_KEY);
      await writeSyncMeta({
        signedIn: false,
        accountEmail: null,
        lastSyncedAt: null,
      });
      currentSyncState = 'localOnly';
      return { ok: true, data: await buildSnapshot() };
    }

    case 'SET_OAUTH_CLIENT_ID': {
      const clean = req.clientId.trim();
      if (clean) {
        await chrome.storage.local.set({ [LOCAL_OAUTH_CLIENT_ID_KEY]: clean });
      } else {
        await chrome.storage.local.remove(LOCAL_OAUTH_CLIENT_ID_KEY);
      }
      return { ok: true, data: await buildSnapshot() };
    }

    case 'EXPORT_ENCRYPTED_VAULT': {
      const envelope = await readLocalEnvelope();
      if (!envelope) return { ok: false, error: 'no_vault' };
      return { ok: true, data: JSON.stringify(envelope) };
    }

    case 'IMPORT_ENCRYPTED_VAULT': {
      try {
        const parsed = JSON.parse(req.envelopeJson) as VaultEnvelope;
        if (
          parsed.v !== 1 ||
          !parsed.kdf ||
          !parsed.wrappedByPassword ||
          !parsed.wrappedByRecovery ||
          !Array.isArray(parsed.items)
        ) {
          return { ok: false, error: 'invalid_vault_json' };
        }
        await lockVault();
        await writeLocalEnvelope(parsed);
        await writeLinkedDeviceId(null);
        await writeSyncRoomId(null);
        await chrome.storage.local.remove([
          LOCAL_SEAL_PUBKEY_KEY,
          LOCAL_SEALED_QUEUE_KEY,
        ]);
        await chrome.storage.session.remove(SESSION_AUTO_SAVE_QUEUE_KEY);
        return { ok: true, data: await buildSnapshot() };
      } catch {
        return { ok: false, error: 'invalid_vault_json' };
      }
    }

    case 'GET_QR_PAIRING_SESSION': {
      const session = await getOrCreateExtensionQrSession(
        Boolean(req.forceRefresh),
      );
      const qrUri = session.qrUri;
      const expiresAtMs = session.expiresAtMs;
      disposeQrPairingSession(session);
      return { ok: true, data: { qrUri, expiresAtMs } };
    }

    case 'POLL_QR_PAIRING_SESSION': {
      const sodium = await getSodium();
      const session = await getOrCreateExtensionQrSession(false);
      try {
        const result = await pollQrPairingOnce(sodium, session);
        if (!result) {
          return {
            ok: true,
            data: {
              paired: false,
              qrUri: session.qrUri,
              expiresAtMs: session.expiresAtMs,
            },
          };
        }
        await writeLocalEnvelope(result.envelope);
        zeroBytes(inMemoryVk);
        zeroBytes(result.vaultKey);
        inMemoryVk = null;
        inMemoryItems = [];
        await chrome.storage.session.remove([
          SESSION_VK_KEY,
          SESSION_QR_PAIRING_KEY,
          SESSION_AUTO_SAVE_QUEUE_KEY,
        ]);
        await chrome.storage.local.remove([
          LOCAL_SEAL_PUBKEY_KEY,
          LOCAL_SEALED_QUEUE_KEY,
        ]);
        await writeLinkedDeviceId(result.deviceId);
        await writeSyncRoomId(result.syncRoomId);
        currentSyncErrorCode = null;
        if (result.accountEmail) {
          const prevMeta = await readSyncMeta();
          await writeSyncMeta({
            signedIn:
              prevMeta.signedIn &&
              prevMeta.accountEmail === result.accountEmail,
            accountEmail: result.accountEmail,
            lastSyncedAt: prevMeta.lastSyncedAt,
          });
        }
        await chrome.alarms.clear(AUTOLOCK_ALARM);
        void chrome.runtime.sendMessage({ type: 'TALACHABI_STATE_CHANGED' }).catch(() => {});
        return {
          ok: true,
          data: { paired: true, snapshot: await buildSnapshot() },
        };
      } catch (err) {
        return {
          ok: false,
          error: err instanceof Error ? err.message : 'qr_poll_failed',
        };
      } finally {
        disposeQrPairingSession(session);
      }
    }

    case 'UPDATE_SETTINGS': {
      const current = await readSettings();
      const next = { ...current, ...req.patch };
      await chrome.storage.local.set({ [LOCAL_SETTINGS_KEY]: next });
      if (await ensureUnlockedFromSession()) {
        await scheduleAutoLock();
      }
      return { ok: true, data: await buildSnapshot() };
    }

    case 'CAPTURE_SAVE_CANDIDATE': {
      if (!req.password) return { ok: true };
      const senderUrl = getTopFrameSenderUrl(sender);
      let safeOrigin = req.origin;
      if (senderUrl) {
        try {
          safeOrigin = new URL(senderUrl).origin;
        } catch {
          return { ok: false, error: 'unsafe_frame' };
        }
      }
      const candidate: PendingSaveCandidate = {
        origin: safeOrigin,
        hostname: req.hostname,
        url: safeOrigin,
        username: req.username,
        password: req.password,
        capturedAt: Date.now(),
      };
      await chrome.storage.session.set({
        [SESSION_PENDING_SAVE_KEY]: candidate,
      });
      await chrome.action.setBadgeBackgroundColor({ color: '#F2B134' });
      await chrome.action.setBadgeText({ text: '1' });
      return { ok: true };
    }

    case 'DISMISS_PENDING_SAVE': {
      await chrome.storage.session.remove(SESSION_PENDING_SAVE_KEY);
      await chrome.action.setBadgeText({ text: '' });
      return { ok: true, data: await buildSnapshot() };
    }
  }
}

void configureSessionStorageSecurity();

chrome.alarms.onAlarm.addListener((alarm) => {
  if (alarm.name === AUTOLOCK_ALARM) {
    void lockVault();
  } else if (alarm.name === REVOCATION_CHECK_ALARM) {
    void checkAndApplyRemoteRevocation(true).then((revoked) => {
      if (!revoked) void runLinkedVaultSync(true);
    });
  }
});

chrome.runtime.onMessage.addListener(
  (message: RuntimeRequest, sender, sendResponse) => {
    void handleRequest(message, sender)
      .then((res) => sendResponse(res))
      .catch(() => sendResponse({ ok: false, error: 'internal_error' }));
    return true;
  },
);
