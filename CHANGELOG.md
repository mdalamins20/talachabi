# Changelog

All notable changes to Talachabi will be documented in this file.

## [1.0.0] - Phase 7: Hardening & Public Release Readiness

### Added
- **Android Production Hardening:**
  - Enabled R8 shrinking/obfuscation (`isMinifyEnabled = true`, `isShrinkResources = true`), environment-driven `key.properties` release signing (zero hardcoded secrets), and F-Droid-required `dependenciesInfo { includeInApk = false; includeInBundle = false }`.
  - Added `proguard-rules.pro` stripping `android.util.Log` calls in release builds, `network_security_config.xml` + `usesCleartextTraffic="false"` blocking cleartext HTTP, and `data_extraction_rules.xml` blocking Android 12+ Auto Backup and device transfer.
- **Reproducible Builds & F-Droid Release:**
  - Deterministic build scripts (`scripts/reproducible_build.sh`, `scripts/reproducible_build.ps1`) enforcing `--obfuscate --split-debug-info --split-per-abi`, `< 25 MB` APK size guard, and `SHA256SUMS.txt`.
  - `docs/REPRODUCIBLE_BUILDS.md`, official F-Droid recipe (`metadata/com.talachabi.talachabi.yml`), and English (`en-US`) + Bengali (`bn-BD`) Fastlane store metadata.
- **Public Threat Model, Third-Party Audit Scope, Bug Bounty & Privacy:**
  - `docs/THREAT_MODEL.md`, `docs/SECURITY_AUDIT_SCOPE.md`, `docs/BUG_BOUNTY.md`, root `SECURITY.md`, and store-compliant zero-telemetry `PRIVACY.md`.
  - Settings → About updated to `v1.0.0` with localized **Security Audit** status and **Threat Model & Bug Bounty** details (EN & বাংলা).
  - Automated compliance suite (`apps/mobile/test/hardening_audit_test.dart`) and `docs/MANUAL_TEST_PHASE7.md`.

## [0.7.0] - Phase 6: Other Platforms (iOS, Windows, Linux, macOS)

### Added
- **iOS Native & AutoFill Credential Provider Extension:**
  - `ios/Runner/AppDelegate.swift` implementing `com.talachabi/security` (App Switcher privacy blur overlay, `.localOnly` expiring pasteboard blocking Universal Clipboard/Handoff, non-blocking jailbreak indicator check).
  - `ios/Runner/Info.plist` (`NSFaceIDUsageDescription`, `ITSAppUsesNonExemptEncryption = false`) and `ios/Runner/Runner.entitlements` (Sign in with Apple, App Group, Keychain Sharing).
  - `ios/CredentialProvider/` (`CredentialProviderViewController.swift`, `DomainMatcher.swift`, `Info.plist`, `CredentialProvider.entitlements`) enforcing `LAContext` biometrics and strict registrable domain matching.
- **Apple Sign-In & Storage Options (Flutter):**
  - `CloudAuthGateway.signInWithApple` (Firebase `AppleAuthProvider`, zero extra dependencies) and `linkGoogleForDriveStorage`.
  - Settings → Sync UI offering Apple users (a) link Google account strictly for `drive.appdata` storage or (b) stay Local-only with encrypted JSON backup export.
- **Desktop Adaptive UI & Keyboard Shortcuts:**
  - Responsive `HomeShell` (`NavigationRail` at `>= 840dp`, extended at `>= 1040dp`, bottom `NavigationBar` on narrow/mobile screens).
  - Cross-platform `Ctrl/Cmd` shortcuts (`F`, `N`, `L`, `G`, `S`, `,`, `/`, `F1`) with localized EN/BN cheat-sheet dialog (`desktop_shortcuts.dart`) and hardware keyboard activity tracking for idle auto-lock.
  - Platform-aware `AutoLockDuration.never` allowed strictly on desktop, disallowed on mobile both in UI and JSON deserialization.
- **Windows, Linux & macOS Native Runners + Multi-Platform CI:**
  - Windows `WDA_EXCLUDEFROMCAPTURE` + Win32 Clipboard History/Cloud Sync exclusion formats (`flutter_window.cpp`).
  - macOS `NSWindow.sharingType = .none`, `org.nspasteboard.ConcealedType`/`TransientType`, and App Sandbox network-client entitlements.
  - Linux GTK runner dark `#0E1116` startup background and minimum size (`my_application.cc`).
  - `.github/workflows/ci.yml` multi-platform build jobs (`build-linux`, `build-windows`, `build-macos`, `build-ios-no-codesign`).
  - Automated tests (`test/desktop_and_apple_test.dart`), `docs/IOS_DESKTOP_BUILD.md`, and `docs/MANUAL_TEST_PHASE6.md`.

## [0.6.0] - Phase 5: Power Features

### Added
- `packages/vault_model`:
  - `TotpGenerator` (RFC 6238 / RFC 4226) supporting Base32 secrets and `otpauth://totp/...` URIs (SHA1/SHA256/SHA512, 6–8 digits, custom period).
  - `PasskeyCredential` groundwork model inside encrypted `LoginData` with secret-safe `toString()`.
  - `VaultImportExport` supporting Bitwarden JSON/CSV, Chrome CSV, LastPass CSV, and 1Password CSV import (with auto-detection) plus RFC 4180 plain CSV export.
  - Unit tests (`test/power_features_test.dart`) verifying RFC 6238 test vectors, URI parsing, Passkey round-trip, and all 5 import formats + CSV export.
- `apps/mobile`:
  - Live `TotpCodeCard` widget with 1-second ticking `accent` (`#2DD4BF`) countdown ring and sensitive copy.
  - Opt-in `HibpBreachService` (OFF by default) implementing HIBP k-anonymity (5-char uppercase SHA-1 prefix + `Add-Padding: true`).
  - Full 5-category Password Health report: Weak, Reused, Old (> 180 days), Breached (opt-in scan), and Missing 2FA.
  - Full CRUD & detail screens for all 6 vault item types: Login (with TOTP, Password History, and Passkey badge), Card, Secure Note, Identity (with optional NID), Wi-Fi, and API Key.
  - Settings → Import & Export: Import from Bitwarden JSON/CSV, Chrome CSV, LastPass CSV, 1Password CSV; Export Encrypted Vault JSON; Export Plain CSV gated by loud danger warning dialog.
  - Complete English & natural Bengali localization (`app_en.arb`, `app_bn.arb`) with zero untranslated messages.
  - Automated unit & widget tests (`test/power_features_ui_test.dart`) and `docs/MANUAL_TEST_PHASE5.md`.

## [0.5.0] - Phase 4: Chrome Extension (Manifest V3)

### Added
- `apps/extension` (TypeScript + React + Vite + Manifest V3):
  - `libsodium-wrappers-sumo` zero-knowledge crypto module (`Argon2id`, `XChaCha20-Poly1305`, AAD binding, Base32 Recovery Key, CSPRNG Password/Passphrase generator) verified byte-for-byte against `docs/TEST_VECTORS.json`.
  - Byte-identical deterministic `mergeVaultItems` and Google Drive `appDataFolder` sync client + 412 conflict retry engine (`chrome.identity` requesting `drive.appdata` scope only).
  - MV3 Service Worker keeping VK and decrypted vault strictly in RAM / `chrome.storage.session` (`TRUSTED_CONTEXTS`), never in `chrome.storage.local`, with `chrome.alarms` auto-lock.
  - Origin-safe content script (`all_frames: false` + `isSafeFrameForFill`) blocking cross-origin iframes and insecure HTTP sites, plus top-level form submit save-password prompt.
  - React Popup UI (EN + natural বাংলা, Dark default + Light theme) with Unlock, Vault search, Matching-site Fill, Copy with auto-clear, Pending Save banner, CSPRNG Generator, and Settings.
  - Vitest test suite (`testVectors.test.ts`, `cryptoAndMerge.test.ts`, `domainAndSync.test.ts`), GitHub Actions CI job, `docs/CHROME_EXTENSION_SETUP.md`, and `docs/MANUAL_TEST_PHASE4.md`.

## [0.4.0] - Phase 3: Android Autofill

### Added
- `packages/vault_model`:
  - `AutofillMatcher` with strict registrable domain (eTLD+1 including `.com.bd`, `.co.uk`, etc.) matching, browser fail-closed protection, `androidapp://<package>` URI matching, and vetted official app equivalence mappings.
- `apps/mobile` (Android native Kotlin):
  - `TalachabiAutofillService` (`BIND_AUTOFILL_SERVICE`, 100% accessibility-free) with Android 11+ `InlinePresentation` keyboard suggestions (`androidx.autofill:autofill:1.1.0`) and `SaveInfo` save-new-login prompts.
  - `AutofillStructureParser` with cross-origin `webDomain` protection and zero credential logging.
  - `PendingAutofillSaveHolder` ephemeral RAM-only bridge (2-minute TTL + immediate wipe on consume).
  - `MainActivity` `com.talachabi/autofill` MethodChannel for `Dataset` completion, cancel, live status check, and launching Android Autofill settings.
- `apps/mobile` (Flutter):
  - `AutofillBridgeGateway`, `AutofillController`, `AutofillPickerScreen` with defense-in-depth domain/package check and mandatory biometric prompt before filling.
  - Pre-filled `AddEditItemScreen` for Android's "Save to Talachabi?" prompt.
  - Settings → Security → **Android Autofill** status tile in English & natural Bengali.
  - Automated unit & widget tests for domain/app matching, phishing/mismatch blocking, biometric gate enforcement, and save-new-login flow.
  - `docs/MANUAL_TEST_PHASE3.md`.

## [0.3.0] - Phase 2: Cloud Sync (Google Drive `appDataFolder` + Firebase Auth)

### Added
- `packages/sync_drive`:
  - `GoogleDriveAppDataClient` implementing Google Drive API v3 restricted strictly to `spaces=appDataFolder` (`talachabi-vault.json`), with `If-Match` ETag optimistic locking and `412 Precondition Failed` conflict detection.
  - `VaultSyncEngine` implementing download → AEAD verify → deterministic per-item merge (`rev`, `updatedAt`, tombstones) → upload with automatic 412 retry loop and new-device restore (`fetchRemoteForRestore`).
- `apps/mobile`:
  - `GoogleFirebaseAuthGateway` requesting ONLY `https://www.googleapis.com/auth/drive.appdata` scope + Firebase Auth identity (never used as encryption keys) with graceful offline/unconfigured fallback.
  - `SyncController` with sync on unlock, 3-second debounced sync on edits, manual sync, offline state handling, and clean sign-out back to Local-only mode.
  - New-device restore flow directly from Onboarding (**Restore vault from Google Drive**) leading straight to Unlock Screen with account email display.
  - Accessible `SyncStatusBadge` in Vault AppBar and Settings → Sync (EN + natural Bengali).
  - Two-device E2E sync, offline-then-online conflict merge, zero-knowledge cloud audit, and widget tests.
  - `docs/CLOUD_SYNC_SETUP.md` and `docs/MANUAL_TEST_PHASE2.md`.

## [0.2.0] - Phase 1: Local Vault MVP (Android-first)

### Added
- `packages/core_crypto`: Complete libsodium crypto engine (Argon2id KDF, XChaCha20-Poly1305 AEAD with version/item AAD binding, VK wrapping/unwrapping, Base32 Recovery Key encode/decode, CSPRNG password & passphrase generator, memory zeroing helpers).
- `packages/vault_model`: Versioned `VaultEnvelope` (v1), decrypted item models (`login`, `card`, `note`, `identity`, `wifi`, `api_key`), folders/tags, and deterministic conflict merge engine (`rev` -> `updatedAt` -> tombstones).
- `apps/mobile`:
  - Splash screen (<= 600 ms) with brass-key padlock SVG logo and animated lock shackle.
  - 3-slide Onboarding in English & natural Bengali.
  - Create Vault flow with live `zxcvbnm` strength meter, passphrase helper, confirm field, and unrecoverable warning card.
  - Recovery Key display (13 groups of 4 Base32 chars), sensitive Copy, Save PDF, Print, and mandatory confirmation checkbox.
  - Unlock screen with animated shackle, exponential backoff after 5 failed attempts, biometric unlock (with 7-day & 5-failure master password enforcement), and non-blocking root warning banner.
  - Auto-lock on background, screen off, and idle timeout (0s / 30s / 1m / 5m; never disabled on mobile).
  - Android `FLAG_SECURE` channel (enabled by default) and Android 13+ sensitive clipboard flag with configurable auto-clear timer.
  - Vault home with bottom navigation (`Vault`, `Generator`, `Health`, `Settings`), search, filter chips, folders, favorites, quick-copy, item detail with 15s auto-hide reveal, and add/edit login screen with inline generator bottom sheet.
  - Dedicated CSPRNG Password & Passphrase Generator screen.
  - Local Password Health preview (weak, reused, old) and Settings (theme, language, auto-lock, clipboard timeout, biometrics, FLAG_SECURE, change master password, view recovery key, about).
- Unit tests, widget tests, cross-platform `docs/TEST_VECTORS.json` verification, and storage hygiene audit tests.
- Manual test checklists in `docs/MANUAL_TEST_PHASE0.md` and `docs/MANUAL_TEST_PHASE1.md`.

## [0.1.0] - Phase 0: Setup

### Added
- Monorepo layout (`apps/mobile`, `apps/extension`, `packages/core_crypto`, `packages/vault_model`, `packages/sync_drive`, `docs/`).
- GNU AGPL-3.0 `LICENSE` file.
- `docs/SECURITY.md`, `docs/ARCHITECTURE.md`, `docs/DEPENDENCIES.md`, `docs/GLOSSARY_BN.md`, and `docs/TEST_VECTORS.json`.
- GitHub Actions CI workflow (`.github/workflows/ci.yml`) for static analysis and automated tests.
- Design system color tokens (Dark default + Light), strength scale, bundled offline fonts (Inter, Hind Siliguri, JetBrains Mono), and EN/BN ARB localization scaffolding.
