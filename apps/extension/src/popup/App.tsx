import { useEffect, useMemo, useState } from 'react';
import {
  generatePassphrase,
  generatePassword,
  getSodium,
  type PassphraseGenOptions,
  type PasswordGenOptions,
} from '../crypto/coreCrypto';
import { STRINGS } from '../shared/i18n';
import { QrLoginBox } from '../shared/QrLoginBox';
import type {
  PopupStateSnapshot,
  RuntimeRequest,
  RuntimeResponse,
} from '../shared/messages';
import { findMatchingLoginsForUrl } from '../vault/domainMatch';
import { evaluatePasswordStrength } from '../vault/strength';
import type { ExtensionSettings, VaultItem } from '../vault/types';

const STRENGTH_COLORS = [
  '#f2555a',
  '#f5853f',
  '#f5c542',
  '#7ed957',
  '#2dd4bf',
];

async function sendRuntime<T = unknown>(
  req: RuntimeRequest,
): Promise<RuntimeResponse<T>> {
  return new Promise((resolve) => {
    chrome.runtime.sendMessage(req, (res: RuntimeResponse<T>) => {
      if (chrome.runtime.lastError || !res) {
        resolve({ ok: false, error: 'runtime_unavailable' });
        return;
      }
      resolve(res);
    });
  });
}

async function getActiveTab(): Promise<{ id: number; url: string } | null> {
  return new Promise((resolve) => {
    chrome.tabs.query({ active: true, currentWindow: true }, (tabs) => {
      const tab = tabs[0];
      if (!tab?.id || !tab.url) {
        resolve(null);
        return;
      }
      resolve({ id: tab.id, url: tab.url });
    });
  });
}

type TabKey = 'vault' | 'generator' | 'settings';

export function App() {
  const [snapshot, setSnapshot] = useState<PopupStateSnapshot | null>(null);
  const [initError, setInitError] = useState<string | null>(null);
  const [activeTabInfo, setActiveTabInfo] = useState<{
    id: number;
    url: string;
  } | null>(null);
  const [tab, setTab] = useState<TabKey>('vault');
  const [toast, setToast] = useState<string | null>(null);
  const [showCreateForm, setShowCreateForm] = useState(false);
  const [showQrOnLocked, setShowQrOnLocked] = useState(false);

  // Auth / Creation state
  const [masterPw, setMasterPw] = useState('');
  const [confirmPw, setConfirmPw] = useState('');
  const [authError, setAuthError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [oneTimeRecoveryKey, setOneTimeRecoveryKey] = useState<string | null>(
    null,
  );
  const [recoveryConfirmed, setRecoveryConfirmed] = useState(false);

  // Backup & OAuth config state
  const [showImportJson, setShowImportJson] = useState(false);
  const [importJsonText, setImportJsonText] = useState('');
  const [oauthClientInput, setOauthClientInput] = useState('');

  // Vault UI state
  const [search, setSearch] = useState('');
  const [addingLogin, setAddingLogin] = useState(false);
  const [newTitle, setNewTitle] = useState('');
  const [newUsername, setNewUsername] = useState('');
  const [newPassword, setNewPassword] = useState('');
  const [newUrl, setNewUrl] = useState('');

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

  const locale = snapshot?.settings.locale ?? 'en';
  const theme = snapshot?.settings.theme ?? 'dark';
  const t = STRINGS[locale];

  const showToast = (msg: string) => {
    setToast(msg);
    setTimeout(() => setToast(null), 2400);
  };

  useEffect(() => {
    document.documentElement.setAttribute('data-theme', theme);
  }, [theme]);

  const loadInitialState = async () => {
    setInitError(null);
    const [stateRes, tabRes] = await Promise.all([
      sendRuntime<PopupStateSnapshot>({ type: 'GET_STATE' }),
      getActiveTab(),
    ]);
    if (stateRes.ok && stateRes.data) {
      setSnapshot(stateRes.data);
      setOauthClientInput(stateRes.data.oauthClientId ?? '');
    } else {
      setInitError(stateRes.error ?? 'Background service worker unavailable.');
    }
    setActiveTabInfo(tabRes);
  };

  useEffect(() => {
    void loadInitialState();
    const onMessage = (msg: { type?: string }) => {
      if (msg?.type === 'TALACHABI_STATE_CHANGED') {
        void sendRuntime<PopupStateSnapshot>({ type: 'GET_STATE' }).then((res) => {
          if (res.ok && res.data) {
            setSnapshot(res.data);
          }
        });
      }
    };
    chrome.runtime.onMessage.addListener(onMessage);
    return () => chrome.runtime.onMessage.removeListener(onMessage);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  const regenerate = async (
    mode = genMode,
    nextPw = pwOpts,
    nextPhrase = phraseOpts,
  ) => {
    const sodium = await getSodium();
    const val =
      mode === 'password'
        ? generatePassword(sodium, nextPw)
        : generatePassphrase(sodium, nextPhrase);
    setGenerated(val);
  };

  useEffect(() => {
    void regenerate();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [genMode, pwOpts, phraseOpts]);

  const copySecret = async (text: string) => {
    await navigator.clipboard.writeText(text);
    showToast(t.copiedNotice);
    const clearMs = (snapshot?.settings.clipboardClearSeconds ?? 30) * 1000;
    setTimeout(() => {
      void navigator.clipboard.writeText('').catch(() => undefined);
    }, clearMs);
  };

  const handleCreateVault = async () => {
    setAuthError(null);
    if (masterPw.length < 10) {
      setAuthError(t.passwordTooShort);
      return;
    }
    if (masterPw !== confirmPw) {
      setAuthError(t.passwordMismatch);
      return;
    }
    setBusy(true);
    const res = await sendRuntime<{
      recoveryKey: string;
      snapshot: PopupStateSnapshot;
    }>({ type: 'CREATE_VAULT', masterPassword: masterPw });
    setBusy(false);
    setMasterPw('');
    setConfirmPw('');
    if (res.ok && res.data) {
      setOneTimeRecoveryKey(res.data.recoveryKey);
      setSnapshot(res.data.snapshot);
    } else {
      setAuthError(res.error ?? 'Error');
    }
  };

  const handleUnlock = async () => {
    setAuthError(null);
    if (!masterPw) return;
    setBusy(true);
    const res = await sendRuntime<PopupStateSnapshot>({
      type: 'UNLOCK_PASSWORD',
      masterPassword: masterPw,
    });
    setBusy(false);
    if (res.ok && res.data) {
      setMasterPw('');
      setSnapshot(res.data);
    } else {
      setAuthError(t.wrongPassword);
    }
  };

  const handleFill = async (item: VaultItem) => {
    if (!activeTabInfo) return;
    const res = await sendRuntime({
      type: 'FILL_IN_ACTIVE_TAB',
      itemId: item.id,
      tabId: activeTabInfo.id,
      tabUrl: activeTabInfo.url,
    });
    if (res.ok) {
      window.close();
    } else {
      showToast(res.error ?? 'Fill failed');
    }
  };

  const handleSaveNewLogin = async () => {
    if (!newTitle.trim()) return;
    const res = await sendRuntime<PopupStateSnapshot>({
      type: 'SAVE_LOGIN',
      title: newTitle.trim(),
      username: newUsername.trim(),
      password: newPassword,
      url: newUrl.trim(),
    });
    if (res.ok && res.data) {
      setSnapshot(res.data);
      setAddingLogin(false);
      setNewTitle('');
      setNewUsername('');
      setNewPassword('');
      setNewUrl('');
    }
  };

  const handleSaveCaptured = async () => {
    const pending = snapshot?.pendingSave;
    if (!pending) return;
    const res = await sendRuntime<{ sealed?: boolean; snapshot?: PopupStateSnapshot }>({
      type: 'QUICK_SAVE_LOGIN',
      title: pending.hostname,
      username: pending.username,
      password: pending.password,
      url: pending.url,
    });
    if (res.ok && res.data?.snapshot) {
      setSnapshot(res.data.snapshot);
      showToast(
        res.data.sealed
          ? (locale === 'bn'
              ? 'পাসওয়ার্ড ছাড়াই এনক্রিপ্ট করে সেভ হয়েছে!'
              : 'Saved encrypted without unlocking!')
          : (locale === 'bn' ? 'ভল্টে সেভ হয়েছে!' : 'Saved to vault!'),
      );
    }
  };

  const updateSettings = async (patch: Partial<ExtensionSettings>) => {
    const res = await sendRuntime<PopupStateSnapshot>({
      type: 'UPDATE_SETTINGS',
      patch,
    });
    if (res.ok && res.data) setSnapshot(res.data);
  };

  const matchedForTab = useMemo(
    () =>
      snapshot?.unlocked
        ? findMatchingLoginsForUrl(snapshot.items, activeTabInfo?.url)
        : [],
    [snapshot, activeTabInfo],
  );

  const filteredItems = useMemo(() => {
    if (!snapshot?.unlocked) return [];
    const q = search.trim().toLowerCase();
    if (!q) return snapshot.items;
    return snapshot.items.filter(
      (i) =>
        i.title.toLowerCase().includes(q) ||
        (i.login?.username ?? '').toLowerCase().includes(q) ||
        (i.login?.urls ?? []).some((u) => u.toLowerCase().includes(q)),
    );
  }, [snapshot, search]);

  const syncLabel = (s: PopupStateSnapshot['syncState']) => {
    switch (s) {
      case 'synced':
        return t.synced;
      case 'syncing':
        return t.syncing;
      case 'offline':
        return t.offline;
      case 'error':
        return t.syncError;
      default:
        return t.localOnly;
    }
  };

  if (!snapshot) {
    return (
      <div className="app-shell">
        <div
          className="content"
          style={{
            justifyContent: 'center',
            alignItems: 'center',
            textAlign: 'center',
          }}
        >
          <img src="./icons/talachabi.svg" width={56} height={56} alt="Talachabi" />
          {initError ? (
            <>
              <p className="error-text" style={{ marginTop: 12 }}>
                {initError}
              </p>
              <button
                className="btn btn-primary"
                onClick={() => void loadInitialState()}
              >
                Retry
              </button>
            </>
          ) : null}
        </div>
      </div>
    );
  }

  // One-time Recovery Key display after creation
  if (oneTimeRecoveryKey) {
    return (
      <div className="app-shell">
        <header className="header">
          <div className="brand">
            <img src="./icons/talachabi.svg" width={24} height={24} alt="" />
            <span>{t.appName}</span>
          </div>
        </header>
        <main className="content">
          <h3>{t.recoveryKeyTitle}</h3>
          <div className="card mono" style={{ wordBreak: 'break-all', fontSize: 13 }}>
            {oneTimeRecoveryKey}
          </div>
          <button
            className="btn btn-outline"
            onClick={() => void copySecret(oneTimeRecoveryKey)}
          >
            {t.copyBtn}
          </button>
          <label className="row" style={{ fontSize: 12 }}>
            <input
              type="checkbox"
              checked={recoveryConfirmed}
              onChange={(e) => setRecoveryConfirmed(e.target.checked)}
            />
            <span>{t.recoveryKeySaved}</span>
          </label>
          <button
            className="btn btn-primary"
            disabled={!recoveryConfirmed}
            onClick={() => setOneTimeRecoveryKey(null)}
          >
            {t.continueBtn}
          </button>
        </main>
      </div>
    );
  }

  // Create Vault or Unlock screens
  if (!snapshot.unlocked) {
    const createStrength = evaluatePasswordStrength(masterPw);
    return (
      <div className="app-shell">
        <header className="header">
          <div className="brand">
            <img src="./icons/talachabi.svg" width={24} height={24} alt="" />
            <span>{t.appName}</span>
          </div>
          <button
            className="btn btn-outline btn-sm"
            onClick={() =>
              void updateSettings({ locale: locale === 'en' ? 'bn' : 'en' })
            }
          >
            {locale === 'en' ? 'বাংলা' : 'EN'}
          </button>
        </header>
        <main className="content">
          {snapshot.pendingSave && snapshot.hasVault ? (
            <div className="card" style={{ borderColor: '#f2b134' }}>
              <div style={{ fontWeight: 700, fontSize: 13, marginBottom: 4 }}>
                {locale === 'bn'
                  ? `লগইন সেভ করবেন? (${snapshot.pendingSave.hostname})`
                  : `Save login for ${snapshot.pendingSave.hostname}?`}
              </div>
              <div className="muted" style={{ fontSize: 12, marginBottom: 8 }}>
                {snapshot.pendingSave.username || '(no username)'}
              </div>
              <div className="row">
                <button
                  className="btn btn-primary btn-sm"
                  style={{ flex: 1 }}
                  onClick={() => void handleSaveCaptured()}
                >
                  {locale === 'bn' ? 'পাসওয়ার্ড ছাড়াই সেভ করুন' : 'Save (No Password)'}
                </button>
                <button
                  className="btn btn-outline btn-sm"
                  onClick={() =>
                    void sendRuntime<PopupStateSnapshot>({
                      type: 'DISMISS_PENDING_SAVE',
                    }).then((r) => {
                      if (r.ok && r.data) setSnapshot(r.data);
                    })
                  }
                >
                  ×
                </button>
              </div>
            </div>
          ) : null}

          <div style={{ textAlign: 'center', paddingTop: 6 }}>
            <img src="./icons/talachabi.svg" width={48} height={48} alt="" />
            <h2 style={{ fontSize: 17, marginTop: 6 }}>
              {snapshot.hasVault
                ? t.unlockTitle
                : showCreateForm
                  ? t.createVaultTitle
                  : (locale === 'bn' ? 'তালাচাবি এক্সটেনশন' : 'Talachabi Extension')}
            </h2>
            <p className="muted">
              {snapshot.accountEmail ?? t.tagline}
            </p>
          </div>

          {snapshot.hasVault && (
            <div className="row" style={{ gap: 6 }}>
              <button
                type="button"
                className={`btn btn-sm ${showQrOnLocked ? 'btn-primary' : 'btn-outline'}`}
                style={{ flex: 1 }}
                onClick={() => setShowQrOnLocked(true)}
              >
                📱 {locale === 'bn' ? 'QR লগইন' : 'QR Login'}
              </button>
              <button
                type="button"
                className={`btn btn-sm ${!showQrOnLocked ? 'btn-primary' : 'btn-outline'}`}
                style={{ flex: 1 }}
                onClick={() => setShowQrOnLocked(false)}
              >
                🔑 {locale === 'bn' ? 'পাসওয়ার্ড' : 'Password'}
              </button>
            </div>
          )}

          {(!snapshot.hasVault && !showCreateForm) ||
          (snapshot.hasVault && showQrOnLocked) ? (
            <>
              <QrLoginBox
                deviceLabel="Chrome Extension"
                locale={locale}
                qrSize={170}
                useExtensionServiceWorker={true}
                onExtensionPaired={(pairedSnapshot) => {
                  setShowQrOnLocked(false);
                  setSnapshot(pairedSnapshot);
                  showToast(
                    locale === 'bn'
                      ? '✓ QR লিংক সম্পন্ন! সব ডেটা পেতে মাস্টার পাসওয়ার্ড দিন।'
                      : '✓ Linked via QR! Enter your Master Password to unlock.',
                  );
                }}
              />
              {snapshot.hasVault ? (
                <button
                  className="btn btn-outline"
                  disabled={busy}
                  onClick={() => setShowQrOnLocked(false)}
                >
                  {locale === 'bn'
                    ? '← মাস্টার পাসওয়ার্ড দিয়ে আনলক করুন'
                    : '← Back to Master Password'}
                </button>
              ) : (
                <>
                  {authError && <p className="error-text">{authError}</p>}
                  <button
                    className="btn btn-outline"
                    disabled={busy}
                    onClick={async () => {
                      setBusy(true);
                      setAuthError(null);
                      const res = await sendRuntime<PopupStateSnapshot>({
                        type: 'SIGN_IN_GOOGLE',
                      });
                      setBusy(false);
                      if (res.ok && res.data) {
                        setSnapshot(res.data);
                      } else {
                        setAuthError(t.syncError);
                      }
                    }}
                  >
                    {t.restoreDriveBtn}
                  </button>
                  <button
                    className="btn btn-outline"
                    disabled={busy}
                    onClick={() => setShowCreateForm(true)}
                  >
                    {t.createVaultBtn}
                  </button>
                </>
              )}
            </>
          ) : (
            <>
              <input
                type="password"
                className="input mono"
                placeholder={t.masterPassword}
                value={masterPw}
                onChange={(e) => setMasterPw(e.target.value)}
                onKeyDown={(e) => {
                  if (e.key === 'Enter' && snapshot.hasVault) void handleUnlock();
                }}
              />

              {!snapshot.hasVault && (
                <>
                  <div>
                    <div className="strength-bars">
                      {[0, 1, 2, 3, 4].map((idx) => (
                        <div
                          key={idx}
                          className="strength-seg"
                          style={{
                            background:
                              masterPw && idx <= createStrength.score
                                ? STRENGTH_COLORS[createStrength.score]
                                : undefined,
                          }}
                        />
                      ))}
                    </div>
                    {masterPw && (
                      <div className="row-between" style={{ marginTop: 4 }}>
                        <span
                          style={{
                            fontSize: 12,
                            fontWeight: 600,
                            color: STRENGTH_COLORS[createStrength.score],
                          }}
                        >
                          {t.strengthLabels[createStrength.score]}
                        </span>
                        <span className="muted">
                          {createStrength.crackTimeDisplay}
                        </span>
                      </div>
                    )}
                  </div>
                  <input
                    type="password"
                    className="input mono"
                    placeholder={t.confirmPassword}
                    value={confirmPw}
                    onChange={(e) => setConfirmPw(e.target.value)}
                  />
                  <div className="warning-card">{t.warningNoReset}</div>
                </>
              )}

              {authError && <p className="error-text">{authError}</p>}

              <button
                className="btn btn-primary"
                disabled={busy}
                onClick={() =>
                  void (snapshot.hasVault ? handleUnlock() : handleCreateVault())
                }
              >
                {snapshot.hasVault ? t.unlockBtn : t.createVaultBtn}
              </button>

              {!snapshot.hasVault ? (
                <button
                  className="btn btn-outline"
                  disabled={busy}
                  onClick={() => setShowCreateForm(false)}
                >
                  {locale === 'bn'
                    ? '← QR কোড লগইনে ফিরে যান'
                    : '← Back to QR Login'}
                </button>
              ) : (
                <button
                  className="btn btn-outline"
                  disabled={busy}
                  onClick={() => setShowQrOnLocked(true)}
                >
                  {locale === 'bn'
                    ? '📱 QR কোড দিয়ে লগইন করুন'
                    : '📱 Log in with QR Code'}
                </button>
              )}
            </>
          )}

          {!snapshot.hasVault && (
            <>
              <button
                className="btn btn-outline"
                disabled={busy}
                onClick={() => setShowImportJson((v) => !v)}
              >
                {t.importVaultJson}
              </button>
              {showImportJson && (
                <div className="card" style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
                  <textarea
                    className="input mono"
                    rows={3}
                    placeholder={t.importVaultPlaceholder}
                    value={importJsonText}
                    onChange={(e) => setImportJsonText(e.target.value)}
                  />
                  <button
                    className="btn btn-primary btn-sm"
                    onClick={async () => {
                      const res = await sendRuntime<PopupStateSnapshot>({
                        type: 'IMPORT_ENCRYPTED_VAULT',
                        envelopeJson: importJsonText,
                      });
                      if (res.ok && res.data) {
                        setSnapshot(res.data);
                        setShowImportJson(false);
                        setImportJsonText('');
                        showToast(t.vaultImportedNotice);
                      } else {
                        setAuthError(t.invalidVaultJson);
                      }
                    }}
                  >
                    {t.saveBtn}
                  </button>
                </div>
              )}
            </>
          )}

          <p className="muted" style={{ textAlign: 'center', marginTop: 'auto' }}>
            {t.footer}
          </p>
        </main>
      </div>
    );
  }

  const genStrength = evaluatePasswordStrength(generated);

  return (
    <div className="app-shell">
      <header className="header">
        <div className="brand">
          <img src="./icons/talachabi.svg" width={22} height={22} alt="" />
          <span>{t.appName}</span>
        </div>
        <div className="row">
          <button
            className="btn btn-outline btn-sm"
            onClick={() => {
              setNewUrl(activeTabInfo?.url ?? '');
              setAddingLogin((v) => !v);
              setTab('vault');
            }}
          >
            +
          </button>
          <button
            className="btn btn-outline btn-sm"
            onClick={async () => {
              const res = await sendRuntime<PopupStateSnapshot>({
                type: 'LOCK_VAULT',
              });
              if (res.ok && res.data) setSnapshot(res.data);
            }}
          >
            {t.lockBtn}
          </button>
        </div>
      </header>

      <main className="content">
        {tab === 'vault' && (
          <>
            {snapshot.pendingSave && (
              <div className="banner-save">
                <strong style={{ fontSize: 13 }}>{t.savePromptTitle}</strong>
                <span className="muted">
                  {snapshot.pendingSave.hostname} — {snapshot.pendingSave.username}
                </span>
                <div className="row">
                  <button
                    className="btn btn-primary btn-sm"
                    onClick={() => void handleSaveCaptured()}
                  >
                    {t.saveBtn}
                  </button>
                  <button
                    className="btn btn-outline btn-sm"
                    onClick={async () => {
                      const res = await sendRuntime<PopupStateSnapshot>({
                        type: 'DISMISS_PENDING_SAVE',
                      });
                      if (res.ok && res.data) setSnapshot(res.data);
                    }}
                  >
                    {t.dismissBtn}
                  </button>
                </div>
              </div>
            )}

            {addingLogin && (
              <div className="card" style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
                <strong>{t.addLoginTitle}</strong>
                <input
                  className="input"
                  placeholder={t.titleLabel}
                  value={newTitle}
                  onChange={(e) => setNewTitle(e.target.value)}
                />
                <input
                  className="input"
                  placeholder={t.usernameLabel}
                  value={newUsername}
                  onChange={(e) => setNewUsername(e.target.value)}
                />
                <input
                  type="password"
                  className="input mono"
                  placeholder={t.passwordLabel}
                  value={newPassword}
                  onChange={(e) => setNewPassword(e.target.value)}
                />
                <input
                  className="input"
                  placeholder={t.urlLabel}
                  value={newUrl}
                  onChange={(e) => setNewUrl(e.target.value)}
                />
                <div className="row">
                  <button
                    className="btn btn-primary btn-sm"
                    onClick={() => void handleSaveNewLogin()}
                  >
                    {t.saveBtn}
                  </button>
                  <button
                    className="btn btn-outline btn-sm"
                    onClick={() => setAddingLogin(false)}
                  >
                    {t.dismissBtn}
                  </button>
                </div>
              </div>
            )}

            <input
              className="input"
              placeholder={t.searchPlaceholder}
              value={search}
              onChange={(e) => setSearch(e.target.value)}
            />

            {matchedForTab.length > 0 && !search && (
              <>
                <span className="muted">{t.matchingThisSite}</span>
                {matchedForTab.map((item) => (
                  <div key={`match-${item.id}`} className="item-row">
                    <div className="row" style={{ minWidth: 0 }}>
                      <div className="avatar">
                        {(item.title[0] ?? '?').toUpperCase()}
                      </div>
                      <div style={{ minWidth: 0 }}>
                        <div style={{ fontWeight: 600 }}>{item.title}</div>
                        <div className="muted">{item.login?.username ?? ''}</div>
                      </div>
                    </div>
                    <div className="row">
                      <button
                        className="btn btn-primary btn-sm"
                        style={{ width: 'auto' }}
                        onClick={() => void handleFill(item)}
                      >
                        {t.fillBtn}
                      </button>
                      {item.login?.password && (
                        <button
                          className="btn btn-outline btn-sm"
                          onClick={() => void copySecret(item.login!.password)}
                        >
                          {t.copyBtn}
                        </button>
                      )}
                    </div>
                  </div>
                ))}
              </>
            )}

            <span className="muted">{t.allLogins}</span>
            {filteredItems.length === 0 ? (
              <p className="muted" style={{ textAlign: 'center', padding: 20 }}>
                {snapshot.items.length === 0 ? t.emptyVault : t.noMatches}
              </p>
            ) : (
              filteredItems.map((item) => (
                <div key={item.id} className="item-row">
                  <div className="row" style={{ minWidth: 0 }}>
                    <div className="avatar">
                      {(item.title[0] ?? '?').toUpperCase()}
                    </div>
                    <div style={{ minWidth: 0 }}>
                      <div style={{ fontWeight: 600 }}>{item.title}</div>
                      <div className="muted">{item.login?.username ?? ''}</div>
                    </div>
                  </div>
                  {item.login?.password && (
                    <button
                      className="btn btn-outline btn-sm"
                      onClick={() => void copySecret(item.login!.password)}
                    >
                      {t.copyBtn}
                    </button>
                  )}
                </div>
              ))
            )}
          </>
        )}

        {tab === 'generator' && (
          <>
            <div className="card">
              <div
                className="mono"
                style={{
                  fontSize: 16,
                  textAlign: 'center',
                  wordBreak: 'break-all',
                  padding: '8px 4px',
                }}
              >
                {generated}
              </div>
              <div className="strength-bars">
                {[0, 1, 2, 3, 4].map((idx) => (
                  <div
                    key={idx}
                    className="strength-seg"
                    style={{
                      background:
                        idx <= genStrength.score
                          ? STRENGTH_COLORS[genStrength.score]
                          : undefined,
                    }}
                  />
                ))}
              </div>
              <div className="row-between" style={{ marginTop: 6 }}>
                <span
                  style={{
                    fontSize: 12,
                    fontWeight: 600,
                    color: STRENGTH_COLORS[genStrength.score],
                  }}
                >
                  {t.strengthLabels[genStrength.score]}
                </span>
                <span className="muted">{genStrength.crackTimeDisplay}</span>
              </div>
              <div className="row" style={{ marginTop: 10 }}>
                <button
                  className="btn btn-outline btn-sm"
                  style={{ flex: 1 }}
                  onClick={() => void regenerate()}
                >
                  {t.regenerate}
                </button>
                <button
                  className="btn btn-primary btn-sm"
                  style={{ flex: 1 }}
                  onClick={() => void copySecret(generated)}
                >
                  {t.copyBtn}
                </button>
              </div>
            </div>

            <div className="row">
              <button
                className={`btn btn-sm ${genMode === 'password' ? 'btn-primary' : 'btn-outline'}`}
                style={{ flex: 1 }}
                onClick={() => setGenMode('password')}
              >
                {t.modePassword}
              </button>
              <button
                className={`btn btn-sm ${genMode === 'passphrase' ? 'btn-primary' : 'btn-outline'}`}
                style={{ flex: 1 }}
                onClick={() => setGenMode('passphrase')}
              >
                {t.modePassphrase}
              </button>
            </div>

            {genMode === 'password' ? (
              <div className="card" style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
                <div className="row-between">
                  <span>{t.lengthLabel}</span>
                  <strong className="mono">{pwOpts.length}</strong>
                </div>
                <input
                  type="range"
                  min={8}
                  max={64}
                  value={pwOpts.length}
                  onChange={(e) =>
                    setPwOpts({ ...pwOpts, length: Number(e.target.value) })
                  }
                />
                {(
                  [
                    ['uppercase', t.uppercase],
                    ['lowercase', t.lowercase],
                    ['digits', t.numbers],
                    ['symbols', t.symbols],
                    ['avoidAmbiguous', t.avoidAmbiguous],
                  ] as const
                ).map(([key, label]) => (
                  <label key={key} className="row-between">
                    <span>{label}</span>
                    <input
                      type="checkbox"
                      checked={pwOpts[key]}
                      onChange={(e) =>
                        setPwOpts({ ...pwOpts, [key]: e.target.checked })
                      }
                    />
                  </label>
                ))}
              </div>
            ) : (
              <div className="card" style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
                <div className="row-between">
                  <span>{t.wordsLabel}</span>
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
              </div>
            )}
          </>
        )}

        {tab === 'settings' && (
          <>
            <div className="card" style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
              <strong>{t.syncSection}</strong>
              <span className="muted">
                {snapshot.accountEmail
                  ? `${snapshot.accountEmail} • ${syncLabel(snapshot.syncState)}${
                      snapshot.syncState === 'error' && snapshot.syncErrorCode
                        ? ` (${snapshot.syncErrorCode})`
                        : ''
                    }`
                  : t.localOnly}
              </span>
              {!snapshot.accountEmail ? (
                <button
                  className="btn btn-primary btn-sm"
                  onClick={async () => {
                    const res = await sendRuntime<PopupStateSnapshot>({
                      type: 'SIGN_IN_GOOGLE',
                    });
                    if (res.ok && res.data) {
                      setSnapshot(res.data);
                    } else {
                      showToast(t.syncError);
                    }
                  }}
                >
                  {t.signInGoogle}
                </button>
              ) : (
                <div className="row">
                  <button
                    className="btn btn-outline btn-sm"
                    style={{ flex: 1 }}
                    onClick={async () => {
                      const res = await sendRuntime<PopupStateSnapshot>({
                        type: 'SYNC_NOW',
                      });
                      if (res.ok && res.data) setSnapshot(res.data);
                    }}
                  >
                    {t.syncNow}
                  </button>
                  <button
                    className="btn btn-outline btn-sm"
                    style={{ flex: 1, color: 'var(--danger)' }}
                    onClick={async () => {
                      const res = await sendRuntime<PopupStateSnapshot>({
                        type: 'SIGN_OUT_GOOGLE',
                      });
                      if (res.ok && res.data) setSnapshot(res.data);
                    }}
                  >
                    {t.signOut}
                  </button>
                </div>
              )}
              <details style={{ marginTop: 4 }}>
                <summary className="muted" style={{ fontSize: 11, cursor: 'pointer' }}>
                  {t.oauthClientIdLabel}
                </summary>
                <div className="row" style={{ marginTop: 6 }}>
                  <input
                    className="input mono"
                    style={{ fontSize: 11, padding: '6px 8px', flex: 1 }}
                    placeholder="xxxx.apps.googleusercontent.com"
                    value={oauthClientInput}
                    onChange={(e) => setOauthClientInput(e.target.value)}
                  />
                  <button
                    className="btn btn-outline btn-sm"
                    onClick={async () => {
                      const res = await sendRuntime<PopupStateSnapshot>({
                        type: 'SET_OAUTH_CLIENT_ID',
                        clientId: oauthClientInput,
                      });
                      if (res.ok && res.data) {
                        setSnapshot(res.data);
                        showToast(t.saveBtn);
                      }
                    }}
                  >
                    {t.saveBtn}
                  </button>
                </div>
              </details>
              <button
                className="btn btn-outline btn-sm"
                onClick={async () => {
                  const res = await sendRuntime<string>({
                    type: 'EXPORT_ENCRYPTED_VAULT',
                  });
                  if (res.ok && res.data) {
                    await copySecret(res.data);
                  }
                }}
              >
                {t.exportVaultJson}
              </button>
            </div>

            <div className="card" style={{ display: 'flex', flexDirection: 'column', gap: 10 }}>
              <label className="row-between">
                <span>{t.autoLockLabel}</span>
                <select
                  className="input"
                  style={{ width: 100, padding: '6px 8px' }}
                  value={snapshot.settings.autoLockMinutes}
                  onChange={(e) =>
                    void updateSettings({
                      autoLockMinutes: Number(
                        e.target.value,
                      ) as ExtensionSettings['autoLockMinutes'],
                    })
                  }
                >
                  <option value={1}>1</option>
                  <option value={5}>5</option>
                  <option value={15}>15</option>
                  <option value={30}>30</option>
                </select>
              </label>

              <label className="row-between">
                <span>{t.themeLabel}</span>
                <select
                  className="input"
                  style={{ width: 100, padding: '6px 8px' }}
                  value={snapshot.settings.theme}
                  onChange={(e) =>
                    void updateSettings({
                      theme: e.target.value as 'dark' | 'light',
                    })
                  }
                >
                  <option value="dark">Dark</option>
                  <option value="light">Light</option>
                </select>
              </label>

              <label className="row-between">
                <span>{t.languageLabel}</span>
                <select
                  className="input"
                  style={{ width: 100, padding: '6px 8px' }}
                  value={snapshot.settings.locale}
                  onChange={(e) =>
                    void updateSettings({
                      locale: e.target.value as 'en' | 'bn',
                    })
                  }
                >
                  <option value="en">English</option>
                  <option value="bn">বাংলা</option>
                </select>
              </label>
            </div>

            <p className="muted" style={{ textAlign: 'center', marginTop: 'auto' }}>
              {t.footer}
            </p>
          </>
        )}
      </main>

      {toast && <div className="toast">{toast}</div>}

      <nav className="nav-bar">
        <button
          className={`nav-btn ${tab === 'vault' ? 'active' : ''}`}
          onClick={() => setTab('vault')}
        >
          {t.tabVault}
        </button>
        <button
          className={`nav-btn ${tab === 'generator' ? 'active' : ''}`}
          onClick={() => setTab('generator')}
        >
          {t.tabGenerator}
        </button>
        <button
          className={`nav-btn ${tab === 'settings' ? 'active' : ''}`}
          onClick={() => setTab('settings')}
        >
          {t.tabSettings}
        </button>
      </nav>
    </div>
  );
}
