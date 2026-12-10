# Manual Test Checklist — Phase 3 (Android Autofill)

## 1. Enable Accessibility-Free Autofill Service
- [ ] Open Talachabi → Settings → Security → **Android Autofill**.
- [ ] Tap to open Android system Autofill settings → select **Talachabi**.
- [ ] Verify Talachabi appears under **Autofill service** and does NOT request or appear under **Accessibility** services.
- [ ] Return to Talachabi Settings → confirm status updates to **Enabled**.

## 2. Chrome Web Domain Autofill & Inline Keyboard Suggestions
- [ ] Save a login in Talachabi for `https://github.com`.
- [ ] Open Google Chrome (with Gboard on Android 11+) and navigate to `https://github.com/login`.
- [ ] Tap the username or password field → verify the inline suggestion chip **"Talachabi — github.com"** appears in the keyboard suggestion strip (or dropdown on Android 8–10).
- [ ] Tap the chip → verify biometric prompt (or Master Password unlock if locked) is required BEFORE filling.
- [ ] Confirm biometric prompt → verify username and password fill into Chrome cleanly.

## 3. Popular Android Apps Autofill (At Least 5 Apps)
- [ ] Verify autofill works in at least 5 popular Android apps (e.g., GitHub, Facebook, Instagram, LinkedIn, Reddit, Spotify, or any app saved with `androidapp://<package>`).
- [ ] Confirm biometric prompt fires before filling each credential.

## 4. Mismatched / Phishing Domain Protection
- [ ] Open Chrome and visit an unrelated or lookalike domain (e.g., `example.com` or `evil-github.com`).
- [ ] Tap the Talachabi autofill chip → verify **No matching logins** is shown and **nothing** is filled.
- [ ] Verify a page with a cross-origin iframe never fills parent-origin credentials into the child iframe.

## 5. Save-New-Login Prompt
- [ ] In Chrome or a native app, type a new username and password and submit the form.
- [ ] Verify Android shows the native **"Save to Talachabi?"** prompt.
- [ ] Tap Save → Talachabi opens with Title, Username, Password, and URL pre-populated (after unlock if locked).
- [ ] Tap Save → verify the new credential is encrypted in `talachabi-vault.json` and appears in the Vault list.
