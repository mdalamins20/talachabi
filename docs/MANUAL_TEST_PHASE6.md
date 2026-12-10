# Manual Test Checklist — Phase 6 (Other Platforms: iOS, Windows, Linux, macOS)

Complete every item below on the respective target OS before tagging a Phase 6 release.

## 1. iOS Runner & AutoFill Credential Provider
- [ ] App launches cleanly on iOS with Dark default theme and EN/BN switching.
- [ ] Switching apps shows the iOS privacy blur overlay (`AppDelegate.swift`) so vault contents do not appear in App Switcher.
- [ ] Copying a password marks the pasteboard `.localOnly = true` (does NOT sync over Universal Clipboard / Handoff) and auto-clears after the configured timeout.
- [ ] Face ID / Touch ID prompt shows the clear `NSFaceIDUsageDescription` message.
- [ ] In **iOS Settings → Passwords → Password Options**, enable **Talachabi AutoFill**.
- [ ] Attempting autofill requires Face ID / Touch ID interaction (never silently fills without authentication) and rejects mismatched domains via `TalachabiDomainMatcher`.

## 2. Apple Sign-In & Storage Options (Spec Section 3.4)
- [ ] Open **Settings → Sync → Sign in with Apple**.
- [ ] Verify warning card clearly explains Sign in with Apple has no Google Drive storage and iCloud is a later phase.
- [ ] Verify both options are clearly presented:
  - **(a) Link Google account for sync storage** — links Google Drive `appDataFolder` while keeping Apple identity and syncs encrypted vault.
  - **(b) Stay Local-only (Export encrypted backup)** — exports encrypted Talachabi JSON backup cleanly.

## 3. Adaptive Desktop Layout & Keyboard Shortcuts (Windows / Linux / macOS)
- [ ] Resize window below `840dp` width → displays bottom `NavigationBar`.
- [ ] Resize window to `>= 840dp` → displays `NavigationRail`; at `>= 1040dp` → expands with labels and Talachabi header.
- [ ] Test every keyboard shortcut (`Ctrl` on Windows/Linux, `⌘` on macOS):
  - `Ctrl/⌘ + F` switches to Vault and focuses Search.
  - `Ctrl/⌘ + N` opens Add Item screen.
  - `Ctrl/⌘ + G` opens Password Generator.
  - `Ctrl/⌘ + ,` opens Settings.
  - `Ctrl/⌘ + S` triggers Sync (when Drive sync is linked).
  - `Ctrl/⌘ + /` or `F1` opens the Keyboard Shortcuts cheat sheet in English & Bengali.
  - `Ctrl/⌘ + L` immediately locks the vault and navigates to the Unlock screen.
- [ ] Verify **Settings → Auto-lock** shows **Never (Desktop only)** on desktop builds, and NEVER shows it on Android/iOS.

## 4. Desktop Native Security Hygiene
- [ ] **Windows:** Capture/screenshot tool sees a black window while Screen Protection is enabled (`WDA_EXCLUDEFROMCAPTURE`); copying a password does NOT appear in `Win + V` Clipboard History.
- [ ] **macOS:** Screen capture sees blank window (`sharingType = .none`); copied secrets are ignored by clipboard history tools (`org.nspasteboard.ConcealedType` + `TransientType`).
- [ ] **Linux:** App launches with dark `#0E1116` background (no white flash) and respects minimum window size (`400x600`).
