# Talachabi — AI Agent Build Spec

Open-source, zero-knowledge password manager. Mobile first (Flutter), plus desktop and a Chrome extension. Free, no server of our own.

## 0. How to use this document (read first)

You are an AI coding agent. Build Talachabi phase by phase (Section 6). Rules:

1. Finish one phase completely (code, tests, a short README note) before starting the next.
2. **Never write your own cryptography.** Use libsodium only. No custom ciphers, no homemade KDFs, no `Random()`; use the OS CSPRNG.
3. Never log, print, or persist the master password, derived keys, vault key, or any decrypted item. Not even in debug builds.
4. No analytics, no telemetry, no ad SDKs, no crash reporters that send data. The app talks only to: Google Drive API, Firebase Auth, and (optionally, user-enabled) the HIBP range API.
5. If a requirement is ambiguous, pick the more secure option and leave a `// DECISION:` comment explaining it.
6. Keep the app light: minimal dependencies, no heavy UI packages, target APK under 25 MB.
7. Every phase ends with: unit tests passing, `flutter analyze` clean, and a manual test checklist in `docs/`.

## 1. Product summary

- **Name:** Talachabi (তালাচাবি = lock and key). Tagline: *"Your passwords. Only yours."* / *"আপনার পাসওয়ার্ড, শুধু আপনার।"*
- **Promise:** Zero-knowledge. All encryption happens on the user's device. Google, Firebase, and the developer can never read a password.
- **Free forever:** TOTP codes, breach check, password health report, secure notes, unlimited items, unlimited devices, import/export, emergency recovery key.
- **Languages:** English and Bengali (full localization from day one).
- **License:** AGPL-3.0 or GPL-3.0 (decide in Phase 0 and add LICENSE file).

## 2. Tech stack

| Part | Technology |
| --- | --- |
| Mobile + desktop app | Flutter (Dart), Android first, then iOS, Windows, Linux, macOS |
| Crypto | libsodium (`sodium_libs` in Dart) |
| Chrome extension | TypeScript + React + Vite, Manifest V3, `libsodium-wrappers-sumo` |
| Auth | Firebase Auth (Google, Email link, Apple). Identity only. |
| Cloud storage | Google Drive `appDataFolder` (scope `drive.appdata` only) |
| Local storage | Encrypted vault file + `flutter_secure_storage` for the biometric-wrapped key |
| State management | Riverpod |
| Routing | go\_router |
| Strength meter | zxcvbn port (Dart and TS) |
| Localization | `flutter_localizations` + ARB files (`en`, `bn`) |

**Monorepo layout**

```
talachabi/
  apps/
    mobile/            # Flutter app (also builds desktop)
    extension/         # Chrome MV3 extension (TS)
  packages/
    core_crypto/       # Dart wrapper over libsodium (pure, tested)
    vault_model/       # Item models, serialization, merge logic
    sync_drive/        # Google Drive appDataFolder sync
  docs/
    SECURITY.md  ARCHITECTURE.md  TEST_VECTORS.json
```

The extension must produce byte-identical results to the Dart code. Create `docs/TEST_VECTORS.json` (KDF, encrypt, decrypt cases) and run it in both test suites.

## 3. Security architecture (implement exactly)

### 3.1 Keys

- **Master password** (user memorizes). Never stored, never leaves the device.
- **KEK** = Argon2id(master password, random 16-byte salt). Mobile defaults: memory 64 MiB, iterations 3, parallelism 2. Store params in the vault header so they can be raised later. Benchmark on a low-end phone; unlock should take about 0.5 to 1.5 s.
- **Vault key (VK):** random 32 bytes generated once at vault creation. Encrypts all items.
- **Wrapped VK:** VK encrypted with the KEK using XChaCha20-Poly1305 (random 24-byte nonce).
- **Recovery Key:** random 32 bytes shown once at setup as a 24-word or Base32 code, with a printable PDF. A second copy of VK is wrapped with it. Without the master password or recovery key, data is unrecoverable. Say this clearly in the UI.
- Changing the master password only re-wraps VK. Items are not re-encrypted.
- Wrong master password is detected when AEAD unwrap fails. Add no separate hash.

### 3.2 Vault file format (JSON, versioned)

```
{
  "v": 1,
  "kdf": { "alg": "argon2id", "salt": "b64", "mem": 65536, "iter": 3, "par": 2 },
  "wrappedByPassword": { "nonce": "b64", "ct": "b64" },
  "wrappedByRecovery": { "nonce": "b64", "ct": "b64" },
  "items": [ { "id": "uuid", "rev": 7, "updatedAt": 1730000000, "deleted": false,
               "nonce": "b64", "ct": "b64" } ]
}
```

Each item is one encrypted blob; only `id`, `rev`, `updatedAt`, `deleted` stay in plaintext (needed for sync). Item titles, URLs, and usernames are all inside `ct`. Bind each ciphertext to its item id and version using AEAD associated data.

### 3.3 Memory and device hygiene

- Keep VK in memory only while unlocked. Zero buffers on lock where the platform allows.
- Auto-lock: on app background (configurable 0 s / 30 s / 1 min / 5 min / never-not-allowed-on-mobile), on screen off, after idle timeout.
- Biometric unlock: wrap VK with a key held in Android Keystore / iOS Keychain that requires biometrics. Master password is still required after reboot and after 5 failed attempts or every 7 days.
- Android: `FLAG_SECURE` on all vault screens (blocks screenshots and recents preview). Setting to disable it, default on.
- Clipboard: copy with sensitive flag, auto-clear after 30 s (configurable).
- Failed unlock attempts: exponential delay after 5 tries (local only).
- Root/jailbreak: show a warning, do not block.

### 3.4 Sync with Google Drive

- Sign in with Google requesting scope `https://www.googleapis.com/auth/drive.appdata` only. Firebase Auth alone does not grant Drive access; use the Google Sign-In OAuth flow for the Drive token and Firebase for identity.
- Store one file `talachabi-vault.json` in `appDataFolder` (hidden from the user's normal Drive).
- Sync algorithm: download, decrypt items, merge per item (higher `rev`, tie broken by `updatedAt`; deletions are tombstones), re-encrypt, upload with the Drive file revision/etag check to avoid overwriting a concurrent change. Retry on conflict.
- Works offline: the local encrypted copy is the source of truth; sync runs on unlock, on change (debounced 3 s), and manually.
- **Apple users:** Sign in with Apple has no Drive access. Offer (a) link a Google account only for sync storage, (b) local-only mode with encrypted file backup export. iCloud (CloudKit) is a later phase.
- Show a clear sync status: synced, syncing, offline, error.

### 3.5 Other security features

- Password generator using libsodium random: length 8 to 128, character sets, passphrase mode (wordlist), avoid-ambiguous option.
- Strength meter (zxcvbn): 5 levels, with crack-time estimate and plain-language tips.
- Breach check: HIBP k-anonymity (send only the first 5 chars of the SHA-1 hash). Opt-in toggle, off by default.
- Password health report: weak, reused, old, breached, missing 2FA.
- TOTP (RFC 6238) stored inside item blobs.
- Export: encrypted JSON (Talachabi format) and plain CSV (with a loud warning). Import: Bitwarden JSON/CSV, Chrome CSV, LastPass CSV, 1Password CSV.

## 4. Data model (decrypted item)

Common fields: `id, type, title, folderId, favorite, createdAt, updatedAt, notes, customFields[], passwordHistory[]`

Types:

- **login:** username, password, urls\[\], totpSecret
- **card:** holder, number, expiry, cvv, brand
- **note:** secure text
- **identity:** name, phone, address, NID (optional)
- **wifi:** ssid, password, security
- **api\_key:** name, key, service

Also: Folders (nested one level) and Tags.

## 5. Design system

### 5.1 Principles

Calm, trustworthy, fast. Dark theme is the default; light and system theme are available. Big touch targets (min 48 dp). One primary action per screen. Passwords are always monospaced and masked by default. No clutter, no stock-photo illustrations. Use simple line icons only.

### 5.2 Color tokens

**Dark theme (default)**

| Token | Hex | Use |
| --- | --- | --- |
| `bg` | #0E1116 | App background |
| `surface` | #161B22 | Cards, sheets |
| `surface2` | #1F2630 | Inputs, chips, pressed state |
| `border` | #2A3340 | Dividers, outlines |
| `primary` | #F2B134 | Brass-key gold: main buttons, active tab, focus ring |
| `onPrimary` | #1A1405 | Text on primary |
| `accent` | #2DD4BF | Secondary highlights, TOTP ring, sync OK |
| `text` | #E8ECF1 | Main text |
| `textMuted` | #98A2B3 | Secondary text, hints |
| `success` | #3DD68C | Strong, synced |
| `warning` | #F5A524 | Fair, attention |
| `danger` | #F2555A | Weak, breached, delete |

**Light theme**

| Token | Hex |
| --- | --- |
| `bg` | #F7F8FA |
| `surface` | #FFFFFF |
| `surface2` | #EEF1F5 |
| `border` | #DDE2E9 |
| `primary` | #B7770B (darkened for contrast) |
| `onPrimary` | #FFFFFF |
| `accent` | #0F9F8F |
| `text` | #0F1720 |
| `textMuted` | #5B6778 |
| `success` | #1F9D61 |
| `warning` | #C77700 |
| `danger` | #D1343A |

**Strength scale:** Very weak #F2555A, Weak #F5853F, Fair #F5C542, Strong #7ED957, Very strong #2DD4BF. Never rely on color alone; always show a text label too (accessibility).

Minimum contrast: WCAG AA (4.5:1 for body text). Verify in both themes.

### 5.3 Typography

Bundle fonts inside the app (no network font loading; privacy and offline).

- **UI Latin:** Inter
- **UI Bengali:** Hind Siliguri (use as fallback so Bengali and English look balanced)
- **Passwords, codes, keys:** JetBrains Mono

| Style | Size / weight |
| --- | --- |
| Display (lock screen title) | 28 / 700 |
| Title | 20 / 600 |
| Body | 16 / 400 |
| Label | 14 / 500 |
| Caption | 12 / 400 |
| Password (mono) | 18 / 500, letter-spacing +0.5 |

Bengali text needs line-height 1.5 minimum so matras are not clipped. Respect system font scaling up to 200%.

### 5.4 Shape, spacing, motion

- Spacing scale: 4, 8, 12, 16, 24, 32.
- Radius: 12 (cards, inputs), 16 (bottom sheets), 999 (chips, buttons).
- Elevation: no heavy shadows; use `surface` vs `bg` contrast and 1 px `border`.
- Motion: 150 to 250 ms ease-out. Lock/unlock: the lock icon's shackle opens and closes (the one signature animation). Respect "reduce motion".
- Icons: Lucide-style 1.75 px stroke, 24 dp.
- Logo: a rounded-square padlock whose keyhole is a key silhouette, brass gold on dark navy. Make it as a simple SVG.

## 6. Phases with acceptance criteria

### Phase 0: Setup

Monorepo, LICENSE, SECURITY.md (threat model), CI (analyze + test), theme tokens in code, localization scaffolding, test vectors file. **Done when:** app launches with themed empty screen in English and Bengali.

### Phase 1: Local vault MVP (Android)

- Onboarding (3 short screens) and vault creation: master password with live strength meter, confirm, Recovery Key display + "I saved it" checkbox.
- Unlock screen, biometric unlock, auto-lock, FLAG\_SECURE, clipboard clear.
- Item list with search, favorites, folders. Add/edit/delete login items.
- Password generator (screen and inline button).
- Settings: theme, language, auto-lock, clipboard timeout. **Done when:** vault round-trips encrypt/decrypt, wrong password fails cleanly, all crypto tests pass, nothing sensitive is in logs or in plain files (verify by inspecting app storage).

### Phase 2: Cloud sync

Google sign-in, Firebase Auth, Drive appDataFolder sync, new-device restore flow (sign in, enter master password, vault appears), conflict merge tests, sync status UI. **Done when:** a vault created on device A appears on device B after login + master password, and edits on both merge correctly offline-then-online.

### Phase 3: Autofill (Android)

Android AutofillService + inline suggestions in supported keyboards (Gboard etc.) + accessibility-free design. Match by app package and web domain. Save-new-login prompt. Biometric prompt before filling. **Done when:** logins fill in Chrome and at least 5 popular apps, and nothing fills on a mismatched domain.

### Phase 4: Chrome extension

MV3 popup (unlock, search, copy, fill), content script autofill with domain matching (exact registrable domain, never fill into iframes of other origins), save-password prompt, generator in popup, auto-lock. Google login via `chrome.identity`. Decrypted vault lives only in service worker memory / `storage.session`; never in `storage.local`. **Done when:** extension syncs the same Drive vault and passes the shared test vectors.

### Phase 5: Power features

TOTP, breach check, health report, import/export, secure notes/cards/identity types, passkey groundwork, password history.

### Phase 6: Other platforms

iOS (Credential Provider extension, Apple Sign-In + local/Google storage options), Windows, Linux, macOS builds, desktop keyboard shortcuts.

### Phase 7: Hardening

Third-party security review, reproducible builds, F-Droid release, public threat model, bug bounty page.

## 7. Screen specifications

1. **Splash:** logo on `bg`, 600 ms max.
2. **Onboarding:** 3 slides (Zero-knowledge, Sync via your own Drive, Free and open source). Skip button. Primary "Get started".
3. **Create vault:** master password field (show/hide), strength bar with label, "Use a passphrase" helper, confirm field. Warning card (surface2, warning icon): "We cannot reset your master password."
4. **Recovery Key:** shown in monospace groups of 4, Copy, Save PDF, Print buttons; checkbox gating Continue.
5. **Unlock:** large lock icon, master password field, biometric button, account email in muted text.
6. **Home (bottom nav):** Vault | Generator | Health | Settings. Vault: search bar, filter chips (All, Logins, Cards, Notes, Favorites), grouped list. Row = circular letter avatar (colored from title hash), title, username muted, quick copy icon. FAB (primary gold) adds an item.
7. **Item detail:** fields with copy buttons, password masked with reveal on tap (auto-hide 15 s), TOTP code with countdown ring in `accent`, strength badge, history, edit and delete (confirm dialog).
8. **Add/Edit item:** type selector, fields, inline generator sheet, live strength badge, folder picker.
9. **Generator:** big monospaced preview, length slider, toggles, regenerate, copy, "Use this password".
10. **Health:** score ring, lists for weak / reused / old / breached with tap-to-fix.
11. **Settings:** Security (auto-lock, biometrics, change master password, view recovery key flow), Sync (account, status, sync now, sign out), Appearance, Language, Import/Export, About (version, license, source link, audit status).
12. **Empty and error states:** short friendly text in both languages, one action button.

Bengali strings: write natural Bengali, not literal translations. Keep technical words (Vault = "ভল্ট", Recovery Key = "রিকভারি কী") consistent in one glossary file.

## 8. Quality bar (Definition of Done for every phase)

- Unit tests for crypto, merge, and generator; widget tests for key screens.
- Security checklist in `docs/SECURITY.md` updated.
- No dependency without a one-line justification in `docs/DEPENDENCIES.md`.
- Accessible: TalkBack labels, 48 dp targets, text scaling tested.
- Works fully offline after first login.
- A short changelog entry.

## 9. Things you must NOT do

- Do not add a backend server, database, or any developer-owned cloud storage.
- Do not store the master password or VK in SharedPreferences, plain files, or logs.
- Do not use Google ID tokens or the Firebase UID as encryption keys.
- Do not auto-fill without domain or package matching.
- Do not claim "military grade" in the UI. Say "Zero-knowledge, XChaCha20-Poly1305, Argon2id, open source."
- Do not skip tests to finish faster.

**Start with Phase 0 and Phase 1 only, then stop and report what is done.**
