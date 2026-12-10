# Talachabi Chrome Extension (Manifest V3)

Zero-knowledge Chrome Manifest V3 extension built with TypeScript, React, Vite, and `libsodium-wrappers-sumo`.

- Passes all shared cross-platform vectors in `../../docs/TEST_VECTORS.json` byte-for-byte with Flutter/Dart.
- Decrypted vault items and active Vault Key live strictly in Service Worker memory / `chrome.storage.session` (`TRUSTED_CONTEXTS`) and never in `chrome.storage.local`.
- Origin-safe content script blocks cross-origin iframes and insecure HTTP origins.

## Commands

```bash
npm install
npm test        # Runs Vitest including ../../docs/TEST_VECTORS.json
npm run build   # Typechecks & builds MV3 bundle into dist/
```

See [../../docs/CHROME_EXTENSION_SETUP.md](../../docs/CHROME_EXTENSION_SETUP.md) for loading unpacked and configuring `chrome.identity`.
