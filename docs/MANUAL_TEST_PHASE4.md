# Manual Test Checklist — Phase 4 (Chrome Extension MV3)

## 1. Load & Create / Restore Vault
- [ ] Run `cd apps/extension && npm test && npm run build` — verify all Vitest tests (including `docs/TEST_VECTORS.json`) and Vite MV3 build pass cleanly.
- [ ] Load `apps/extension/dist/` via `chrome://extensions/` → **Load unpacked**.
- [ ] Switch popup language between English and বাংলা (verify natural Bengali strings) and toggle Dark/Light theme.
- [ ] Sign in with Google (`chrome.identity`, requesting `drive.appdata` only) → confirm existing vault created on Android downloads from Google Drive and unlocks with the same Master Password.

## 2. Storage Hygiene Audit (DevTools)
- [ ] Open Service Worker DevTools (`chrome://extensions/` → Inspect service worker).
- [ ] Run `await chrome.storage.local.get(null)` → confirm ONLY encrypted `talachabi_encrypted_envelope`, non-sensitive settings, and sync metadata exist — **ZERO** plaintext passwords, titles, usernames, or Vault Key!
- [ ] Lock the vault → run `await chrome.storage.session.get(null)` → confirm `talachabi_session_vk_b64` is immediately wiped!

## 3. Origin-Safe Autofill & Cross-Origin Iframe Protection
- [ ] Navigate to a saved HTTPS site (e.g., `https://github.com/login`) → open Talachabi popup → verify the login appears under **Matching this site**.
- [ ] Click **Fill** → verify username and password fill into the page form cleanly.
- [ ] Navigate to a mismatched/lookalike domain (e.g., `https://example.com`) → verify **Matching this site** does not offer unrelated logins and cannot fill them.
- [ ] Test a page containing a cross-origin iframe → confirm Talachabi never injects into or fills cross-origin iframes (`all_frames: false` + `isSafeFrameForFill`).

## 4. Save-Password Prompt, Generator & Auto-Lock
- [ ] Submit a new login form on an HTTPS site → verify extension badge shows `1` and opening the popup displays the **Save new login?** banner.
- [ ] Click **Save** → verify the login encrypts, saves locally, and syncs to Google Drive `appDataFolder`.
- [ ] Open the **Generator** tab → verify Password & Passphrase generation, live strength bar, and auto-clearing Copy.
- [ ] Set Auto-lock to `1` minute → wait 1 minute → confirm vault auto-locks and wipes `storage.session`.
