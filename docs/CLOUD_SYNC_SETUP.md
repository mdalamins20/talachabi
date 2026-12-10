# Unified 3-Platform Cloud Sync Setup (Android + Desktop + Chrome Extension)

Talachabi ships **zero hardcoded credentials** in source control. All three platforms (**Android/iOS**, **Windows/Linux/macOS Desktop**, and **Chrome Extension**) sync the **exact same encrypted file** (`talachabi-vault.json`) inside your private hidden Google Drive `appDataFolder` using **one single free Google Cloud / Firebase project**.

---

## Step 1: Create One Free Google Cloud / Firebase Project (Spark Plan — \$0 Forever)

1. Open [Firebase Console](https://console.firebase.google.com/) and create a project (disable Google Analytics — Talachabi uses zero telemetry).
2. Go to **Authentication → Sign-in method** and enable **Google** (and optionally **Apple** for iOS).
3. Open the matching project in [Google Cloud Console](https://console.cloud.google.com/):
   - Go to **APIs & Services → Library** → enable **Google Drive API**.
   - Go to **APIs & Services → OAuth consent screen**:
     - Choose **External** (add your Google email under **Test users** while testing).
     - Add ONLY these scopes:
       - `https://www.googleapis.com/auth/drive.appdata` (hidden app folder ONLY — zero access to normal Drive files)
       - `email`

---

## Step 2: Connect Android (Mobile App)

1. In Firebase Console → **Project Settings → Add app → Android**:
   - Package name: `com.talachabi.talachabi`
   - Add your debug/release SHA-1 fingerprint (`keytool -list -v -keystore ~/.android/debug.keystore -alias androiddebugkey -storepass android -keypass android`).
2. Download `google-services.json` into:
   ```text
   apps/mobile/android/app/google-services.json
   ```
   *(This file is gitignored. `build.gradle.kts` automatically detects and applies `com.google.gms.google-services` whenever it exists.)*
3. Rebuild Android APK and open **Settings → Sync → Sign in with Google**.

---

## Step 3: Connect Windows / Linux / macOS Desktop (RFC 8252 Loopback + PKCE)

1. In Google Cloud Console → **APIs & Services → Credentials → Create Credentials → OAuth client ID**:
   - Application type: **Desktop app** (name: `Talachabi Desktop`).
   - Copy the generated **Client ID** and **Client Secret**.
2. Choose either option:
   - **In-App (Zero Recompile):** Open Talachabi Desktop → **Settings → Sync → Desktop Google OAuth setup** → paste your Desktop Client ID & Client Secret → **Save** → click **Sign in with Google**.
   - **Build-Time (`--dart-define`):**
     ```bash
     flutter run -d windows \
       --dart-define=TALACHABI_GOOGLE_DESKTOP_CLIENT_ID=YOUR_DESKTOP_CLIENT_ID \
       --dart-define=TALACHABI_GOOGLE_DESKTOP_CLIENT_SECRET=YOUR_DESKTOP_CLIENT_SECRET
     ```
3. Talachabi opens your system browser with PKCE (S256), receives the callback on `127.0.0.1`, stores the refresh token securely in Windows Credential Manager / Keychain / libsecret, and automatically syncs on unlock, on edits (3s debounce), on app resume, and every 2 minutes!

---

## Step 4: Connect Chrome / Edge / Brave Extension

1. In Google Cloud Console → **APIs & Services → Credentials → Create Credentials → OAuth client ID**:
   - **For Chrome Web Store / Fixed Chrome Extension ID:** Choose **Chrome Extension**, enter your Extension ID, and set `oauth2.client_id` in `apps/extension/manifest.json`.
   - **For Edge / Brave / Unpacked Dev Builds (No Manifest Rebuild Needed):** Choose **Web application** (or reuse Firebase's auto-created Web OAuth Client), add Authorized redirect URI `https://<your-extension-id>.chromiumapp.org/`, then set `VITE_GOOGLE_OAUTH_CLIENT_ID` in gitignored `apps/extension/.env.local` or paste the Client ID into **Extension → Settings → Google OAuth Client ID** and click **Sign in with Google**!
2. The extension syncs on unlock, on edits, manually, and automatically every 5 minutes via `chrome.alarms`.
3. **Offline Fallback:** Even without Google Cloud setup, you can copy **Export Encrypted Vault JSON** on Android/Desktop and paste it into **Restore encrypted vault JSON** in the Chrome Extension (100% zero-knowledge `talachabi-vault.json`).

---

## Zero-Knowledge Guarantee

- All 3 platforms derive the identical Argon2id KEK (`mem: 65536`, `iter: 3`, `par: 1`) and decrypt with XChaCha20-Poly1305 AEAD + AAD binding (`docs/TEST_VECTORS.json`).
- Google Drive and Firebase never see your master password, Vault Key, or plaintext passwords.
- Concurrent edits across Mobile, Desktop, and Extension merge deterministically per item (`rev` → `updatedAt` → tombstones) with `If-Match` ETag 412 conflict retry.
