# Manual Test Checklist — Phase 1 (Local Vault MVP — Android-first)

## 1. Onboarding & Vault Creation
- [ ] Launch fresh install -> Splash screen displays logo on `#0E1116` for <= 600 ms.
- [ ] Toggle language between English and বাংলা on Onboarding; verify natural Bengali strings and zero clipped matras.
- [ ] Swipe through all 3 onboarding slides or tap Skip -> lands on Create Vault screen.
- [ ] Enter weak password (e.g. `password123`) -> Strength meter shows Very weak / Weak with text label + tip.
- [ ] Tap "Use a passphrase" -> fills a 5-word CSPRNG passphrase and updates strength meter to Strong / Very strong.
- [ ] Enter mismatched confirm password -> validation blocks submission.
- [ ] Submit matching strong password -> KDF derives key (~0.5–1.5 s on Android) and opens Recovery Key screen.

## 2. Recovery Key Backup
- [ ] Recovery Key displays 13 monospace groups of 4 Base32 characters.
- [ ] Continue button stays disabled until "I saved it" checkbox is checked.
- [ ] Tap Copy -> snackbar confirms sensitive copy with clipboard clear countdown.
- [ ] Tap Save PDF and Print -> offline PDF sheet renders cleanly with all 13 groups.
- [ ] Check box and tap Continue -> enters empty Vault screen; Recovery Key is cleared from memory.

## 3. Vault CRUD, Search, Favorites, Folders & Generator
- [ ] Tap `+` FAB -> add a Login item with Title, Username, Password (using inline Generator bottom sheet), URL, Notes, Favorite.
- [ ] Verify item appears in list with circular colored letter avatar, title, muted username, star icon, and quick-copy button.
- [ ] Create a Folder -> assign an item to it -> filter by Folder chip and Favorites chip and Search bar.
- [ ] Open Item Detail -> verify password is masked by default; tap Reveal -> verify password auto-hides after 15 seconds.
- [ ] Edit the item's password -> verify old password is stored in Password History.
- [ ] Delete an item -> confirm dialog appears -> item removed cleanly.
- [ ] Open Generator tab -> test Password mode (length 8–128, toggles, avoid ambiguous) and Passphrase mode (3–10 words, separator, capitalize, include number).

## 4. Lock, Biometrics, Rate Limiting & Device Hygiene
- [ ] Tap Lock icon -> lock shackle animates closed; Unlock screen appears.
- [ ] Enter wrong master password -> fails cleanly with error message.
- [ ] Enter wrong password 5 times -> exponential delay countdown blocks immediate retry and disables biometrics until master password succeeds.
- [ ] Enter correct master password -> vault unlocks with all saved items intact.
- [ ] Enable Biometrics in Settings -> lock -> verify biometric prompt unlocks vault.
- [ ] Reboot device -> verify biometrics are gated and master password is required.
- [ ] Background app -> verify auto-lock triggers per Settings (0s / 30s / 1m / 5m).
- [ ] Verify screenshots and Android Recents preview are blocked when `FLAG_SECURE` is ON (default).
- [ ] Copy a password -> verify Android 13+ hides it from clipboard preview overlay and clears clipboard after configured timeout (default 30s).
- [ ] Inspect app private storage (`adb run-as com.talachabi.talachabi`): confirm `talachabi-vault.json` contains zero plaintext titles, usernames, URLs, passwords, master password, or VK.
- [ ] Verify accessibility: TalkBack announces fields/buttons, all touch targets >= 48 dp, system font scale 200% causes zero clipped text or overflow.
