import { isSafeFrameForFill } from '../vault/domainMatch';
import type { ContentFillMessage } from '../shared/messages';

function getTopOriginSafely(): string | null {
  try {
    return window.top?.location.origin ?? null;
  } catch {
    // Accessing window.top.location across origins throws SecurityError -> cross-origin iframe!
    return null;
  }
}

function setNativeInputValue(input: HTMLInputElement, value: string): void {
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
  const style = window.getComputedStyle(el);
  return style.display !== 'none' && style.visibility !== 'hidden';
}

function findLoginInputs(root: Document | HTMLFormElement): {
  usernameInput: HTMLInputElement | null;
  passwordInput: HTMLInputElement | null;
} {
  const inputs = Array.from(root.querySelectorAll('input')).filter(isVisibleInput);
  const passwordInput =
    inputs.find((i) => i.type === 'password') ?? null;

  let usernameInput: HTMLInputElement | null = null;
  if (passwordInput) {
    const pwIndex = inputs.indexOf(passwordInput);
    for (let i = pwIndex - 1; i >= 0; i--) {
      const candidate = inputs[i];
      if (
        candidate.type === 'email' ||
        candidate.type === 'text' ||
        candidate.type === 'tel'
      ) {
        usernameInput = candidate;
        break;
      }
    }
  } else {
    usernameInput =
      inputs.find(
        (i) =>
          i.type === 'email' ||
          i.autocomplete === 'username' ||
          /user|email|login/i.test(`${i.name} ${i.id}`),
      ) ?? null;
  }

  return { usernameInput, passwordInput };
}

// Listen for explicit user-triggered FILL requests from the Service Worker.
chrome.runtime.onMessage.addListener(
  (message: ContentFillMessage, _sender, sendResponse) => {
    if (message?.type !== 'TALACHABI_FILL_FORM') return false;

    // Strict origin & cross-origin iframe protection (Spec Phase 4).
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
    }
    if (passwordInput && message.password) {
      setNativeInputValue(passwordInput, message.password);
    }

    sendResponse({ ok: true });
    return false;
  },
);

// Watch top-level HTTPS/localhost form submissions to offer Save-password prompt in popup.
document.addEventListener(
  'submit',
  (event) => {
    if (window !== window.top) return;
    const form = event.target;
    if (!(form instanceof HTMLFormElement)) return;

    const { usernameInput, passwordInput } = findLoginInputs(form);
    const password = passwordInput?.value ?? '';
    const username = usernameInput?.value.trim() ?? '';
    if (!password) return;

    void chrome.runtime.sendMessage({
      type: 'CAPTURE_SAVE_CANDIDATE',
      origin: window.location.origin,
      hostname: window.location.hostname,
      url: window.location.origin,
      username,
      password,
    });
  },
  true,
);
