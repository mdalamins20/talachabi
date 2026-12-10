# Talachabi Chrome Extension Setup (Manifest V3)

## 1. Local Build
```bash
cd apps/extension
npm install
npm test
npm run build
```
This outputs a ready-to-load Chrome MV3 bundle in `apps/extension/dist/`.

## 2. Configure Google OAuth Client ID (for `chrome.identity` Drive Sync)
1. In [Google Cloud Console](https://console.cloud.google.com/), create an OAuth 2.0 Client ID of type **Chrome Extension** using your extension ID.
2. Enable the **Google Drive API** and scope ONLY `https://www.googleapis.com/auth/drive.appdata`.
3. Replace `REPLACE_WITH_YOUR_CHROME_OAUTH_CLIENT_ID.apps.googleusercontent.com` in `apps/extension/manifest.json` before packaging for production.
4. Note: Local-only mode works immediately without configuring Google OAuth.

## 3. Load Unpacked in Chrome
1. Open `chrome://extensions/`.
2. Enable **Developer mode**.
3. Click **Load unpacked** and select `apps/extension/dist/`.
