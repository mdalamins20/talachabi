# Third-Party Security Review & Audit Scope

**Audit Status:** Pre-audit — Hardened & Ready for Independent Third-Party Review (`v1.0.0`)

This document provides independent cryptographers and mobile/browser security auditors with the exact codebase scope, cryptographic invariants, and automated verification suite for Talachabi.

---

## 1. In-Scope Components

| Component | Path | Primary Security Focus |
| --- | --- | --- |
| Core Cryptography | `packages/core_crypto/lib/` | libsodium Argon2id KDF, XChaCha20-Poly1305 AEAD, AAD binding, Base32 Recovery Key, CSPRNG generator, memory zeroing. |
| Vault Format & Merge | `packages/vault_model/lib/` | Schema v1 JSON envelope, item serialization, deterministic merge, `AutofillMatcher`, RFC 6238 `TotpGenerator`, CSV/JSON import/export. |
| Drive Sync Engine | `packages/sync_drive/lib/` | `drive.appdata` scope isolation, `If-Match` ETag concurrency, 412 conflict retry, pre-merge AEAD verification hook. |
| Mobile & Desktop App | `apps/mobile/lib/` | Vault lifecycle, biometric policy (reboot / 5 failures / 7 days), auto-lock, HIBP k-anonymity, sensitive clipboard, Apple Sign-In storage separation. |
| Native Android | `apps/mobile/android/app/src/main/` | `MainActivity.kt` (`FLAG_SECURE`, sensitive clipboard, root warning), accessibility-free `TalachabiAutofillService.kt`, `AutofillStructureParser.kt`, `PendingAutofillSaveHolder.kt`, `network_security_config.xml`, `data_extraction_rules.xml`, `proguard-rules.pro`. |
| Native iOS & Desktop | `apps/mobile/ios/`, `windows/runner/`, `macos/Runner/`, `linux/runner/` | `AppDelegate.swift`, `ios/CredentialProvider/`, `flutter_window.cpp`, `MainFlutterWindow.swift`, `my_application.cc`. |
| Chrome MV3 Extension | `apps/extension/src/` | `libsodium-wrappers-sumo` parity, RAM/`storage.session`-only VK, `chrome.alarms` auto-lock, top-frame `isSafeFrameForFill`, `chrome.identity` scope. |
| Shared Test Vectors | `docs/TEST_VECTORS.json` | Byte-identical Dart ↔ TypeScript cryptographic parity vectors. |

---

## 2. Cryptographic Invariants to Verify

1. **Zero custom crypto:** No homemade ciphers, KDFs, or `dart:math` `Random()` / `Math.random()` anywhere in security paths.
2. **Domain separation via AEAD AAD:**
   - Password VK wrap: `talachabi:v1:wrap:password`
   - Recovery VK wrap: `talachabi:v1:wrap:recovery`
   - Item ciphertext: `talachabi:v1:item:<id>:<rev>`
3. **KDF parameter downgrade protection:** `CoreCrypto` rejects KDF headers below minimum safe floors (`mem < 8192` KiB, `iter < 2`, `salt != 16` bytes).
4. **No separate master password hash:** Wrong passwords fail solely via Poly1305 AEAD tag verification (`AuthenticationFailedException`).
5. **Key hygiene:** VK and KEK buffers are zeroed immediately upon lock or key derivation completion.

---

## 3. Reproducing the Automated Verification Suite

```bash
# 1. Pure Dart packages (includes docs/TEST_VECTORS.json)
(cd packages/core_crypto && dart analyze --fatal-infos && dart test)
(cd packages/vault_model && dart analyze --fatal-infos && dart test)
(cd packages/sync_drive && dart analyze --fatal-infos && dart test)

# 2. Flutter mobile & desktop app (includes storage hygiene & hardening audit tests)
(cd apps/mobile && flutter pub get && flutter gen-l10n && flutter analyze --fatal-infos && flutter test)

# 3. Chrome MV3 extension (includes byte-identical docs/TEST_VECTORS.json parity)
(cd apps/extension && npm ci && npm test && npm run build)
```

---

## 4. Audit History

| Date | Auditor | Scope | Report | Status |
| --- | --- | --- | --- | --- |
| Pending | Independent third-party auditor (open call) | Full monorepo `v1.0.0` | TBD | Ready for review |

Auditors or open-source security funds (e.g., OSTIF, Radically Open Security, Cure53) interested in reviewing Talachabi can reach out via the contact details in [SECURITY.md](../SECURITY.md).
