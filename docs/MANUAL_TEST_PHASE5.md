# Manual Test Checklist — Phase 5 (Power Features)

## 1. TOTP (RFC 6238) Authenticator Codes
- [ ] Add or edit a Login item and paste either a raw Base32 secret or an `otpauth://totp/...` URI.
- [ ] Open Item Detail → verify the live 6-digit TOTP code renders in `JetBrains Mono` with an animated countdown ring in `accent` (`#2DD4BF`).
- [ ] Confirm the code rotates cleanly when the 30s countdown reaches 0 and tapping Copy copies with sensitive clipboard auto-clear.

## 2. Opt-In HIBP k-Anonymity Breach Check & 5-Category Health Report
- [ ] Open **Health** tab → verify **Opt-in breach check (HIBP k-anonymity)** is **OFF by default**.
- [ ] Verify Weak, Reused, Old (> 1 year), and Missing 2FA categories list matching logins with tap-to-fix navigation.
- [ ] Enable the opt-in breach check switch and tap **Check for breaches now** → verify known weak passwords (e.g., `password`) flag under **Breached passwords (HIBP)** while sending only the 5-char SHA-1 prefix.

## 3. All Item Types & Password History
- [ ] Create one item of each type via `+` FAB → Type Selector: **Login**, **Card**, **Secure Note**, **Identity** (with optional NID), **Wi-Fi**, and **API Key**.
- [ ] Confirm Cards and Notes filter cleanly in Vault chips and sensitive values stay masked until revealed (with 15s auto-hide).
- [ ] Edit a Login's password → confirm the previous password is recorded inside **Password history** on Item Detail.

## 4. Import & Export
- [ ] Open **Settings → Import & Export → Import passwords** → import sample data from Bitwarden JSON, Bitwarden CSV, Chrome CSV, LastPass CSV, and 1Password CSV.
- [ ] Tap **Export encrypted vault (JSON)** → verify copied payload is standard encrypted `talachabi-vault.json` (zero plaintext).
- [ ] Tap **Export plain CSV (unencrypted)** → verify the loud red security warning dialog gates export before copying.
