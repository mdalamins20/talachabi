import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import {
  DEFAULT_KDF_ITER,
  DEFAULT_KDF_MEM_KIB,
  DEFAULT_KDF_PAR,
  KEY_BYTES,
  SALT_BYTES,
  VAULT_VERSION,
  decodeRecoveryKey,
  decryptItemJson,
  deriveKek,
  encodeRecoveryKey,
  encryptItemJson,
  generatePassphrase,
  generatePassword,
  getSodium,
  toBase64,
  unwrapVaultKeyWithPassword,
  unwrapVaultKeyWithRecoveryKey,
  wrapVaultKeyWithPassword,
  wrapVaultKeyWithRecoveryKey,
  zeroBytes,
  type PassphraseGenOptions,
  type PasswordGenOptions,
  type SodiumSumoInstance,
} from '../crypto/coreCrypto';
import { DriveSyncError, GoogleDriveAppDataClient } from '../sync/driveClient';
import { syncVaultWithDrive } from '../sync/syncEngine';
import { checkDeviceRevoked, syncLinkedVaultRoom } from '../sync/qrPairing';
import { QrLoginBox } from '../shared/QrLoginBox';
import { evaluatePasswordStrength } from '../vault/strength';
import type {
  EncryptedVaultItem,
  SyncState,
  VaultEnvelope,
  VaultItem,
} from '../vault/types';

declare global {
  interface Window {
    google?: {
      accounts?: {
        oauth2?: {
          initTokenClient: (config: {
            client_id: string;
            scope: string;
            hint?: string;
            callback: (resp: {
              access_token?: string;
              expires_in?: number;
              error?: string;
            }) => void;
          }) => { requestAccessToken: (opts?: { prompt?: string }) => void };
        };
      };
    };
  }
}

const STORAGE_ENVELOPE_KEY = 'talachabi_web_encrypted_vault_v1';
const STORAGE_THEME_KEY = 'talachabi_web_theme';
const STORAGE_LANG_KEY = 'talachabi_web_lang';
const STORAGE_EMAIL_KEY = 'talachabi_web_account_email';
const STORAGE_AUTOLOCK_KEY = 'talachabi_web_autolock_min';
const STORAGE_BUILD_KEY = 'talachabi_web_seen_build';
const STORAGE_LINKED_DEVICE_ID_KEY = 'talachabi_web_linked_device_id';
const STORAGE_SYNC_ROOM_ID_KEY = 'talachabi_web_sync_room_id';

const WEB_OAUTH_CLIENT_ID = (
  import.meta.env.VITE_GOOGLE_OAUTH_CLIENT_ID ?? ''
).trim();
const REPO = 'mdalamins20/talachabi';

type NavTab = 'vault' | 'generator' | 'health' | 'settings';
type FilterKind = 'all' | 'login' | 'card' | 'note' | 'favorites';

function readStoredEnvelope(): VaultEnvelope | null {
  try {
    const raw = localStorage.getItem(STORAGE_ENVELOPE_KEY);
    if (!raw) return null;
    const parsed = JSON.parse(raw) as VaultEnvelope;
    if (parsed.v === 1 && parsed.kdf && Array.isArray(parsed.items)) {
      return parsed;
    }
  } catch {
    // Ignore malformed local storage
  }
  return null;
}

function writeStoredEnvelope(env: VaultEnvelope): void {
  localStorage.setItem(STORAGE_ENVELOPE_KEY, JSON.stringify(env));
}

async function decryptActiveItems(
  sodium: SodiumSumoInstance,
  envelope: VaultEnvelope,
  vk: Uint8Array,
): Promise<VaultItem[]> {
  const out: VaultItem[] = [];
  for (const enc of envelope.items) {
    if (enc.deleted) continue;
    const raw = decryptItemJson(
      sodium,
      { nonce: enc.nonce, ct: enc.ct },
      vk,
      enc.id,
      enc.rev,
      envelope.v,
    );
    const parsed = JSON.parse(raw) as Omit<VaultItem, 'rev' | 'deleted'>;
    out.push({
      ...parsed,
      tags: parsed.tags ?? [],
      customFields: parsed.customFields ?? [],
      passwordHistory: parsed.passwordHistory ?? [],
      rev: enc.rev,
      deleted: false,
    });
  }
  out.sort((a, b) => a.title.toLowerCase().localeCompare(b.title.toLowerCase()));
  return out;
}

export function WebVaultApp() {
  const [locale, setLocale] = useState<'en' | 'bn'>(
    () => (localStorage.getItem(STORAGE_LANG_KEY) === 'bn' ? 'bn' : 'en'),
  );
  const [theme, setTheme] = useState<'dark' | 'light'>(
    () => (localStorage.getItem(STORAGE_THEME_KEY) === 'light' ? 'light' : 'dark'),
  );
  const isBn = locale === 'bn';

  const [envelope, setEnvelope] = useState<VaultEnvelope | null>(() =>
    readStoredEnvelope(),
  );
  // Strict zero-knowledge: Vault Key (VK) lives ONLY in React ref RAM, never in localStorage!
  const vkRef = useRef<Uint8Array | null>(null);
  const tokenRef = useRef<{ token: string; expiresAt: number } | null>(null);

  const [unlocked, setUnlocked] = useState(false);
  const [items, setItems] = useState<VaultItem[]>([]);
  const [tab, setTab] = useState<NavTab>('vault');
  const [filter, setFilter] = useState<FilterKind>('all');
  const [search, setSearch] = useState('');
  const [revealedIds, setRevealedIds] = useState<Record<string, boolean>>({});
  const [toast, setToast] = useState<string | null>(null);
  const [updateAvailableVer, setUpdateAvailableVer] = useState<string | null>(
    null,
  );

  // Auth / Setup state
  const [masterPw, setMasterPw] = useState('');
  const [confirmPw, setConfirmPw] = useState('');
  const [recoveryInput, setRecoveryInput] = useState('');
  const [showRecoveryUnlock, setShowRecoveryUnlock] = useState(false);
  const [showCreateForm, setShowCreateForm] = useState(false);
  const [showQrOnLocked, setShowQrOnLocked] = useState(false);
  const [oneTimeRecovery, setOneTimeRecovery] = useState<string | null>(null);
  const [recoverySaved, setRecoverySaved] = useState(false);
  const [authError, setAuthError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  // Sync state
  const [accountEmail, setAccountEmail] = useState<string | null>(() =>
    localStorage.getItem(STORAGE_EMAIL_KEY),
  );
  const [syncState, setSyncState] = useState<SyncState>(() =>
    localStorage.getItem(STORAGE_EMAIL_KEY) ? 'synced' : 'localOnly',
  );
  const [autoLockMin, setAutoLockMin] = useState<number>(() =>
    Number(localStorage.getItem(STORAGE_AUTOLOCK_KEY) || '5'),
  );

  // Add / Edit login form
  const [editingItemId, setEditingItemId] = useState<string | null>(null);
  const [showEditor, setShowEditor] = useState(false);
  const [formTitle, setFormTitle] = useState('');
  const [formUser, setFormUser] = useState('');
  const [formPassword, setFormPassword] = useState('');
  const [formUrl, setFormUrl] = useState('');
  const [formNotes, setFormNotes] = useState('');

  // Generator state
  const [genMode, setGenMode] = useState<'password' | 'passphrase'>('password');
  const [pwOpts, setPwOpts] = useState<PasswordGenOptions>({
    length: 20,
    uppercase: true,
    lowercase: true,
    digits: true,
    symbols: true,
    avoidAmbiguous: false,
  });
  const [phraseOpts, setPhraseOpts] = useState<PassphraseGenOptions>({
    wordCount: 5,
    separator: '-',
    capitalize: true,
    includeNumber: true,
  });
  const [generated, setGenerated] = useState('');

  const toastTimerRef = useRef<number | null>(null);
  const showToast = useCallback((msg: string) => {
    setToast(msg);
    if (toastTimerRef.current !== null) {
      window.clearTimeout(toastTimerRef.current);
    }
    toastTimerRef.current = window.setTimeout(() => {
      setToast(null);
      toastTimerRef.current = null;
    }, 2600);
  }, []);

  useEffect(() => {
    document.documentElement.setAttribute('data-theme', theme);
    localStorage.setItem(STORAGE_THEME_KEY, theme);
  }, [theme]);

  useEffect(() => {
    document.documentElement.setAttribute('lang', locale);
    localStorage.setItem(STORAGE_LANG_KEY, locale);
  }, [locale]);

  // Live Web Auto-Update check against GitHub Raw + jsDelivr version.json
  useEffect(() => {
    let active = true;
    const checkWebUpdate = async () => {
      const ts = Date.now();
      const urls = [
        `https://raw.githubusercontent.com/${REPO}/main/version.json?t=${ts}`,
        `https://cdn.jsdelivr.net/gh/${REPO}@main/version.json?t=${ts}`,
      ];
      for (const u of urls) {
        try {
          const res = await fetch(u, { cache: 'no-store' });
          if (!res.ok) continue;
          const data = (await res.json()) as {
            latest_version?: string;
            latest_version_code?: number;
          };
          if (!active || !data.latest_version_code) return;
          const prev = Number(localStorage.getItem(STORAGE_BUILD_KEY) || '0');
          if (prev > 0 && data.latest_version_code > prev) {
            setUpdateAvailableVer(
              `v${data.latest_version} (Build ${data.latest_version_code})`,
            );
          } else {
            localStorage.setItem(
              STORAGE_BUILD_KEY,
              String(data.latest_version_code),
            );
          }
          return;
        } catch {
          // Try next endpoint
        }
      }
    };
    void checkWebUpdate();
    const id = window.setInterval(() => void checkWebUpdate(), 10 * 60 * 1000);
    return () => {
      active = false;
      window.clearInterval(id);
    };
  }, []);

  // Lock vault and wipe VK from RAM
  const lockVault = useCallback(() => {
    zeroBytes(vkRef.current);
    vkRef.current = null;
    setUnlocked(false);
    setItems([]);
    setRevealedIds({});
    setShowEditor(false);
  }, []);

  // Idle Auto-Lock timer
  useEffect(() => {
    if (!unlocked || autoLockMin <= 0) return;
    let timer = window.setTimeout(lockVault, autoLockMin * 60 * 1000);
    const reset = () => {
      window.clearTimeout(timer);
      timer = window.setTimeout(lockVault, autoLockMin * 60 * 1000);
    };
    window.addEventListener('pointerdown', reset);
    window.addEventListener('keydown', reset);
    return () => {
      window.clearTimeout(timer);
      window.removeEventListener('pointerdown', reset);
      window.removeEventListener('keydown', reset);
    };
  }, [unlocked, autoLockMin, lockVault]);

  // CSPRNG generator refresh
  const regenerate = useCallback(async () => {
    const sodium = await getSodium();
    setGenerated(
      genMode === 'password'
        ? generatePassword(sodium, pwOpts)
        : generatePassphrase(sodium, phraseOpts),
    );
  }, [genMode, pwOpts, phraseOpts]);

  useEffect(() => {
    void regenerate();
  }, [regenerate]);

  const copySecret = async (text: string) => {
    await navigator.clipboard.writeText(text);
    showToast(
      isBn
        ? 'কপি হয়েছে (৩০ সেকেন্ড পর ক্লিয়ার হবে)'
        : 'Copied (auto-clears in 30s)',
    );
    window.setTimeout(() => {
      void navigator.clipboard.writeText('').catch(() => undefined);
    }, 30_000);
  };

  // Google Identity Services OAuth token requester
  const requestGoogleToken = useCallback(
    async (interactive: boolean): Promise<string | null> => {
      if (
        tokenRef.current &&
        Date.now() < tokenRef.current.expiresAt - 60_000
      ) {
        return tokenRef.current.token;
      }
      if (!interactive) return null;
      if (!WEB_OAUTH_CLIENT_ID || !window.google?.accounts?.oauth2) {
        return null;
      }
      return new Promise((resolve) => {
        const client = window.google!.accounts!.oauth2!.initTokenClient({
          client_id: WEB_OAUTH_CLIENT_ID,
          scope: 'https://www.googleapis.com/auth/drive.appdata email',
          hint: accountEmail ?? undefined,
          callback: (resp) => {
            if (resp.access_token) {
              tokenRef.current = {
                token: resp.access_token,
                expiresAt: Date.now() + (resp.expires_in ?? 3600) * 1000,
              };
              resolve(resp.access_token);
            } else {
              resolve(null);
            }
          },
        });
        client.requestAccessToken({ prompt: 'select_account' });
      });
    },
    [accountEmail],
  );

  const runSync = useCallback(
    async (interactive = false, currentEnv?: VaultEnvelope | null) => {
      const env = currentEnv ?? envelope;
      const vk = vkRef.current;
      if (!env || !vk) return;
      const token = await requestGoogleToken(interactive);
      if (!token) {
        if (interactive) {
          showToast(
            isBn
              ? 'Google সাইন-ইন সম্পন্ন করা যায়নি।'
              : 'Google Sign-In was cancelled or blocked.',
          );
        }
        return;
      }
      setSyncState('syncing');
      try {
        const sodium = await getSodium();
        const client = new GoogleDriveAppDataClient(async () => token);
        const outcome = await syncVaultWithDrive({
          client,
          localEnvelope: env,
          sodium,
          vaultKey: vk,
        });
        if (outcome.localChanged) {
          writeStoredEnvelope(outcome.mergedEnvelope);
          setEnvelope(outcome.mergedEnvelope);
          setItems(await decryptActiveItems(sodium, outcome.mergedEnvelope, vk));
        }
        setSyncState('synced');
        showToast(isBn ? 'Google Drive সিংক সম্পন্ন!' : 'Synced with Google Drive!');
      } catch (err) {
        if (err instanceof DriveSyncError && err.code === 'offline') {
          setSyncState('offline');
        } else {
          setSyncState('error');
        }
      }
    },
    [envelope, isBn, requestGoogleToken, showToast],
  );

  const handleGoogleSignIn = async () => {
    const token = await requestGoogleToken(true);
    if (!token) {
      showToast(
        isBn
          ? 'Google সাইন-ইন পপআপ চালু করা যায়নি।'
          : 'Could not complete Google Sign-In.',
      );
      return;
    }
    try {
      const infoRes = await fetch(
        'https://www.googleapis.com/oauth2/v3/userinfo',
        { headers: { Authorization: `Bearer ${token}` } },
      );
      if (infoRes.ok) {
        const info = (await infoRes.json()) as { email?: string };
        if (info.email) {
          localStorage.setItem(STORAGE_EMAIL_KEY, info.email);
          setAccountEmail(info.email);
        }
      }
    } catch {
      // Ignore profile fetch failures
    }

    // If no local vault exists yet, restore encrypted vault directly from Google Drive!
    if (!envelope) {
      try {
        const client = new GoogleDriveAppDataClient(async () => token);
        const remote = await client.downloadVault();
        if (remote) {
          writeStoredEnvelope(remote.envelope);
          localStorage.removeItem(STORAGE_LINKED_DEVICE_ID_KEY);
          localStorage.removeItem(STORAGE_SYNC_ROOM_ID_KEY);
          setEnvelope(remote.envelope);
          setSyncState('synced');
          showToast(
            isBn
              ? 'Drive ভল্ট পাওয়া গেছে! আনলক করতে মাস্টার পাসওয়ার্ড দিন।'
              : 'Cloud vault found! Enter your master password to unlock.',
          );
          return;
        }
      } catch {
        // Proceed to create vault if none exists on Drive
      }
    } else if (unlocked) {
      await runSync(false, envelope);
    }
  };

  const handleCreateVault = async () => {
    setAuthError(null);
    if (masterPw.length < 10) {
      setAuthError(
        isBn
          ? 'মাস্টার পাসওয়ার্ড কমপক্ষে ১০ অক্ষরের হতে হবে।'
          : 'Master password must be at least 10 characters.',
      );
      return;
    }
    if (masterPw !== confirmPw) {
      setAuthError(
        isBn ? 'পাসওয়ার্ড দুটি মেলেনি।' : 'Passwords do not match.',
      );
      return;
    }
    setBusy(true);
    try {
      const sodium = await getSodium();
      const salt = sodium.randombytes_buf(SALT_BYTES);
      const kdf = {
        alg: 'argon2id' as const,
        salt: toBase64(sodium, salt),
        mem: DEFAULT_KDF_MEM_KIB,
        iter: DEFAULT_KDF_ITER,
        par: DEFAULT_KDF_PAR,
      };
      const kek = deriveKek(sodium, masterPw, kdf);
      let vk: Uint8Array | null = null;
      const recoveryRaw = sodium.randombytes_buf(KEY_BYTES);
      try {
        vk = sodium.randombytes_buf(KEY_BYTES);
        const nextEnv: VaultEnvelope = {
          v: VAULT_VERSION,
          kdf,
          wrappedByPassword: wrapVaultKeyWithPassword(sodium, vk, kek),
          wrappedByRecovery: wrapVaultKeyWithRecoveryKey(sodium, vk, recoveryRaw),
          items: [],
        };
        writeStoredEnvelope(nextEnv);
        localStorage.removeItem(STORAGE_LINKED_DEVICE_ID_KEY);
        localStorage.removeItem(STORAGE_SYNC_ROOM_ID_KEY);
        zeroBytes(vkRef.current);
        vkRef.current = vk;
        vk = null;
        setEnvelope(nextEnv);
        setItems([]);
        setUnlocked(true);
        setOneTimeRecovery(encodeRecoveryKey(recoveryRaw));
        setMasterPw('');
        setConfirmPw('');
      } finally {
        zeroBytes(vk);
        zeroBytes(kek);
        zeroBytes(recoveryRaw);
      }
    } finally {
      setBusy(false);
    }
  };

  const handleUnlock = async () => {
    if (!envelope || !masterPw) return;
    setAuthError(null);
    setBusy(true);
    try {
      const devId = localStorage.getItem(STORAGE_LINKED_DEVICE_ID_KEY);
      if (devId && (await checkDeviceRevoked(devId))) {
        zeroBytes(vkRef.current);
        vkRef.current = null;
        localStorage.removeItem(STORAGE_ENVELOPE_KEY);
        localStorage.removeItem(STORAGE_EMAIL_KEY);
        localStorage.removeItem(STORAGE_LINKED_DEVICE_ID_KEY);
        localStorage.removeItem(STORAGE_SYNC_ROOM_ID_KEY);
        setEnvelope(null);
        setAccountEmail(null);
        setItems([]);
        setUnlocked(false);
        setMasterPw('');
        showToast(
          isBn
            ? 'মোবাইল থেকে এই ডিভাইস লগআউট করা হয়েছে।'
            : 'This device was logged out remotely from your phone.',
        );
        return;
      }
      const sodium = await getSodium();
      const kek = deriveKek(sodium, masterPw, envelope.kdf);
      let vk: Uint8Array | null = null;
      try {
        vk = unwrapVaultKeyWithPassword(
          sodium,
          envelope.wrappedByPassword,
          kek,
          envelope.v,
        );
        const decrypted = await decryptActiveItems(sodium, envelope, vk);
        zeroBytes(vkRef.current);
        vkRef.current = vk;
        vk = null;
        setItems(decrypted);
        setUnlocked(true);
        setMasterPw('');
        if (tokenRef.current) {
          void runSync(false, envelope);
        }
        void runLinkedSync(envelope);
      } catch {
        zeroBytes(vk);
        setAuthError(
          isBn ? 'ভুল মাস্টার পাসওয়ার্ড।' : 'Incorrect master password.',
        );
      } finally {
        zeroBytes(kek);
      }
    } finally {
      setBusy(false);
    }
  };

  const handleRecoveryUnlock = async () => {
    if (!envelope || !recoveryInput.trim()) return;
    setAuthError(null);
    setBusy(true);
    try {
      const devId = localStorage.getItem(STORAGE_LINKED_DEVICE_ID_KEY);
      if (devId && (await checkDeviceRevoked(devId))) {
        zeroBytes(vkRef.current);
        vkRef.current = null;
        localStorage.removeItem(STORAGE_ENVELOPE_KEY);
        localStorage.removeItem(STORAGE_EMAIL_KEY);
        localStorage.removeItem(STORAGE_LINKED_DEVICE_ID_KEY);
        localStorage.removeItem(STORAGE_SYNC_ROOM_ID_KEY);
        setEnvelope(null);
        setAccountEmail(null);
        setItems([]);
        setUnlocked(false);
        setRecoveryInput('');
        setShowRecoveryUnlock(false);
        showToast(
          isBn
            ? 'মোবাইল থেকে এই ডিভাইস লগআউট করা হয়েছে।'
            : 'This device was logged out remotely from your phone.',
        );
        return;
      }
      const sodium = await getSodium();
      const rk = decodeRecoveryKey(recoveryInput.trim());
      let vk: Uint8Array | null = null;
      try {
        vk = unwrapVaultKeyWithRecoveryKey(
          sodium,
          envelope.wrappedByRecovery,
          rk,
          envelope.v,
        );
        const decrypted = await decryptActiveItems(sodium, envelope, vk);
        zeroBytes(vkRef.current);
        vkRef.current = vk;
        vk = null;
        setItems(decrypted);
        setUnlocked(true);
        setRecoveryInput('');
        setShowRecoveryUnlock(false);
        if (tokenRef.current) {
          void runSync(false, envelope);
        }
        void runLinkedSync(envelope);
      } catch {
        zeroBytes(vk);
        throw new Error('invalid_recovery');
      } finally {
        zeroBytes(rk);
      }
    } catch {
      setAuthError(
        isBn ? 'সঠিক রিকভারি কী দিন।' : 'Invalid Recovery Key.',
      );
    } finally {
      setBusy(false);
    }
  };

  const handleSaveItem = async () => {
    if (!envelope || !vkRef.current || !formTitle.trim()) return;
    const sodium = await getSodium();
    const vk = vkRef.current;
    const nowSec = Math.floor(Date.now() / 1000);
    const id = editingItemId ?? crypto.randomUUID();
    const existingIdx = envelope.items.findIndex((e) => e.id === id);
    const nextRev = existingIdx >= 0 ? envelope.items[existingIdx].rev + 1 : 1;
    const existing = items.find((i) => i.id === id);

    const payloadObj = {
      id,
      type: 'login' as const,
      title: formTitle.trim(),
      tags: existing?.tags ?? [],
      favorite: existing?.favorite ?? false,
      createdAt: existing?.createdAt ?? nowSec,
      updatedAt: nowSec,
      notes: formNotes.trim(),
      customFields: existing?.customFields ?? [],
      passwordHistory: existing?.passwordHistory ?? [],
      login: {
        username: formUser.trim(),
        password: formPassword,
        urls: formUrl.trim() ? [formUrl.trim()] : [],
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
    const record: EncryptedVaultItem = {
      id,
      rev: nextRev,
      updatedAt: nowSec,
      deleted: false,
      nonce: blob.nonce,
      ct: blob.ct,
    };
    const nextItems = [...envelope.items];
    if (existingIdx >= 0) nextItems[existingIdx] = record;
    else nextItems.push(record);

    const nextEnv: VaultEnvelope = { ...envelope, items: nextItems };
    writeStoredEnvelope(nextEnv);
    setEnvelope(nextEnv);
    setItems(await decryptActiveItems(sodium, nextEnv, vk));
    setShowEditor(false);
    setEditingItemId(null);
    setFormTitle('');
    setFormUser('');
    setFormPassword('');
    setFormUrl('');
    setFormNotes('');
    showToast(isBn ? 'ভল্টে সেভ হয়েছে!' : 'Saved to vault!');
    if (tokenRef.current) void runSync(false, nextEnv);
    void runLinkedSync(nextEnv);
  };

  const handleDeleteItem = async (itemId: string) => {
    if (!envelope || !vkRef.current) return;
    const idx = envelope.items.findIndex((e) => e.id === itemId);
    if (idx < 0) return;
    const sodium = await getSodium();
    const vk = vkRef.current;
    const nowSec = Math.floor(Date.now() / 1000);
    const nextRev = envelope.items[idx].rev + 1;
    const blob = encryptItemJson(
      sodium,
      '{"deleted":true}',
      vk,
      itemId,
      nextRev,
      envelope.v,
    );
    const nextItems = [...envelope.items];
    nextItems[idx] = {
      id: itemId,
      rev: nextRev,
      updatedAt: nowSec,
      deleted: true,
      nonce: blob.nonce,
      ct: blob.ct,
    };
    const nextEnv: VaultEnvelope = { ...envelope, items: nextItems };
    writeStoredEnvelope(nextEnv);
    setEnvelope(nextEnv);
    setItems(await decryptActiveItems(sodium, nextEnv, vk));
    if (tokenRef.current) void runSync(false, nextEnv);
    void runLinkedSync(nextEnv);
  };

  const visibleItems = useMemo(() => {
    const q = search.trim().toLowerCase();
    return items
      .filter((i) => i.type !== 'folder')
      .filter((i) => {
        if (filter === 'favorites') return i.favorite;
        if (filter !== 'all') return i.type === filter;
        return true;
      })
      .filter((i) => {
        if (!q) return true;
        return (
          i.title.toLowerCase().includes(q) ||
          (i.login?.username ?? '').toLowerCase().includes(q) ||
          (i.login?.urls ?? []).some((u) => u.toLowerCase().includes(q))
        );
      });
  }, [items, filter, search]);

  const healthStats = useMemo(() => {
    const logins = items.filter((i) => i.type === 'login' && i.login?.password);
    const weak: VaultItem[] = [];
    const counts = new Map<string, number>();
    for (const item of logins) {
      const pw = item.login!.password;
      counts.set(pw, (counts.get(pw) ?? 0) + 1);
      if (evaluatePasswordStrength(pw).score <= 1) weak.push(item);
    }
    const reused = logins.filter((i) => (counts.get(i.login!.password) ?? 0) > 1);
    const score =
      logins.length === 0
        ? 100
        : Math.max(
            0,
            Math.round(
              100 - (weak.length * 25 + reused.length * 15) / logins.length,
            ),
          );
    return { total: logins.length, weak, reused, score };
  }, [items]);

  const runLinkedSync = useCallback(
    async (envOverride?: VaultEnvelope) => {
      const roomId = localStorage.getItem(STORAGE_SYNC_ROOM_ID_KEY);
      const vk = vkRef.current;
      const currentEnv = envOverride ?? readStoredEnvelope();
      if (!roomId || !vk || !currentEnv) return;
      try {
        const sodium = await getSodium();
        const outcome = await syncLinkedVaultRoom({
          sodium,
          roomId,
          localEnvelope: currentEnv,
          vaultKey: vk,
        });
        if (outcome.localChanged) {
          writeStoredEnvelope(outcome.mergedEnvelope);
          setEnvelope(outcome.mergedEnvelope);
          setItems(await decryptActiveItems(sodium, outcome.mergedEnvelope, vk));
        }
        setSyncState('synced');
      } catch {
        // Offline or transient error — keep local vault intact.
      }
    },
    [],
  );

  // Remote logout + WhatsApp-style auto-sync watcher for QR-linked Web Vault.
  useEffect(() => {
    const tick = async () => {
      const devId = localStorage.getItem(STORAGE_LINKED_DEVICE_ID_KEY);
      if (devId) {
        const revoked = await checkDeviceRevoked(devId);
        if (revoked) {
          zeroBytes(vkRef.current);
          vkRef.current = null;
          localStorage.removeItem(STORAGE_ENVELOPE_KEY);
          localStorage.removeItem(STORAGE_EMAIL_KEY);
          localStorage.removeItem(STORAGE_LINKED_DEVICE_ID_KEY);
          localStorage.removeItem(STORAGE_SYNC_ROOM_ID_KEY);
          setEnvelope(null);
          setAccountEmail(null);
          setItems([]);
          setUnlocked(false);
          setShowQrOnLocked(false);
          showToast(
            isBn
              ? 'মোবাইল থেকে এই ডিভাইস লগআউট করা হয়েছে।'
              : 'This device was logged out remotely from your phone.',
          );
          return;
        }
      }
      if (vkRef.current) {
        await runLinkedSync();
      }
    };
    void tick();
    const id = window.setInterval(() => void tick(), 30_000);
    return () => window.clearInterval(id);
  }, [isBn, runLinkedSync, showToast]);

  // 1) One-Time Recovery Key Display
  if (oneTimeRecovery) {
    return (
      <div className="wv-auth-shell">
        <div className="wv-auth-card">
          <div className="wv-row">
            <img src="/icons/talachabi.svg" width={36} height={36} alt="" />
            <h2>{isBn ? 'আপনার রিকভারি কী সেভ করুন' : 'Save Your Recovery Key'}</h2>
          </div>
          <p className="wv-muted">
            {isBn
              ? 'মাস্টার পাসওয়ার্ড ভুলে গেলে এই কী ছাড়া আপনার ডেটা ফেরত পাওয়া যাবে না।'
              : 'Without your master password or Recovery Key, your vault cannot be recovered.'}
          </p>
          <div className="wv-card mono" style={{ wordBreak: 'break-all' }}>
            {oneTimeRecovery}
          </div>
          <button
            className="wv-btn wv-btn-outline"
            onClick={() => void copySecret(oneTimeRecovery)}
          >
            {isBn ? 'রিকভারি কী কপি করুন' : 'Copy Recovery Key'}
          </button>
          <label className="wv-row" style={{ fontSize: 13 }}>
            <input
              type="checkbox"
              checked={recoverySaved}
              onChange={(e) => setRecoverySaved(e.target.checked)}
            />
            <span>
              {isBn
                ? 'আমি রিকভারি কী নিরাপদ স্থানে সংরক্ষণ করেছি'
                : 'I have safely saved my Recovery Key'}
            </span>
          </label>
          <button
            className="wv-btn wv-btn-primary"
            disabled={!recoverySaved}
            onClick={() => setOneTimeRecovery(null)}
          >
            {isBn ? 'ভল্টে প্রবেশ করুন' : 'Continue to Vault'}
          </button>
        </div>
      </div>
    );
  }

  // 2) Locked / Create Vault Screen
  if (!unlocked) {
    return (
      <div className="wv-auth-shell">
        <div className="wv-auth-card">
          <div className="wv-between">
            <a className="wv-row" href="/" style={{ color: 'inherit', textDecoration: 'none' }}>
              <img src="/icons/talachabi.svg" width={36} height={36} alt="" />
              <strong>{isBn ? 'তালাচাবি ওয়েব ভল্ট' : 'Talachabi Web Vault'}</strong>
            </a>
            <div className="wv-row">
              <button
                className="wv-btn wv-btn-outline wv-btn-sm"
                onClick={() => setLocale(isBn ? 'en' : 'bn')}
              >
                {isBn ? 'EN' : 'বাংলা'}
              </button>
              <button
                className="wv-btn wv-btn-outline wv-btn-sm"
                onClick={() => setTheme(theme === 'dark' ? 'light' : 'dark')}
              >
                {theme === 'dark' ? '☀' : '☾'}
              </button>
            </div>
          </div>

          <h1 style={{ fontSize: 22 }}>
            {envelope
              ? isBn
                ? 'ভল্ট আনলক করুন'
                : 'Unlock Your Vault'
              : showCreateForm
                ? isBn
                  ? 'নতুন ভল্ট তৈরি করুন'
                  : 'Create Your Vault'
                : isBn
                  ? 'তালাচাবি ওয়েব ভল্ট'
                  : 'Talachabi Web Vault'}
          </h1>
          <p className="wv-muted">
            {accountEmail
              ? accountEmail
              : isBn
                ? 'সব এনক্রিপশন সরাসরি আপনার ব্রাউজারে libsodium দিয়ে হয়।'
                : 'Zero-knowledge Argon2id + XChaCha20-Poly1305 directly in your browser.'}
          </p>

          {envelope && (
            <div style={{ display: 'flex', gap: 6, marginBottom: 4 }}>
              <button
                type="button"
                className={`wv-btn wv-btn-sm ${showQrOnLocked ? 'wv-btn-primary' : 'wv-btn-outline'}`}
                style={{ flex: 1 }}
                onClick={() => {
                  setShowRecoveryUnlock(false);
                  setShowQrOnLocked(true);
                }}
              >
                📱 {isBn ? 'QR লগইন' : 'QR Login'}
              </button>
              <button
                type="button"
                className={`wv-btn wv-btn-sm ${!showQrOnLocked ? 'wv-btn-primary' : 'wv-btn-outline'}`}
                style={{ flex: 1 }}
                onClick={() => setShowQrOnLocked(false)}
              >
                🔑 {isBn ? 'পাসওয়ার্ড' : 'Password'}
              </button>
            </div>
          )}

          {(!envelope && !showCreateForm) || (envelope && showQrOnLocked) ? (
            <>
              <QrLoginBox
                deviceLabel="Talachabi Web"
                locale={locale}
                qrSize={204}
                onPaired={async ({ deviceId, envelope: pairedEnv, syncRoomId, accountEmail: pairedEmail }) => {
                  writeStoredEnvelope(pairedEnv);
                  localStorage.setItem(STORAGE_LINKED_DEVICE_ID_KEY, deviceId);
                  if (syncRoomId) {
                    localStorage.setItem(STORAGE_SYNC_ROOM_ID_KEY, syncRoomId);
                  } else {
                    localStorage.removeItem(STORAGE_SYNC_ROOM_ID_KEY);
                  }
                  zeroBytes(vkRef.current);
                  vkRef.current = null;
                  setEnvelope(pairedEnv);
                  setItems([]);
                  if (pairedEmail) {
                    localStorage.setItem(STORAGE_EMAIL_KEY, pairedEmail);
                    setAccountEmail(pairedEmail);
                  }
                  setShowQrOnLocked(false);
                  setUnlocked(false);
                  showToast(
                    isBn
                      ? '✓ QR দিয়ে যুক্ত হয়েছে! সব ডেটা পেতে আপনার মাস্টার পাসওয়ার্ড দিন।'
                      : '✓ Linked via QR! Enter your Master Password to unlock.',
                  );
                }}
              />
              {envelope ? (
                <button
                  className="wv-btn wv-btn-outline"
                  onClick={() => setShowQrOnLocked(false)}
                >
                  {isBn
                    ? '← মাস্টার পাসওয়ার্ড দিয়ে আনলক করুন'
                    : '← Back to Master Password'}
                </button>
              ) : (
                <>
                  <button
                    className="wv-btn wv-btn-outline"
                    onClick={() => void handleGoogleSignIn()}
                  >
                    {isBn
                      ? '☁ Google Drive দিয়ে লগইন / রিস্টোর (ঐচ্ছিক)'
                      : '☁ Sign in with Google Drive (Optional)'}
                  </button>
                  <button
                    className="wv-btn wv-btn-outline"
                    onClick={() => setShowCreateForm(true)}
                  >
                    {isBn ? 'নতুন লোকাল ভল্ট তৈরি করুন' : 'Create New Local Vault'}
                  </button>
                </>
              )}
            </>
          ) : !showRecoveryUnlock ? (
            <>
              <input
                type="password"
                className="wv-input mono"
                placeholder={isBn ? 'মাস্টার পাসওয়ার্ড' : 'Master password'}
                value={masterPw}
                onChange={(e) => setMasterPw(e.target.value)}
                onKeyDown={(e) => {
                  if (e.key === 'Enter' && envelope) void handleUnlock();
                }}
              />
              {!envelope && (
                <input
                  type="password"
                  className="wv-input mono"
                  placeholder={
                    isBn ? 'মাস্টার পাসওয়ার্ড নিশ্চিত করুন' : 'Confirm master password'
                  }
                  value={confirmPw}
                  onChange={(e) => setConfirmPw(e.target.value)}
                />
              )}
              {authError && <div className="wv-err">{authError}</div>}
              <button
                className="wv-btn wv-btn-primary"
                disabled={busy}
                onClick={() =>
                  void (envelope ? handleUnlock() : handleCreateVault())
                }
              >
                {busy
                  ? isBn
                    ? 'প্রসেস হচ্ছে...'
                    : 'Working...'
                  : envelope
                    ? isBn
                      ? 'আনলক করুন'
                      : 'Unlock'
                    : isBn
                      ? 'ভল্ট তৈরি করুন'
                      : 'Create Vault'}
              </button>
              {!envelope && (
                <button
                  className="wv-btn wv-btn-outline"
                  onClick={() => setShowCreateForm(false)}
                >
                  {isBn ? '← QR কোড লগইনে ফিরে যান' : '← Back to QR Login'}
                </button>
              )}
            </>
          ) : (
            <>
              <textarea
                rows={3}
                className="wv-input mono"
                placeholder="XXXX-XXXX-XXXX-..."
                value={recoveryInput}
                onChange={(e) => setRecoveryInput(e.target.value)}
              />
              {authError && <div className="wv-err">{authError}</div>}
              <button
                className="wv-btn wv-btn-primary"
                disabled={busy}
                onClick={() => void handleRecoveryUnlock()}
              >
                {isBn ? 'রিকভারি কী দিয়ে আনলক' : 'Unlock with Recovery Key'}
              </button>
            </>
          )}

          {envelope && !showQrOnLocked && (
            <>
              <button
                className="wv-btn wv-btn-outline"
                onClick={() => setShowRecoveryUnlock(!showRecoveryUnlock)}
              >
                {showRecoveryUnlock
                  ? isBn
                    ? 'মাস্টার পাসওয়ার্ড ব্যবহার করুন'
                    : 'Use Master Password'
                  : isBn
                    ? 'রিকভারি কী দিয়ে আনলক করুন'
                    : 'Unlock with Recovery Key'}
              </button>
              <button
                className="wv-btn wv-btn-outline"
                onClick={() => {
                  setShowRecoveryUnlock(false);
                  setShowQrOnLocked(true);
                }}
              >
                {isBn ? '📱 QR কোড দিয়ে লগইন করুন' : '📱 Log in with QR Code'}
              </button>
            </>
          )}

          {!envelope && showCreateForm && (
            <button
              className="wv-btn wv-btn-outline"
              onClick={() => void handleGoogleSignIn()}
            >
              {isBn
                ? '☁ Google Drive থেকে ভল্ট রিস্টোর করুন'
                : '☁ Restore Vault from Google Drive'}
            </button>
          )}
        </div>
        {toast && <div className="wv-toast">{toast}</div>}
      </div>
    );
  }

  // 3) Main Unlocked Web Vault
  return (
    <div className="wv-layout">
      <aside className="wv-sidebar">
        <a className="wv-brand" href="/">
          <img src="/icons/talachabi.svg" width={32} height={32} alt="" />
          <span>{isBn ? 'তালাচাবি' : 'Talachabi'}</span>
        </a>

        {(
          [
            ['vault', '🛡️', isBn ? 'ভল্ট' : 'Vault'],
            ['generator', '✨', isBn ? 'জেনারেটর' : 'Generator'],
            ['health', '❤️', isBn ? 'হেলথ' : 'Health'],
            ['settings', '⚙️', isBn ? 'সেটিংস' : 'Settings'],
          ] as [NavTab, string, string][]
        ).map(([k, icon, label]) => (
          <button
            key={k}
            className={`wv-nav-item${tab === k ? ' active' : ''}`}
            onClick={() => setTab(k)}
          >
            <span>{icon}</span>
            <span>{label}</span>
          </button>
        ))}

        <div style={{ marginTop: 'auto' }}>
          <button
            className="wv-nav-item"
            style={{ color: 'var(--primary)' }}
            onClick={lockVault}
          >
            <span>🔒</span>
            <span>{isBn ? 'ভল্ট লক করুন' : 'Lock Vault'}</span>
          </button>
        </div>
      </aside>

      <main className="wv-main">
        <div className="wv-container">
          {updateAvailableVer && (
            <div className="wv-update-bar">
              <span>
                {isBn
                  ? `নতুন ওয়েব ভার্সন এসেছে: ${updateAvailableVer}`
                  : `New Web Vault release available: ${updateAvailableVer}`}
              </span>
              <button
                className="wv-btn wv-btn-primary wv-btn-sm"
                onClick={() => window.location.reload()}
              >
                {isBn ? 'আপডেট করুন' : 'Refresh Now'}
              </button>
            </div>
          )}

          {tab === 'vault' && (
            <>
              <div className="wv-topbar">
                <h1>{isBn ? 'ভল্ট' : 'Vault'}</h1>
                <div className="wv-row">
                  <button
                    className="wv-btn wv-btn-outline wv-btn-sm"
                    onClick={() => void runSync(true)}
                  >
                    {syncState === 'syncing'
                      ? isBn
                        ? 'সিংক হচ্ছে...'
                        : 'Syncing...'
                      : isBn
                        ? '☁ সিংক করুন'
                        : '☁ Sync Drive'}
                  </button>
                  <button
                    className="wv-btn wv-btn-primary wv-btn-sm"
                    onClick={() => {
                      setEditingItemId(null);
                      setFormTitle('');
                      setFormUser('');
                      setFormPassword('');
                      setFormUrl('');
                      setFormNotes('');
                      setShowEditor(true);
                    }}
                  >
                    + {isBn ? 'নতুন লগইন' : 'Add Login'}
                  </button>
                </div>
              </div>

              <input
                className="wv-input"
                placeholder={
                  isBn
                    ? 'নাম, ইমেইল, বা ওয়েবসাইট খুঁজুন...'
                    : 'Search titles, usernames, URLs...'
                }
                value={search}
                onChange={(e) => setSearch(e.target.value)}
              />

              <div className="wv-row">
                {(
                  [
                    ['all', isBn ? 'সব' : 'All'],
                    ['login', isBn ? 'লগইন' : 'Logins'],
                    ['card', isBn ? 'কার্ড' : 'Cards'],
                    ['note', isBn ? 'নোট' : 'Notes'],
                    ['favorites', isBn ? 'পছন্দের' : 'Favorites'],
                  ] as [FilterKind, string][]
                ).map(([k, lbl]) => (
                  <button
                    key={k}
                    className={`wv-chip${filter === k ? ' active' : ''}`}
                    onClick={() => setFilter(k)}
                  >
                    {lbl}
                  </button>
                ))}
              </div>

              {showEditor && (
                <div className="wv-card" style={{ display: 'flex', flexDirection: 'column', gap: 10 }}>
                  <h3>
                    {editingItemId
                      ? isBn
                        ? 'লগইন এডিট করুন'
                        : 'Edit Login'
                      : isBn
                        ? 'নতুন লগইন যোগ করুন'
                        : 'Add New Login'}
                  </h3>
                  <input
                    className="wv-input"
                    placeholder={isBn ? 'টাইটেল (যেমন: GitHub)' : 'Title (e.g. GitHub)'}
                    value={formTitle}
                    onChange={(e) => setFormTitle(e.target.value)}
                  />
                  <input
                    className="wv-input"
                    placeholder={isBn ? 'ইমেইল / ফোন / ইউজারনেম' : 'Email / Phone / Username'}
                    value={formUser}
                    onChange={(e) => setFormUser(e.target.value)}
                  />
                  <div className="wv-row">
                    <input
                      className="wv-input mono"
                      style={{ flex: 1 }}
                      placeholder={isBn ? 'পাসওয়ার্ড' : 'Password'}
                      value={formPassword}
                      onChange={(e) => setFormPassword(e.target.value)}
                    />
                    <button
                      className="wv-btn wv-btn-outline wv-btn-sm"
                      onClick={() => setFormPassword(generated)}
                    >
                      ✨ {isBn ? 'জেনারেট' : 'Generate'}
                    </button>
                  </div>
                  <input
                    className="wv-input"
                    placeholder="https://example.com"
                    value={formUrl}
                    onChange={(e) => setFormUrl(e.target.value)}
                  />
                  <div className="wv-row">
                    <button
                      className="wv-btn wv-btn-primary wv-btn-sm"
                      onClick={() => void handleSaveItem()}
                    >
                      {isBn ? 'সেভ করুন' : 'Save'}
                    </button>
                    <button
                      className="wv-btn wv-btn-outline wv-btn-sm"
                      onClick={() => setShowEditor(false)}
                    >
                      {isBn ? 'বাতিল' : 'Cancel'}
                    </button>
                  </div>
                </div>
              )}

              {visibleItems.length === 0 ? (
                <div className="wv-card" style={{ textAlign: 'center', padding: 36 }}>
                  <p className="wv-muted">
                    {isBn
                      ? 'এখনো কোনো আইটেম নেই। নতুন লগইন যোগ করুন অথবা Google Drive থেকে সিংক করুন।'
                      : 'No items yet. Add your first login or sync with Google Drive.'}
                  </p>
                </div>
              ) : (
                visibleItems.map((item) => {
                  const revealed = Boolean(revealedIds[item.id]);
                  return (
                    <div key={item.id} className="wv-item">
                      <div className="wv-row" style={{ minWidth: 0, flex: 1 }}>
                        <div className="wv-avatar">
                          {(item.title[0] || '?').toUpperCase()}
                        </div>
                        <div style={{ minWidth: 0 }}>
                          <strong>{item.title}</strong>
                          <div className="wv-muted">
                            {item.login?.username || item.type}
                          </div>
                          {revealed && item.login?.password && (
                            <div className="mono" style={{ fontSize: 13, color: 'var(--primary)' }}>
                              {item.login.password}
                            </div>
                          )}
                        </div>
                      </div>
                      <div className="wv-row">
                        {item.login?.username && (
                          <button
                            className="wv-btn wv-btn-outline wv-btn-sm"
                            onClick={() => void copySecret(item.login!.username)}
                          >
                            {isBn ? 'ইউজার' : 'User'}
                          </button>
                        )}
                        {item.login?.password && (
                          <>
                            <button
                              className="wv-btn wv-btn-outline wv-btn-sm"
                              onClick={() =>
                                setRevealedIds((r) => ({
                                  ...r,
                                  [item.id]: !r[item.id],
                                }))
                              }
                            >
                              {revealed ? '🙈' : '👁'}
                            </button>
                            <button
                              className="wv-btn wv-btn-primary wv-btn-sm"
                              onClick={() => void copySecret(item.login!.password)}
                            >
                              {isBn ? 'পাসওয়ার্ড কপি' : 'Copy PW'}
                            </button>
                          </>
                        )}
                        <button
                          className="wv-btn wv-btn-danger wv-btn-sm"
                          onClick={() => void handleDeleteItem(item.id)}
                        >
                          ×
                        </button>
                      </div>
                    </div>
                  );
                })
              )}
            </>
          )}

          {tab === 'generator' && (
            <>
              <h1>{isBn ? 'পাসওয়ার্ড জেনারেটর' : 'Password Generator'}</h1>
              <div className="wv-card" style={{ display: 'flex', flexDirection: 'column', gap: 14 }}>
                <div
                  className="mono"
                  style={{
                    fontSize: 20,
                    textAlign: 'center',
                    wordBreak: 'break-all',
                    padding: 16,
                    background: 'var(--surface2)',
                    borderRadius: 12,
                  }}
                >
                  {generated}
                </div>
                <div className="wv-row">
                  <button
                    className="wv-btn wv-btn-primary"
                    onClick={() => void copySecret(generated)}
                  >
                    {isBn ? 'কপি করুন' : 'Copy Password'}
                  </button>
                  <button
                    className="wv-btn wv-btn-outline"
                    onClick={() => void regenerate()}
                  >
                    {isBn ? 'নতুন তৈরি করুন' : 'Regenerate'}
                  </button>
                  <button
                    className="wv-btn wv-btn-outline"
                    onClick={() =>
                      setGenMode(genMode === 'password' ? 'passphrase' : 'password')
                    }
                  >
                    {genMode === 'password'
                      ? isBn
                        ? 'পাসফ্রেজ মোড'
                        : 'Switch to Passphrase'
                      : isBn
                        ? 'পাসওয়ার্ড মোড'
                        : 'Switch to Password'}
                  </button>
                </div>

                {genMode === 'password' ? (
                  <>
                    <div className="wv-between">
                      <span>{isBn ? 'দৈর্ঘ্য' : 'Length'}</span>
                      <strong className="mono">{pwOpts.length}</strong>
                    </div>
                    <input
                      type="range"
                      min={8}
                      max={128}
                      value={pwOpts.length}
                      onChange={(e) =>
                        setPwOpts({ ...pwOpts, length: Number(e.target.value) })
                      }
                    />
                    <div className="wv-row">
                      {(
                        [
                          ['uppercase', 'A-Z'],
                          ['lowercase', 'a-z'],
                          ['digits', '0-9'],
                          ['symbols', '!@#$'],
                          ['avoidAmbiguous', isBn ? 'সহজ পাঠ্য' : 'No ambiguous'],
                        ] as [keyof PasswordGenOptions, string][]
                      ).map(([key, label]) => (
                        <label key={key} className="wv-chip">
                          <input
                            type="checkbox"
                            checked={Boolean(pwOpts[key])}
                            onChange={(e) =>
                              setPwOpts({ ...pwOpts, [key]: e.target.checked })
                            }
                            style={{ marginRight: 6 }}
                          />
                          {label}
                        </label>
                      ))}
                    </div>
                  </>
                ) : (
                  <>
                    <div className="wv-between">
                      <span>{isBn ? 'শব্দ সংখ্যা' : 'Words'}</span>
                      <strong className="mono">{phraseOpts.wordCount}</strong>
                    </div>
                    <input
                      type="range"
                      min={3}
                      max={10}
                      value={phraseOpts.wordCount}
                      onChange={(e) =>
                        setPhraseOpts({
                          ...phraseOpts,
                          wordCount: Number(e.target.value),
                        })
                      }
                    />
                  </>
                )}
              </div>
            </>
          )}

          {tab === 'health' && (
            <>
              <h1>{isBn ? 'পাসওয়ার্ড হেলথ' : 'Password Health'}</h1>
              <div className="wv-card wv-between">
                <div>
                  <div style={{ fontSize: 34, fontWeight: 800, color: 'var(--accent)' }}>
                    {healthStats.score}%
                  </div>
                  <div className="wv-muted">
                    {isBn
                      ? `মোট লগইন: ${healthStats.total} · দুর্বল: ${healthStats.weak.length} · পুনরাবৃত্ত: ${healthStats.reused.length}`
                      : `Total logins: ${healthStats.total} · Weak: ${healthStats.weak.length} · Reused: ${healthStats.reused.length}`}
                  </div>
                </div>
              </div>
            </>
          )}

          {tab === 'settings' && (
            <>
              <h1>{isBn ? 'সেটিংস' : 'Settings'}</h1>
              <div className="wv-card" style={{ display: 'flex', flexDirection: 'column', gap: 14 }}>
                <div className="wv-between">
                  <div>
                    <strong>Google Drive Sync</strong>
                    <div className="wv-muted">
                      {accountEmail
                        ? `${accountEmail} · ${syncState}`
                        : isBn
                          ? 'লোকাল-অনলি মোড'
                          : 'Local-only mode'}
                    </div>
                  </div>
                  <div className="wv-row">
                    <button
                      className="wv-btn wv-btn-primary wv-btn-sm"
                      onClick={() =>
                        void (accountEmail ? runSync(true) : handleGoogleSignIn())
                      }
                    >
                      {accountEmail
                        ? isBn
                          ? 'এখনই সিংক'
                          : 'Sync Now'
                        : isBn
                          ? 'Google সাইন-ইন'
                          : 'Sign in with Google'}
                    </button>
                  </div>
                </div>

                <div className="wv-between">
                  <span>{isBn ? 'অটো-লক (মিনিট)' : 'Auto-lock (minutes)'}</span>
                  <select
                    className="wv-input"
                    style={{ width: 120 }}
                    value={autoLockMin}
                    onChange={(e) => {
                      const v = Number(e.target.value);
                      setAutoLockMin(v);
                      localStorage.setItem(STORAGE_AUTOLOCK_KEY, String(v));
                    }}
                  >
                    <option value={1}>1</option>
                    <option value={5}>5</option>
                    <option value={15}>15</option>
                  </select>
                </div>

                <div className="wv-between">
                  <span>{isBn ? 'থিম ও ভাষা' : 'Theme & Language'}</span>
                  <div className="wv-row">
                    <button
                      className="wv-btn wv-btn-outline wv-btn-sm"
                      onClick={() => setTheme(theme === 'dark' ? 'light' : 'dark')}
                    >
                      {theme === 'dark' ? 'Light' : 'Dark'}
                    </button>
                    <button
                      className="wv-btn wv-btn-outline wv-btn-sm"
                      onClick={() => setLocale(isBn ? 'en' : 'bn')}
                    >
                      {isBn ? 'English' : 'বাংলা'}
                    </button>
                  </div>
                </div>

                <div className="wv-between">
                  <span>{isBn ? 'এনক্রিপ্টেড ব্যাকআপ' : 'Encrypted Backup'}</span>
                  <button
                    className="wv-btn wv-btn-outline wv-btn-sm"
                    onClick={() => {
                      if (!envelope) return;
                      const blob = new Blob([JSON.stringify(envelope, null, 2)], {
                        type: 'application/json',
                      });
                      const objectUrl = URL.createObjectURL(blob);
                      const a = document.createElement('a');
                      a.href = objectUrl;
                      a.download = 'talachabi-vault-encrypted.json';
                      a.click();
                      window.setTimeout(
                        () => URL.revokeObjectURL(objectUrl),
                        1000,
                      );
                    }}
                  >
                    {isBn ? 'JSON ডাউনলোড' : 'Export JSON'}
                  </button>
                </div>
              </div>
            </>
          )}
        </div>
      </main>

      <nav className="wv-mobile-nav">
        <button className={tab === 'vault' ? 'active' : ''} onClick={() => setTab('vault')}>
          {isBn ? 'ভল্ট' : 'Vault'}
        </button>
        <button className={tab === 'generator' ? 'active' : ''} onClick={() => setTab('generator')}>
          {isBn ? 'জেনারেটর' : 'Generator'}
        </button>
        <button className={tab === 'health' ? 'active' : ''} onClick={() => setTab('health')}>
          {isBn ? 'হেলথ' : 'Health'}
        </button>
        <button className={tab === 'settings' ? 'active' : ''} onClick={() => setTab('settings')}>
          {isBn ? 'সেটিংস' : 'Settings'}
        </button>
      </nav>

      {toast && <div className="wv-toast">{toast}</div>}
    </div>
  );
}
