# Talachabi (তালাচাবি)

**Your passwords. Only yours.** / **আপনার পাসওয়ার্ড, শুধু আপনার।**

Talachabi is a free, open-source, zero-knowledge password manager built with Flutter (mobile & desktop) and a companion Chrome Manifest V3 extension (Phase 4). There is no developer-owned backend server, no telemetry, no analytics, and no ads. All encryption and decryption happen strictly on the user's device using `libsodium`.

## Security Promise

- **Zero-knowledge:** Master password, derived KEK, and Vault Key (VK) never leave the device and are never logged or persisted in plaintext.
- **Proven cryptography only:** `libsodium` exclusively — Argon2id KDF and XChaCha20-Poly1305 AEAD with associated data binding.
- **Open source:** Licensed under GNU AGPL-3.0 (see [LICENSE](LICENSE)).

## Monorepo Layout

```text
talachabi/
  apps/
    mobile/            # Flutter app (Android first, then iOS & desktop)
    extension/         # Chrome MV3 extension (Phase 4)
  packages/
    core_crypto/       # Pure Dart wrapper over libsodium (Argon2id, XChaCha20-Poly1305, CSPRNG)
    vault_model/       # Encrypted envelope v1, decrypted item models, deterministic merge logic
    sync_drive/        # Google Drive appDataFolder sync contract (Phase 2)
  docs/
    SECURITY.md        # Threat model & security checklist
    ARCHITECTURE.md    # Layered architecture & data flow
    TEST_VECTORS.json  # Cross-platform byte-identical libsodium test vectors
    DEPENDENCIES.md    # Justification for every dependency
    GLOSSARY_BN.md     # Natural Bengali terminology glossary
```

## Phase Progress

- **Phase 0 (Setup):** Monorepo structure, AGPL-3.0 license, threat model & architecture docs, CI workflow, `core_crypto` + `vault_model` + `sync_drive` packages, bundled typography (Inter, Hind Siliguri, JetBrains Mono), dark/light theme tokens, EN/BN localization scaffolding, and verified `docs/TEST_VECTORS.json`.
- **Phase 1 (Local Vault MVP):** Onboarding, vault creation with live `zxcvbn` strength meter, Recovery Key display (Base32 groups of 4 + printable PDF), unlock screen with animated shackle, biometric unlock, auto-lock, Android `FLAG_SECURE`, sensitive clipboard with auto-clear, login CRUD with search/favorites/folders, CSPRNG password & passphrase generator, and Settings (theme, language, security).
- **Phase 2 (Cloud Sync):** Google Sign-In (`drive.appdata` scope only), Firebase Auth (identity only), Google Drive `appDataFolder` encrypted sync (`talachabi-vault.json`) with `If-Match` ETag conflict retry, 3-second debounced auto-sync, offline-first operation, new-device restore flow, and live EN/BN sync status UI. See [docs/CLOUD_SYNC_SETUP.md](docs/CLOUD_SYNC_SETUP.md).
- **Phase 3 (Android Autofill):** Accessibility-free Android `AutofillService` with Android 11+ inline keyboard suggestions (Gboard etc.), strict web-domain & app-package matching (`AutofillMatcher`), mandatory biometric prompt before filling, native save-new-login prompt, and Settings → Android Autofill toggle.
- **Phase 4 (Chrome Extension):** Manifest V3 TypeScript + React + Vite extension using `libsodium-wrappers-sumo` (passes shared `docs/TEST_VECTORS.json` byte-for-byte), `chrome.identity` Google Drive `appDataFolder` sync, RAM/`storage.session`-only unlocked vault, `chrome.alarms` auto-lock, origin-safe autofill blocking cross-origin iframes, save-password prompt, CSPRNG generator, and EN/BN popup UI. See [docs/CHROME_EXTENSION_SETUP.md](docs/CHROME_EXTENSION_SETUP.md).
- **Phase 5 (Power Features):** Offline RFC 6238 TOTP authenticator with live countdown ring (`#2DD4BF`), opt-in HIBP k-anonymity breach check (OFF by default, 5-char SHA-1 prefix + `Add-Padding`), 5-category Password Health report (Weak, Reused, Old, Breached, Missing 2FA), Import (Bitwarden JSON/CSV, Chrome CSV, LastPass CSV, 1Password CSV) & Export (Encrypted Talachabi JSON + danger-warning-gated Plain CSV), full UI for all 6 item types (`login`, `card`, `note`, `identity` with optional NID, `wifi`, `api_key`), password history, and encrypted Passkey groundwork.
- **Phase 6 (Other Platforms):** iOS runner security channel + AutoFill Credential Provider extension (`ASCredentialProviderViewController` + `TalachabiDomainMatcher`), Apple Sign-In with Google Drive storage linking or Local-only encrypted backup options, adaptive desktop `NavigationRail`, cross-platform keyboard shortcuts (`Ctrl/Cmd + F/N/L/G/S/,//`), Windows (`WDA_EXCLUDEFROMCAPTURE` + Clipboard History exclusion), Linux GTK, macOS (`sharingType = .none` + `ConcealedType`), and multi-platform CI builds. See [docs/IOS_DESKTOP_BUILD.md](docs/IOS_DESKTOP_BUILD.md).
- **Phase 7 (Hardening — `v1.0.0`):** Android R8/ProGuard hardening, cleartext HTTP & cloud backup blocking, deterministic reproducible build scripts (`scripts/reproducible_build.sh` / `.ps1`) with `< 25 MB` APK guard, F-Droid recipe (`metadata/com.talachabi.talachabi.yml`) + EN/BN Fastlane metadata, public [Threat Model](docs/THREAT_MODEL.md), [Third-Party Audit Scope](docs/SECURITY_AUDIT_SCOPE.md), [Bug Bounty Program](docs/BUG_BOUNTY.md), [Security Policy](SECURITY.md), and [Privacy Policy](PRIVACY.md).

## Development Commands

```bash
# Run package tests
cd packages/vault_model && dart analyze && dart test
cd packages/sync_drive && dart analyze && dart test

# Run Flutter app analyze and full test suite (includes core_crypto + TEST_VECTORS.json)
cd apps/mobile && flutter pub get && flutter analyze && flutter test
```
