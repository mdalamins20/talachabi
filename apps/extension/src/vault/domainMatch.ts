import type { VaultItem } from './types';

const MULTI_PART_SUFFIXES = new Set([
  'co.uk',
  'org.uk',
  'ac.uk',
  'gov.uk',
  'com.bd',
  'net.bd',
  'org.bd',
  'edu.bd',
  'gov.bd',
  'ac.bd',
  'com.au',
  'net.au',
  'org.au',
  'co.in',
  'net.in',
  'org.in',
  'co.jp',
  'ne.jp',
  'or.jp',
  'com.br',
  'com.sg',
  'com.my',
  'com.pk',
  'com.tr',
  'co.nz',
  'co.za',
  'co.kr',
  'co.id',
  'com.cn',
  'com.hk',
  'com.tw',
  'com.mx',
  'com.ar',
  'co.il',
  'com.vn',
  'com.ph',
  'co.th',
  // Multi-tenant hosting platforms (PSL private suffixes)
  'web.app',
  'firebaseapp.com',
  'github.io',
  'gitlab.io',
  'vercel.app',
  'netlify.app',
  'pages.dev',
  'workers.dev',
  'herokuapp.com',
  'appspot.com',
  'azurewebsites.net',
  'cloudfront.net',
  'blogspot.com',
  'fly.dev',
  'onrender.com',
  'railway.app',
  'repl.co',
  's3.amazonaws.com',
]);

export function normalizeHost(raw: string | null | undefined): string | null {
  if (!raw) return null;
  const trimmed = raw.trim().toLowerCase();
  if (!trimmed || trimmed.startsWith('androidapp://')) return null;

  let parsed: URL | null = null;
  try {
    parsed = new URL(trimmed);
  } catch {
    try {
      parsed = new URL(`https://${trimmed}`);
    } catch {
      return null;
    }
  }

  let host = parsed.hostname.toLowerCase();
  if (host.endsWith('.')) host = host.slice(0, -1);
  if (!host || host.includes(' ')) return null;
  if (host === 'localhost') return host;
  if (!host.includes('.')) return null;
  return host;
}

/**
 * Computes exact registrable domain (eTLD+1) identical to Dart `AutofillMatcher`.
 */
export function registrableDomain(raw: string | null | undefined): string | null {
  const host = normalizeHost(raw);
  if (!host) return null;
  if (host === 'localhost' || /^\d{1,3}(\.\d{1,3}){3}$/.test(host)) {
    return host;
  }

  const parts = host.split('.');
  if (parts.length <= 2) return host;

  const lastTwo = `${parts[parts.length - 2]}.${parts[parts.length - 1]}`;
  if (MULTI_PART_SUFFIXES.has(lastTwo)) {
    if (parts.length < 3) return null;
    return `${parts[parts.length - 3]}.${lastTwo}`;
  }
  return lastTwo;
}

export function domainsMatch(
  a: string | null | undefined,
  b: string | null | undefined,
): boolean {
  const regA = registrableDomain(a);
  const regB = registrableDomain(b);
  if (!regA || !regB) return false;
  return regA === regB;
}

/**
 * Verifies a frame is safe to autofill:
 * 1. Must be HTTPS or localhost (never insecure HTTP production sites).
 * 2. Never fill inside cross-origin iframes (`isTopFrame` must be true or exact same origin).
 * 3. Current frame hostname must match the credential's registrable domain.
 */
export function isSafeFrameForFill(params: {
  frameUrl: string;
  topOrigin: string | null;
  isTopFrame: boolean;
  expectedDomain: string;
}): boolean {
  let url: URL;
  try {
    url = new URL(params.frameUrl);
  } catch {
    return false;
  }

  const isLocalhost =
    url.hostname === 'localhost' || url.hostname === '127.0.0.1';
  if (url.protocol !== 'https:' && !isLocalhost) {
    return false;
  }

  // Strict cross-origin iframe block (Spec Phase 4).
  if (!params.isTopFrame) {
    if (!params.topOrigin || params.topOrigin !== url.origin) {
      return false;
    }
  }

  return domainsMatch(url.hostname, params.expectedDomain);
}

export function findMatchingLoginsForUrl(
  items: readonly VaultItem[],
  pageUrl: string | null | undefined,
): VaultItem[] {
  const targetHost = normalizeHost(pageUrl);
  if (!targetHost) return [];

  const exact: VaultItem[] = [];
  const reg: VaultItem[] = [];

  for (const item of items) {
    if (item.deleted || item.type !== 'login' || !item.login) continue;
    let isExact = false;
    let isReg = false;

    for (const u of item.login.urls) {
      const itemHost = normalizeHost(u);
      if (!itemHost) continue;
      if (itemHost === targetHost) {
        isExact = true;
        break;
      }
      if (domainsMatch(itemHost, targetHost)) {
        isReg = true;
      }
    }

    if (isExact) exact.push(item);
    else if (isReg) reg.push(item);
  }

  return [...exact, ...reg];
}
