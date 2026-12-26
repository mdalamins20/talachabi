# Dependencies Justification

Every dependency in Talachabi requires a one-line justification and must align with zero-telemetry, lightweight APK (< 25 MB), and open-source principles.

## `packages/core_crypto`
| Package | Justification |
| --- | --- |
| `sodium` | Official Dart FFI bindings to `libsodium` for Argon2id, XChaCha20-Poly1305, and OS CSPRNG. |
| `meta` | `@immutable` annotations for safe value types. |
| `test` (dev) | Standard Dart unit testing framework. |
| `lints` (dev) | Official Dart recommended static analysis rules. |

## `packages/vault_model`
| Package | Justification |
| --- | --- |
| `crypto` | Official Dart team RFC 2104 / RFC 6238 HMAC-SHA1/SHA256/SHA512 implementation for offline TOTP generation (zero custom crypto). |
| `meta` | `@immutable` annotations for vault envelopes and item models. |
| `uuid` | RFC 4122 v4 UUID generation for vault item and folder identifiers. |
| `test` (dev) | Standard Dart unit testing framework. |
| `lints` (dev) | Official Dart recommended static analysis rules. |

## `packages/sync_drive`
| Package | Justification |
| --- | --- |
| `vault_model` (path) | Shared vault envelope and deterministic merge primitives for Google Drive sync. |
| `http` | Lightweight REST client for Google Drive API v3 `appDataFolder` without heavy `googleapis` bloat. |
| `meta` | `@immutable` annotations for sync status and result models. |
| `test` (dev) | Standard Dart unit testing framework. |
| `lints` (dev) | Official Dart recommended static analysis rules. |

## `apps/mobile`
| Package | Justification |
| --- | --- |
| `flutter_localizations` (sdk) | Official Flutter localization delegates for English and Bengali. |
| `intl` | Required by `flutter_localizations` for localized string/date formatting. |
| `core_crypto` (path) | Internal libsodium cryptographic engine. |
| `vault_model` (path) | Internal vault envelope, item models, and conflict merge logic. |
| `sync_drive` (path) | Internal sync status contracts for Phase 2 readiness. |
| `sodium` | Official Dart FFI bindings to `libsodium` (v3.4.x) matching `core_crypto`. |
| `sodium_libs` | Bundles official prebuilt `libsodium` binaries for Android, iOS, Windows, Linux, macOS without requiring a local C/C++ compiler. |
| `crypto` | Official Dart team SHA-1 hash implementation used strictly for opt-in HIBP k-anonymity 5-char prefix lookup. |
| `http` | Lightweight HTTP client shared with `sync_drive` for Google Drive `appDataFolder` API v3 requests. |
| `firebase_core` | Initializes Firebase SDK strictly for Authentication (no Analytics or Crashlytics). |
| `firebase_auth` | Identity-only sign-in linking Google Sign-In credentials (never used for encryption keys). |
| `google_sign_in` | Native OAuth 2.0 flow requesting ONLY `https://www.googleapis.com/auth/drive.appdata`. |
| `flutter_riverpod` | Compile-safe, testable state management as required by the spec. |
| `go_router` | Declarative routing with nested bottom-navigation shell as required by the spec. |
| `flutter_secure_storage` | Stores the biometric-wrapped Vault Key in Android Keystore / iOS Keychain. |
| `local_auth` | Native OS biometric authentication prompt (fingerprint / Face ID). |
| `path_provider` | Resolves app-private local storage directory for `talachabi-vault.json` and temporary update APKs. |
| `shared_preferences` | Stores offline anti-bypass cached update manifest JSON (never used for passwords, keys, or secrets). |
| `zxcvbnm` | Offline Dart port of `zxcvbn-ts` for 5-level password strength scoring and crack-time estimates. |
| `pdf` | Generates offline printable Recovery Key PDF sheets without network calls. |
| `printing` | Enables native OS print / share-save dialog for the Recovery Key PDF. |
| `qr` | Pure-Dart QR matrix generator (already transitive via `pdf`) for zero-bloat WhatsApp-style QR device pairing across Mobile & Desktop. |
| `lucide_icons_flutter` | Lightweight Lucide 1.75px stroke line icons matching Section 5.4 design system. |
| `flutter_lints` (dev) | Official Flutter static analysis rules. |
| `flutter_test` (dev) | Official Flutter unit and widget test framework. |

## Android Native (`apps/mobile/android/app/build.gradle.kts`)
| Dependency | Justification |
| --- | --- |
| `androidx.autofill:autofill:1.1.0` | Official lightweight AndroidX library for Android 11+ inline keyboard autofill suggestions (`InlineSuggestionUi`). |
| `com.journeyapps:zxing-android-embedded:4.3.0` | Open-source (Apache-2.0, F-Droid compliant, ~500 KB) native Android QR camera scanner for Link a Device without proprietary ML Kit binaries. |

## Chrome Extension (`apps/extension/package.json`)
| Package | Justification |
| --- | --- |
| `libsodium-wrappers-sumo` | Official libsodium WASM bindings matching Dart `sodium` byte-for-byte for Argon2id, XChaCha20-Poly1305, and CSPRNG. |
| `react` / `react-dom` | Popup UI framework specified in Section 2. |
| `@zxcvbn-ts/core` + `language-common` + `language-en` | Offline 5-level password strength meter matching mobile `zxcvbnm`. |
| `qrcode` + `@types/qrcode` | Lightweight client-side QR code renderer for WhatsApp-style QR Login in Chrome Extension and Web Vault. |
| `vite` / `@vitejs/plugin-react` / `typescript` (dev) | Fast Manifest V3 bundler and strict TypeScript compiler. |
| `vitest` (dev) | Unit and shared `docs/TEST_VECTORS.json` test runner. |
