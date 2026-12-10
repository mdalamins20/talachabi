# Privacy Policy — Talachabi (তালাচাবি)

**Effective Date:** 2026-12-02  
**Applies to:** Talachabi Android, iOS, Windows, Linux, macOS apps, and Chrome Extension.

## Summary (Plain Language)

**We collect zero personal data.** Talachabi has no backend servers, no analytics, no crash reporters, no ads, and no tracking SDKs. Everything in your vault is encrypted on your device with `libsodium` before it is saved locally or synced to your own Google Drive.

*(বাংলা সংক্ষেপ: তালাচাবি আপনার কোনো ব্যক্তিগত তথ্য, পাসওয়ার্ড বা ব্যবহারের পরিসংখ্যান সংগ্রহ করে না। আমাদের কোনো সার্ভার, অ্যানালিটিক্স, ক্র্যাশ রিপোর্টার বা বিজ্ঞাপন নেই। আপনার সব তথ্য আপনার ডিভাইসেই এনক্রিপ্ট হয়।)*

---

## 1. Data We Never Collect
- We never collect, transmit, or have access to your master password, Vault Key, Recovery Key, saved logins, cards, notes, identities, Wi-Fi passwords, API keys, or TOTP secrets.
- We do not collect device identifiers, IP addresses, usage analytics, or crash telemetry.

## 2. Optional Third-Party Connections (User-Initiated Only)

Talachabi works 100% offline in Local-only mode. Network requests happen **only** if you explicitly enable one of the following features:

1. **Google Drive Sync (`drive.appdata` scope only):**
   - When you sign in with Google, Talachabi requests ONLY the hidden `https://www.googleapis.com/auth/drive.appdata` scope. It cannot read, list, or modify any of your normal Google Drive files.
   - Only one encrypted file (`talachabi-vault.json`) is stored in your own Google account's hidden app data folder.
2. **Firebase Authentication (Identity Only):**
   - Used solely to manage Google or Apple sign-in sessions. No vault secrets or encryption keys are ever sent to Firebase.
3. **Have I Been Pwned (HIBP) Breach Check (OFF by default):**
   - Disabled unless you explicitly turn it on in **Health**.
   - Uses k-anonymity: sends ONLY the first 5 characters of a password's SHA-1 hash (`Add-Padding: true`) to `api.pwnedpasswords.com`. Your plaintext password and full hash never leave your device.

## 3. Data Deletion

You have complete control over your data at any time:
- **Local data:** Uninstall Talachabi or clear app storage to permanently delete the local encrypted vault file and preferences.
- **Cloud data:** Revoke Talachabi's access or delete its hidden app data directly from **Google Drive → Settings → Manage Apps → Talachabi → Delete hidden app data**, or sign out inside **Settings → Sync**.
- **Recovery warning:** Because Talachabi is zero-knowledge, nobody (including the developer) can recover your vault if you lose both your master password and Recovery Key.

## 4. Open Source & Verification

Talachabi is licensed under **GNU AGPL-3.0**. Anyone can inspect the complete source code and independently verify our builds using [docs/REPRODUCIBLE_BUILDS.md](docs/REPRODUCIBLE_BUILDS.md).
