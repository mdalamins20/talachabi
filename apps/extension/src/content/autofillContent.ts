import { isSafeFrameForFill, registrableDomain } from '../vault/domainMatch';
import type {
  ContentFillMessage,
  PageAutofillStatus,
  PendingSaveCandidate,
  RuntimeRequest,
  RuntimeResponse,
} from '../shared/messages';

const LAST_ID_STORAGE_KEY = '__talachabi_last_login_id_v1';
const LAST_ID_TTL_MS = 10 * 60 * 1000;

/** Recursively collects <input> elements across Document and open Shadow DOM roots. */
function queryAllInputsDeep(root: Document | HTMLElement | ShadowRoot): HTMLInputElement[] {
  const results: HTMLInputElement[] = [];
  const visit = (node: Document | HTMLElement | ShadowRoot) => {
    node.querySelectorAll('input').forEach((el) => {
      if (el instanceof HTMLInputElement) results.push(el);
    });
    node.querySelectorAll('*').forEach((el) => {
      if (el.shadowRoot) visit(el.shadowRoot);
    });
  };
  visit(root);
  return results;
}

function cleanSiteTitle(): string {
  const host = window.location.hostname.replace(/^www\./i, '');
  const docTitle = (document.title || '').trim();
  if (docTitle && docTitle.length <= 42 && !/^(sign in|log in|login|register)$/i.test(docTitle)) {
    return docTitle;
  }
  return host || window.location.hostname;
}

function getTopOriginSafely(): string | null {
  try {
    return window.top?.location.origin ?? null;
  } catch {
    return null;
  }
}

function sendBg<T = unknown>(req: RuntimeRequest): Promise<RuntimeResponse<T>> {
  return new Promise((resolve) => {
    try {
      chrome.runtime.sendMessage(req, (res: RuntimeResponse<T>) => {
        if (chrome.runtime.lastError || !res) {
          resolve({ ok: false, error: 'runtime_unavailable' });
          return;
        }
        resolve(res);
      });
    } catch {
      resolve({ ok: false, error: 'runtime_unavailable' });
    }
  });
}

function setNativeInputValue(input: HTMLInputElement, value: string): void {
  input.focus();
  const proto = HTMLInputElement.prototype;
  const descriptor = Object.getOwnPropertyDescriptor(proto, 'value');
  if (descriptor?.set) {
    descriptor.set.call(input, value);
  } else {
    input.value = value;
  }
  input.dispatchEvent(new Event('input', { bubbles: true }));
  input.dispatchEvent(new Event('change', { bubbles: true }));
}

function isVisibleInput(el: HTMLInputElement): boolean {
  if (el.disabled || el.readOnly) return false;
  const rect = el.getBoundingClientRect();
  if (rect.width < 24 || rect.height < 16) return false;
  const style = window.getComputedStyle(el);
  return (
    style.display !== 'none' &&
    style.visibility !== 'hidden' &&
    style.opacity !== '0'
  );
}

function isNonIdentifierInput(el: HTMLInputElement): boolean {
  const t = (el.type || 'text').toLowerCase();
  if (
    t === 'hidden' ||
    t === 'checkbox' ||
    t === 'radio' ||
    t === 'submit' ||
    t === 'button' ||
    t === 'file' ||
    t === 'date' ||
    t === 'search' ||
    t === 'password'
  ) {
    return true;
  }
  const meta = `${el.name} ${el.id} ${el.placeholder} ${el.autocomplete}`.toLowerCase();
  return /search|captcha|otp|totp|2fa|verification|coupon|promo/i.test(meta);
}

function isIdentifierLikeInput(el: HTMLInputElement): boolean {
  if (isNonIdentifierInput(el)) return false;
  const t = (el.type || 'text').toLowerCase();
  if (t === 'email' || t === 'tel') return true;
  const ac = (el.autocomplete || '').toLowerCase();
  if (ac.includes('username') || ac.includes('email') || ac.includes('tel')) {
    return true;
  }
  const meta = `${el.name} ${el.id} ${el.placeholder} ${el.getAttribute('aria-label') ?? ''}`.toLowerCase();
  return /user|email|e-mail|mail|phone|mobile|login|account|identifier|member|uid|id\b/i.test(
    meta,
  );
}

function findLoginInputs(root: Document | HTMLFormElement | HTMLElement): {
  usernameInput: HTMLInputElement | null;
  passwordInput: HTMLInputElement | null;
} {
  const inputs = queryAllInputsDeep(root).filter(isVisibleInput);
  const passwordInput =
    inputs.find((i) => i.type === 'password' && i.value.length > 0) ??
    inputs.find((i) => i.type === 'password') ??
    null;

  let usernameInput: HTMLInputElement | null = null;
  if (passwordInput) {
    const pwIndex = inputs.indexOf(passwordInput);
    // Prefer a filled identifier input before the password field.
    for (let i = pwIndex - 1; i >= 0; i--) {
      if (isIdentifierLikeInput(inputs[i]) && inputs[i].value.trim().length > 0) {
        usernameInput = inputs[i];
        break;
      }
    }
    if (!usernameInput) {
      for (let i = pwIndex - 1; i >= 0; i--) {
        if (isIdentifierLikeInput(inputs[i])) {
          usernameInput = inputs[i];
          break;
        }
      }
    }
    // Fallback: ANY non-search/non-OTP visible text/email/tel/number input before password.
    if (!usernameInput) {
      for (let i = pwIndex - 1; i >= 0; i--) {
        const candidate = inputs[i];
        const t = (candidate.type || 'text').toLowerCase();
        if (
          !isNonIdentifierInput(candidate) &&
          (t === 'text' || t === 'email' || t === 'tel' || t === 'number')
        ) {
          usernameInput = candidate;
          break;
        }
      }
    }
  } else {
    usernameInput = inputs.find(isIdentifierLikeInput) ?? null;
  }

  return { usernameInput, passwordInput };
}

// Track email / phone / username across multi-step logins (e.g., Google / Microsoft).
function rememberIdentifier(val: string): void {
  const clean = val.trim();
  if (!clean || clean.length > 200) return;
  try {
    sessionStorage.setItem(
      LAST_ID_STORAGE_KEY,
      JSON.stringify({ value: clean, ts: Date.now() }),
    );
  } catch {
    // Ignore restricted storage contexts.
  }
}

function recallRecentIdentifier(): string {
  try {
    const raw = sessionStorage.getItem(LAST_ID_STORAGE_KEY);
    if (!raw) return '';
    const parsed = JSON.parse(raw) as { value?: string; ts?: number };
    if (
      parsed.value &&
      parsed.ts &&
      Date.now() - parsed.ts <= LAST_ID_TTL_MS
    ) {
      return parsed.value;
    }
  } catch {
    // Ignore storage read errors.
  }
  return '';
}

document.addEventListener(
  'input',
  (event) => {
    if (window !== window.top) return;
    const target = event.target;
    if (!(target instanceof HTMLInputElement)) return;
    const val = target.value.trim();
    if (val.length >= 2 && !isNonIdentifierInput(target)) {
      rememberIdentifier(val);
    }
  },
  true,
);

// Listen for explicit user-triggered FILL requests from the Service Worker (Popup).
chrome.runtime.onMessage.addListener(
  (message: ContentFillMessage, _sender, sendResponse) => {
    if (message?.type !== 'TALACHABI_FILL_FORM') return false;

    const safe = isSafeFrameForFill({
      frameUrl: window.location.href,
      topOrigin: getTopOriginSafely(),
      isTopFrame: window === window.top,
      expectedDomain: message.expectedDomain,
    });
    if (!safe) {
      sendResponse({ ok: false, error: 'unsafe_frame' });
      return false;
    }

    const { usernameInput, passwordInput } = findLoginInputs(document);
    if (!usernameInput && !passwordInput) {
      sendResponse({ ok: false, error: 'no_fields' });
      return false;
    }

    if (usernameInput && message.username) {
      setNativeInputValue(usernameInput, message.username);
      rememberIdentifier(message.username);
    }
    if (passwordInput && message.password) {
      setNativeInputValue(passwordInput, message.password);
    }

    sendResponse({ ok: true });
    return false;
  },
);

// ============================================================================
// 1) SHADOW-DOM IN-PAGE SAVE BANNER (NO MASTER PASSWORD REQUIRED TO SAVE!)
// ============================================================================
let lastCapturedFingerprint = '';
let activeSaveHost: HTMLElement | null = null;

function dismissSaveBanner(): void {
  if (activeSaveHost) {
    activeSaveHost.remove();
    activeSaveHost = null;
  }
}

function showInPageSaveBanner(params: {
  hostname: string;
  url: string;
  username: string;
  password: string;
}): void {
  if (window !== window.top) return;
  dismissSaveBanner();

  const host = document.createElement('div');
  host.id = 'talachabi-save-banner-host';
  host.style.cssText =
    'position:fixed;top:16px;right:16px;z-index:2147483647;font-family:system-ui,-apple-system,sans-serif;';
  const shadow = host.attachShadow({ mode: 'closed' });

  const style = document.createElement('style');
  style.textContent = `
    .tc-box {
      width: 332px;
      background: #161B22;
      color: #E8ECF1;
      border: 1px solid #2A3340;
      border-top: 3px solid #F2B134;
      border-radius: 14px;
      padding: 14px 16px;
      box-shadow: 0 18px 48px rgba(0,0,0,0.55);
      box-sizing: border-box;
    }
    .tc-head { display:flex; align-items:center; justify-content:space-between; margin-bottom:10px; }
    .tc-brand { display:flex; align-items:center; gap:8px; font-weight:700; font-size:14px; color:#F2B134; }
    .tc-close { background:none; border:none; color:#98A2B3; cursor:pointer; font-size:18px; line-height:1; padding:2px 6px; }
    .tc-label { font-size:11px; color:#98A2B3; margin-bottom:3px; display:block; }
    .tc-in {
      width:100%; box-sizing:border-box; padding:7px 10px; margin-bottom:8px;
      background:#0E1116; color:#E8ECF1; border:1px solid #2A3340; border-radius:8px;
      font-size:13px; outline:none;
    }
    .tc-in:focus { border-color:#F2B134; }
    .tc-actions { display:flex; gap:8px; margin-top:4px; }
    .tc-btn {
      flex:1; padding:9px 12px; border-radius:9px; font-size:13px; font-weight:700;
      cursor:pointer; border:1px solid transparent;
    }
    .tc-save { background:#F2B134; color:#1A1405; }
    .tc-save:hover { filter:brightness(1.05); }
    .tc-cancel { background:#1F2630; color:#E8ECF1; border-color:#2A3340; }
    .tc-status { font-size:12px; color:#3DD68C; margin-top:6px; font-weight:600; }
  `;

  const box = document.createElement('div');
  box.className = 'tc-box';

  const head = document.createElement('div');
  head.className = 'tc-head';
  const brand = document.createElement('div');
  brand.className = 'tc-brand';
  brand.textContent = '🔒 Save to Talachabi?';
  const closeBtn = document.createElement('button');
  closeBtn.className = 'tc-close';
  closeBtn.type = 'button';
  closeBtn.textContent = '×';
  closeBtn.addEventListener('click', dismissSaveBanner);
  head.append(brand, closeBtn);

  const titleLabel = document.createElement('label');
  titleLabel.className = 'tc-label';
  titleLabel.textContent = 'Site';
  const titleInput = document.createElement('input');
  titleInput.className = 'tc-in';
  titleInput.value = params.hostname;

  const userLabel = document.createElement('label');
  userLabel.className = 'tc-label';
  userLabel.textContent = 'Email / Phone / Username';
  const userInput = document.createElement('input');
  userInput.className = 'tc-in';
  userInput.value = params.username;

  const statusEl = document.createElement('div');
  statusEl.className = 'tc-status';

  const actions = document.createElement('div');
  actions.className = 'tc-actions';
  const saveBtn = document.createElement('button');
  saveBtn.className = 'tc-btn tc-save';
  saveBtn.type = 'button';
  saveBtn.textContent = 'Save Password';

  const cancelBtn = document.createElement('button');
  cancelBtn.className = 'tc-btn tc-cancel';
  cancelBtn.type = 'button';
  cancelBtn.textContent = 'Not now';
  cancelBtn.addEventListener('click', () => {
    void sendBg({ type: 'DISMISS_PENDING_SAVE' });
    dismissSaveBanner();
  });

  saveBtn.addEventListener('click', async () => {
    saveBtn.disabled = true;
    saveBtn.textContent = 'Saving...';
    const res = await sendBg<{ sealed?: boolean; queuedInSession?: boolean }>({
      type: 'QUICK_SAVE_LOGIN',
      title: titleInput.value.trim() || params.hostname,
      username: userInput.value.trim(),
      password: params.password,
      url: params.url,
    });
    if (res.ok) {
      statusEl.style.color = '#3DD68C';
      statusEl.textContent = res.data?.queuedInSession
        ? '✓ Saved! Open Talachabi once to seal & sync.'
        : res.data?.sealed
          ? '✓ Saved encrypted (no password needed). Will sync on next unlock.'
          : '✓ Saved & syncing to your vault!';
      setTimeout(dismissSaveBanner, 1800);
    } else {
      saveBtn.disabled = false;
      saveBtn.textContent = 'Save Password';
      statusEl.style.color = '#F2555A';
      statusEl.textContent =
        res.error === 'runtime_unavailable'
          ? 'Extension was reloaded — refresh this page once and try again.'
          : `Could not save (${res.error || 'unknown'}). Open Talachabi popup.`;
    }
  });

  actions.append(saveBtn, cancelBtn);
  box.append(head, titleLabel, titleInput, userLabel, userInput, actions, statusEl);
  shadow.append(style, box);
  document.documentElement.appendChild(host);
  activeSaveHost = host;
}

function captureCredentialsFromContainer(
  container: Document | HTMLFormElement | HTMLElement,
): void {
  if (window !== window.top) return;
  if (
    window.location.protocol !== 'https:' &&
    window.location.protocol !== 'http:'
  ) {
    return;
  }

  let { usernameInput, passwordInput } = findLoginInputs(container);
  if (!passwordInput && container !== document) {
    ({ usernameInput, passwordInput } = findLoginInputs(document));
  }
  const password = passwordInput?.value ?? '';
  if (!password || password.length < 2) return;

  const username =
    usernameInput?.value.trim() || recallRecentIdentifier();
  const title = cleanSiteTitle();

  const fingerprint = `${window.location.origin}|${username}|${password.length}`;
  if (fingerprint === lastCapturedFingerprint) return;
  lastCapturedFingerprint = fingerprint;

  void sendBg({
    type: 'CAPTURE_SAVE_CANDIDATE',
    origin: window.location.origin,
    hostname: title,
    url: window.location.origin,
    username,
    password,
  });

  showInPageSaveBanner({
    hostname: title,
    url: window.location.origin,
    username,
    password,
  });
}

// Re-display the Save banner on the post-login page if the login form navigated away
// right after submit (just like Google Chrome Password Manager!).
setTimeout(() => {
  if (window !== window.top || activeSaveHost) return;
  void sendBg<PendingSaveCandidate | null>({
    type: 'GET_PENDING_SAVE',
    pageUrl: window.location.href,
  }).then((res) => {
    if (res.ok && res.data && res.data.password && !activeSaveHost) {
      showInPageSaveBanner({
        hostname: res.data.hostname || cleanSiteTitle(),
        url: res.data.url || window.location.origin,
        username: res.data.username || '',
        password: res.data.password,
      });
    }
  });
}, 400);

// Capture 1: Standard HTML <form> submit
document.addEventListener(
  'submit',
  (event) => {
    const target = event.target;
    if (target instanceof HTMLFormElement) {
      captureCredentialsFromContainer(target);
    } else {
      captureCredentialsFromContainer(document);
    }
  },
  true,
);

// Capture 2: Modern SPA submit button click (React / Vue / Next.js without <form> submit)
document.addEventListener(
  'click',
  (event) => {
    if (window !== window.top) return;
    const el = event.target as HTMLElement | null;
    if (!el) return;
    const clickable = el.closest('button, input[type="submit"], [role="button"]');
    if (!clickable) return;
    const form = clickable.closest('form');
    captureCredentialsFromContainer(form ?? document);
  },
  true,
);

// Capture 3: Pressing Enter inside password field
document.addEventListener(
  'keydown',
  (event) => {
    if (window !== window.top || event.key !== 'Enter') return;
    const target = event.target;
    if (target instanceof HTMLInputElement && target.type === 'password') {
      captureCredentialsFromContainer(target.closest('form') ?? document);
    }
  },
  true,
);

// ============================================================================
// 2) INLINE AUTOFILL BADGE + POPOVER (UNLOCK REQUIRED TO FILL SAVED PASSWORDS!)
// ============================================================================
let activePopoverHost: HTMLElement | null = null;
let activeBadgeHost: HTMLElement | null = null;
let currentTargetInput: HTMLInputElement | null = null;

function closeAutofillPopover(): void {
  if (activePopoverHost) {
    activePopoverHost.remove();
    activePopoverHost = null;
  }
}

function removeAutofillBadge(): void {
  if (activeBadgeHost) {
    activeBadgeHost.remove();
    activeBadgeHost = null;
  }
}

async function openAutofillPopoverFor(anchorInput: HTMLInputElement): Promise<void> {
  if (window !== window.top) return;
  closeAutofillPopover();

  const statusRes = await sendBg<PageAutofillStatus>({
    type: 'GET_PAGE_AUTOFILL',
    pageUrl: window.location.href,
  });
  if (!statusRes.ok || !statusRes.data) return;

  const rect = anchorInput.getBoundingClientRect();
  const host = document.createElement('div');
  host.style.cssText = `position:fixed;top:${Math.min(window.innerHeight - 240, rect.bottom + 6)}px;left:${Math.max(8, Math.min(window.innerWidth - 310, rect.left))}px;z-index:2147483647;font-family:system-ui,-apple-system,sans-serif;`;
  const shadow = host.attachShadow({ mode: 'closed' });

  const style = document.createElement('style');
  style.textContent = `
    .tc-pop {
      width: 296px;
      background: #161B22;
      color: #E8ECF1;
      border: 1px solid #2A3340;
      border-radius: 12px;
      padding: 12px;
      box-shadow: 0 16px 40px rgba(0,0,0,0.55);
      box-sizing: border-box;
    }
    .tc-title { display:flex; align-items:center; justify-content:space-between; font-size:13px; font-weight:700; color:#F2B134; margin-bottom:8px; }
    .tc-x { background:none; border:none; color:#98A2B3; cursor:pointer; font-size:16px; }
    .tc-item {
      width:100%; text-align:left; background:#1F2630; color:#E8ECF1;
      border:1px solid #2A3340; border-radius:9px; padding:8px 10px; margin-bottom:6px;
      cursor:pointer; display:flex; flex-direction:column; gap:2px;
    }
    .tc-item:hover { border-color:#F2B134; background:#252E3A; }
    .tc-item strong { font-size:13px; color:#E8ECF1; }
    .tc-item span { font-size:12px; color:#98A2B3; }
    .tc-pw {
      width:100%; box-sizing:border-box; padding:8px 10px; margin-bottom:8px;
      background:#0E1116; color:#E8ECF1; border:1px solid #2A3340; border-radius:8px;
      font-size:13px; outline:none;
    }
    .tc-pw:focus { border-color:#F2B134; }
    .tc-unlock-btn {
      width:100%; padding:8px 12px; border-radius:8px; border:none;
      background:#F2B134; color:#1A1405; font-weight:700; font-size:13px; cursor:pointer;
    }
    .tc-err { color:#F2555A; font-size:12px; margin-top:6px; }
    .tc-empty { color:#98A2B3; font-size:12px; padding:4px 0; }
  `;

  const pop = document.createElement('div');
  pop.className = 'tc-pop';

  const expectedDomain = registrableDomain(window.location.href);
  const fillMatchItem = async (itemId: string) => {
    if (!expectedDomain) return;
    const safe = isSafeFrameForFill({
      frameUrl: window.location.href,
      topOrigin: getTopOriginSafely(),
      isTopFrame: window === window.top,
      expectedDomain,
    });
    if (!safe) return;

    const credRes = await sendBg<{ username: string; password: string }>({
      type: 'GET_FILL_CREDENTIAL_FOR_PAGE',
      itemId,
      pageUrl: window.location.href,
    });
    if (!credRes.ok || !credRes.data) return;

    const root = anchorInput.closest('form') ?? document;
    let { usernameInput, passwordInput } = findLoginInputs(root);
    if (!usernameInput && !passwordInput && root !== document) {
      ({ usernameInput, passwordInput } = findLoginInputs(document));
    }
    if (usernameInput && credRes.data.username) {
      setNativeInputValue(usernameInput, credRes.data.username);
      rememberIdentifier(credRes.data.username);
    } else if (anchorInput.type !== 'password' && credRes.data.username) {
      setNativeInputValue(anchorInput, credRes.data.username);
      rememberIdentifier(credRes.data.username);
    }
    if (passwordInput && credRes.data.password) {
      setNativeInputValue(passwordInput, credRes.data.password);
    }
    closeAutofillPopover();
  };

  const renderContent = (data: PageAutofillStatus) => {
    pop.textContent = '';
    const isBn = data.locale === 'bn';

    const header = document.createElement('div');
    header.className = 'tc-title';
    const label = document.createElement('span');
    label.textContent = data.unlocked
      ? (isBn ? '🔒 তালাচাবি অটোফিল' : '🔒 Talachabi Autofill')
      : (isBn ? '🔒 আনলক করুন (অটোফিল)' : '🔒 Unlock Talachabi to Fill');
    const close = document.createElement('button');
    close.className = 'tc-x';
    close.type = 'button';
    close.textContent = '×';
    close.addEventListener('click', closeAutofillPopover);
    header.append(label, close);
    pop.appendChild(header);

    if (!data.hasVault) {
      const msg = document.createElement('div');
      msg.className = 'tc-empty';
      msg.textContent = isBn
        ? 'প্রথমে তালাচাবি এক্সটেনশন খুলে ভল্ট তৈরি বা সিংক করুন।'
        : 'Open the Talachabi extension icon to create or sync your vault.';
      pop.appendChild(msg);
      return;
    }

    if (!data.unlocked) {
      const pwInput = document.createElement('input');
      pwInput.className = 'tc-pw';
      pwInput.type = 'password';
      pwInput.placeholder = isBn ? 'মাস্টার পাসওয়ার্ড দিন' : 'Enter master password';

      const unlockBtn = document.createElement('button');
      unlockBtn.className = 'tc-unlock-btn';
      unlockBtn.type = 'button';
      unlockBtn.textContent = isBn ? 'আনলক করুন' : 'Unlock Vault';

      const errEl = document.createElement('div');
      errEl.className = 'tc-err';

      const doUnlock = async () => {
        if (!pwInput.value) return;
        unlockBtn.disabled = true;
        unlockBtn.textContent = isBn ? 'আনলক হচ্ছে...' : 'Unlocking...';
        errEl.textContent = '';
        const res = await sendBg<PageAutofillStatus>({
          type: 'UNLOCK_FOR_PAGE',
          masterPassword: pwInput.value,
          pageUrl: window.location.href,
        });
        pwInput.value = '';
        if (res.ok && res.data) {
          // Google Password Manager style: if exactly 1 match exists right after unlock,
          // fill it immediately in 1 single step!
          if (res.data.matches.length === 1) {
            await fillMatchItem(res.data.matches[0].id);
            return;
          }
          renderContent(res.data);
        } else {
          unlockBtn.disabled = false;
          unlockBtn.textContent = isBn ? 'আনলক করুন' : 'Unlock Vault';
          errEl.textContent = isBn
            ? 'ভুল মাস্টার পাসওয়ার্ড।'
            : 'Incorrect master password.';
        }
      };

      unlockBtn.addEventListener('click', () => void doUnlock());
      pwInput.addEventListener('keydown', (e) => {
        if (e.key === 'Enter') void doUnlock();
      });

      pop.append(pwInput, unlockBtn, errEl);
      setTimeout(() => pwInput.focus(), 20);
      return;
    }

    if (data.matches.length === 0) {
      const empty = document.createElement('div');
      empty.className = 'tc-empty';
      empty.textContent = isBn
        ? 'এই ওয়েবসাইটের জন্য কোনো সেভ করা লগইন নেই।'
        : 'No saved logins found for this domain.';
      pop.appendChild(empty);
      return;
    }

    data.matches.forEach((m) => {
      const btn = document.createElement('button');
      btn.className = 'tc-item';
      btn.type = 'button';
      const titleEl = document.createElement('strong');
      titleEl.textContent = m.title;
      const userEl = document.createElement('span');
      userEl.textContent = m.username || '(no username)';
      btn.append(titleEl, userEl);

      btn.addEventListener('click', () => void fillMatchItem(m.id));
      pop.appendChild(btn);
    });
  };

  renderContent(statusRes.data);
  shadow.append(style, pop);
  document.documentElement.appendChild(host);
  activePopoverHost = host;
}

function attachBadgeToInput(input: HTMLInputElement): void {
  if (window !== window.top) return;
  removeAutofillBadge();
  currentTargetInput = input;

  const rect = input.getBoundingClientRect();
  if (rect.width < 60 || rect.height < 20) return;

  const host = document.createElement('div');
  host.style.cssText = `position:fixed;top:${rect.top + (rect.height - 24) / 2}px;left:${rect.right - 30}px;z-index:2147483646;`;
  const shadow = host.attachShadow({ mode: 'closed' });
  const btn = document.createElement('button');
  btn.type = 'button';
  btn.title = 'Talachabi Autofill';
  btn.textContent = '🔒';
  btn.style.cssText =
    'width:24px;height:24px;border-radius:6px;border:1px solid #F2B134;background:#161B22;color:#F2B134;font-size:12px;cursor:pointer;display:flex;align-items:center;justify-content:center;padding:0;box-shadow:0 2px 8px rgba(0,0,0,0.35);';
  btn.addEventListener('mousedown', (e) => {
    e.preventDefault();
    void openAutofillPopoverFor(input);
  });
  shadow.appendChild(btn);
  document.documentElement.appendChild(host);
  activeBadgeHost = host;
}

document.addEventListener(
  'focusin',
  (event) => {
    if (window !== window.top) return;
    const target = event.target;
    if (!(target instanceof HTMLInputElement)) return;
    if (
      target.type === 'password' ||
      isIdentifierLikeInput(target)
    ) {
      attachBadgeToInput(target);
      // Google Password Manager style: if vault is already unlocked and has matching
      // logins for this exact domain, open the 1-click suggestion dropdown right away!
      if (!activePopoverHost) {
        void sendBg<PageAutofillStatus>({
          type: 'GET_PAGE_AUTOFILL',
          pageUrl: window.location.href,
        }).then((res) => {
          if (
            res.ok &&
            res.data?.unlocked &&
            res.data.matches.length > 0 &&
            document.activeElement === target &&
            !activePopoverHost
          ) {
            void openAutofillPopoverFor(target);
          }
        });
      }
    }
  },
  true,
);

document.addEventListener('mousedown', (event) => {
  const t = event.target as Node | null;
  if (
    activePopoverHost &&
    t &&
    t !== activePopoverHost &&
    t !== currentTargetInput
  ) {
    closeAutofillPopover();
  }
});

window.addEventListener('scroll', () => {
  if (currentTargetInput && activeBadgeHost) {
    attachBadgeToInput(currentTargetInput);
  }
}, true);
