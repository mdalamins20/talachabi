# Talachabi Security Architecture & Threat Model

## 1. Security Goals & Zero-Knowledge Promise

Talachabi is designed so that **no third party** — not Google Drive, not Firebase Auth, and not the Talachabi developers — can read, modify silently, or recover a user's vault contents.

- **Zero server:** Talachabi runs no proprietary backend servers or databases.
- **Zero telemetry:** No analytics, crash reporters, ad SDKs, or external logging SDKs exist anywhere in the codebase.
- **Proven cryptography only:** All primitives are provided exclusively by `libsodium` (`sodium` / `sodium_libs` in Dart/Flutter, `libsodium-wrappers-sumo` in Chrome extension).

## 2. Cryptographic Design

### 2.1 Key Hierarchy

1. **Master Password:** Memorized by the user. Never stored on disk, never transmitted, never logged.
2. **KEK (Key Encryption Key, 32 bytes):**
   - Derived via `libsodium` Argon2id (`crypto_pwhash_ALG_ARGON2ID13`) with a CSPRNG 16-byte salt.
   - Mobile defaults: `mem: 65536` KiB (64 MiB = 67,108,864 bytes), `iter: 3`, `par: 1`.
   - **Decision (`// DECISION:`):** `libsodium`'s `crypto_pwhash` Argon2id implementation fixes lanes/parallelism to `1` across both native C (`sodium_libs`) and WASM (`libsodium-wrappers-sumo`). Enforcing `par: 1` strictly adheres to the "libsodium only, no custom KDFs" rule and guarantees byte-identical key derivation between Flutter and the Chrome extension. KDF parameters are stored in the vault JSON header so memory/iterations can be raised in future versions without breaking existing vaults.
3. **Vault Key (VK, 32 bytes):**
   - Generated once from OS CSPRNG (`sodium.randombytes.buf(32)`) at vault creation.
   - Used to encrypt/decrypt every vault item.
   - Changing the master password only re-wraps VK with the new KEK; items do not need re-encryption.
4. **Recovery Key (32 bytes):**
   - Generated once from OS CSPRNG at vault creation.
   - Displayed once as 52 Base32 characters (RFC 4648, no padding) formatted into 13 groups of 4 (`XXXX-XXXX-...`).
   - Wraps a second independent copy of VK (`wrappedByRecovery`).
   - Losing both Master Password and Recovery Key permanently prevents vault recovery.

### 2.2 AEAD & Associated Data Binding

All authenticated encryption uses **XChaCha20-Poly1305-IETF** (`crypto_aead_xchacha20poly1305_ietf`) with fresh random 24-byte nonces per encryption operation.

| Ciphertext | Key | Associated Data (UTF-8) | Purpose |
| --- | --- | --- | --- |
| `wrappedByPassword` | KEK | `talachabi:v1:wrap:password` | Prevents context confusion with recovery wrap or item blobs |
| `wrappedByRecovery` | Recovery Key | `talachabi:v1:wrap:recovery` | Prevents context confusion with password wrap or item blobs |
| `items[i].ct` | VK | `talachabi:v1:item:<id>:<rev>` | Binds ciphertext to vault version, item UUID, and revision; prevents swapping blobs between items or silent rollback |

Wrong master passwords or wrong recovery keys are detected strictly via AEAD tag verification failure (`SodiumException`). No separate password verification hash is stored.

## 3. Threat Model

| Threat | Mitigation |
| --- | --- |
| Cloud storage compromise (Google Drive `appDataFolder` leaked) | Attacker obtains only Argon2id-wrapped VK and XChaCha20-Poly1305 encrypted item blobs. Titles, URLs, usernames, passwords, and notes are encrypted. |
| Offline brute-force against stolen vault file | Argon2id (64 MiB, 3 iterations) slows GPU/ASIC cracking; live `zxcvbn` strength meter encourages strong master passwords/passphrases. |
| Plaintext secrets left in device storage or logs | Encrypted vault file written atomically; zero debug logging of secrets; automated storage inspection test verifies no master password, VK, or item secrets appear on disk. |
| Memory scraping while locked | VK is held in memory only while unlocked and zero-filled (`zeroBytes` / `SecureKey.dispose`) immediately on lock. |
| Shoulder surfing / screenshots / task switcher preview | Android `FLAG_SECURE` enabled by default on all vault screens; passwords masked by default with 15s auto-hide after reveal. |
| Clipboard sniffing / keyboard history | Android 13+ `EXTRA_IS_SENSITIVE` flag set on copied secrets; clipboard auto-cleared after configurable timeout (default 30s). |
| Local brute-force on unlocked device | Exponential backoff delay after 5 consecutive failed unlock attempts; biometrics gated by OS Keystore/Keychain and require master password after reboot, 5 failures, or 7 days. |
| Ciphertext substitution / replay during sync | AEAD AAD binds every ciphertext to vault version `v`, item `id`, and revision `rev`. |
| Rooted / jailbroken device | Non-blocking warning shown to inform the user of elevated OS-level risk without locking them out of their own data. |
| Network interception / unexpected outbound calls | Phase 0 & 1 make zero network requests. Later phases restrict communication strictly to Google Drive API, Firebase Auth, and opt-in HIBP k-anonymity range API. |

## 4. Security Checklist (Definition of Done)

### Phase 0
- [x] AGPL-3.0 license selected and committed (`LICENSE`).
- [x] `docs/SECURITY.md` threat model documented.
- [x] `docs/TEST_VECTORS.json` verified against real libsodium primitives.
- [x] Zero analytics, crashlytics, telemetry, or ad SDK dependencies.
- [x] Offline bundled fonts (Inter, Hind Siliguri, JetBrains Mono) — no network font fetching.

### Phase 1
- [x] Argon2id KDF + XChaCha20-Poly1305 AEAD exclusively via `libsodium`.
- [x] AEAD AAD binds `v`, `id`, and `rev` for items and wrap purpose for VK wraps.
- [x] Wrong password/recovery key fails cleanly via AEAD verification without leaking hints.
- [x] VK zeroed from memory on lock; auto-lock on background, screen off, and idle timeout (`never` disallowed on mobile).
- [x] Android `FLAG_SECURE` enabled by default (user toggle in Settings).
- [x] Clipboard uses Android sensitive flag and auto-clears after configurable timeout (default 30s).
- [x] Biometric unlock enforces master password re-entry after reboot, 5 failed attempts, or 7 days.
- [x] Local exponential backoff after 5 failed unlock attempts.
- [x] Non-blocking root/jailbreak warning implemented.
- [x] Automated storage inspection test confirms zero plaintext secrets on disk.
- [x] No sensitive values printed or logged in debug or release builds.

### Phase 2
- [x] Google Sign-In requests ONLY `https://www.googleapis.com/auth/drive.appdata` (never broad Drive access).
- [x] Firebase Auth used strictly for identity; Google ID tokens and Firebase UIDs are never used as encryption keys.
- [x] `GoogleDriveAppDataClient` stores one hidden `talachabi-vault.json` in `spaces=appDataFolder` with `If-Match` ETag concurrency checks (`412` retry loop).
- [x] Remote items undergo full XChaCha20-Poly1305 AEAD verification before merging into local state.
- [x] Zero-knowledge cloud audit test verifies no plaintext titles, usernames, passwords, or master passwords ever reach Drive.
- [x] Works fully offline; missing Firebase config degrades gracefully to Local-only mode without crashing.

### Phase 3
- [x] Official Android `AutofillService` (`BIND_AUTOFILL_SERVICE`) — 100% accessibility-free (zero AccessibilityService declaration or permission).
- [x] Android 11+ Inline Keyboard Suggestions supported (`androidx.autofill:autofill:1.1.0`, `supportsInlineSuggestions="true"`).
- [x] Strict domain/package matching (`AutofillMatcher`): exact host or eTLD+1 match, browsers fail-closed if `webDomain` is missing or cross-origin ambiguous, and mismatched domains never fill.
- [x] Mandatory biometric prompt before filling whenever device biometrics are available.
- [x] Save-new-login prompt keeps captured credentials strictly in ephemeral RAM (`PendingAutofillSaveHolder` with 2-minute TTL & immediate wipe on consume) — never written to disk or Intent extras.

### Phase 4
- [x] Chrome MV3 extension uses `libsodium-wrappers-sumo` and passes 100% of shared `docs/TEST_VECTORS.json` byte-for-byte with Flutter/Dart.
- [x] Decrypted vault items and active VK live ONLY in Service Worker RAM / `chrome.storage.session` (`TRUSTED_CONTEXTS` access level), NEVER in `chrome.storage.local`.
- [x] Auto-lock via `chrome.alarms` zeroes VK in RAM and clears `chrome.storage.session`.
- [x] Content script injects only into top-level frames (`all_frames: false`), verifies `isSafeFrameForFill` (HTTPS/localhost, same-origin top frame, exact registrable domain), and NEVER fills into cross-origin iframes.
- [x] `chrome.identity` OAuth requests ONLY `https://www.googleapis.com/auth/drive.appdata`.

### Phase 5
- [x] TOTP (RFC 6238 / RFC 4226) secrets are stored strictly inside encrypted item ciphertexts (`ct`) and generated locally with zero network calls.
- [x] HIBP breach checking is strictly opt-in (OFF by default) and uses k-anonymity: sends ONLY the first 5 uppercase hex characters of the SHA-1 password hash to `https://api.pwnedpasswords.com/range/<prefix>` with `Add-Padding: true`; full hashes and plaintext passwords never leave the device.
- [x] Plain CSV export is gated behind an explicit danger warning dialog explaining that exported data is completely unencrypted; encrypted Talachabi JSON export remains the recommended backup option.
- [x] All 6 item types (`login`, `card`, `note`, `identity` with optional NID, `wifi`, `api_key`), password history, and Passkey groundwork (`PasskeyCredential`) are encrypted end-to-end inside item blobs with AEAD AAD binding (`talachabi:v1:item:<id>:<rev>`).
- [x] Sensitive fields (passwords, card numbers, CVV, NID, Wi-Fi passwords, API keys) are masked by default with 15-second auto-hide on reveal and copied using the sensitive clipboard flag + auto-clear timer.

### Phase 6
- [x] **iOS Runner & Credential Provider Extension:** Privacy blur overlay prevents App Switcher snapshots, `UIPasteboard` uses `.localOnly: true` + expiration to block Universal Clipboard / Handoff leaks, non-blocking jailbreak indicator check implemented, and `ASCredentialProviderViewController` enforces user interaction + `LAContext` biometrics + strict `TalachabiDomainMatcher` (never fills mismatched domains).
- [x] **Apple Sign-In Storage Hygiene:** Sign in with Apple is strictly identity-only; users explicitly choose between linking a Google account solely for `drive.appdata` storage or staying Local-only with encrypted JSON backups.
- [x] **Windows Native Protection:** `SetWindowDisplayAffinity(WDA_EXCLUDEFROMCAPTURE)` blocks screenshots by default, and Win32 clipboard sets `ExcludeClipboardContentFromMonitorProcessing`, `CanIncludeInClipboardHistory = 0`, and `CanUploadClipboardDataToCloud = 0`.
- [x] **macOS Native Protection:** `NSWindow.sharingType = .none` blocks screen capture by default, `NSPasteboard` marks copied secrets with `org.nspasteboard.ConcealedType` + `TransientType`, and App Sandbox entitlements allow only outbound client HTTPS (`com.apple.security.network.client`).
- [x] **Auto-Lock Enforcement:** `AutoLockDuration.never` is strictly restricted to desktop platforms (`isDesktopPlatformProvider`); mobile builds reject it both in UI and deserialization (`AppSettings.fromJson`).
- [x] **Desktop Keyboard Shortcuts:** `Ctrl/Cmd + L` locks immediately and zeroes VK in memory; keyboard activity resets idle timer without ever logging keystrokes.

### Phase 7
- [x] **Android Release Hardening:** R8 code & resource shrinking (`isMinifyEnabled = true`, `isShrinkResources = true`), release log stripping (`proguard-rules.pro`), cleartext HTTP disabled (`usesCleartextTraffic="false"` + `network_security_config.xml`), and Android 12+ cloud/device backup blocked (`data_extraction_rules.xml`).
- [x] **Reproducible Builds & F-Droid Readiness:** Disabled Google Play `dependenciesInfo` block (`includeInApk = false`, `includeInBundle = false`), added deterministic build scripts (`scripts/reproducible_build.sh` / `.ps1`) with 25 MB APK budget guard & SHA-256 checksums, `docs/REPRODUCIBLE_BUILDS.md`, `metadata/com.talachabi.talachabi.yml`, and EN/BN Fastlane metadata.
- [x] **Public Threat Model & Audit Package:** Published `docs/THREAT_MODEL.md` (formal adversary models A1–A7 + out-of-scope boundaries) and `docs/SECURITY_AUDIT_SCOPE.md` for independent third-party cryptographers.
- [x] **Bug Bounty & Privacy Governance:** Added root `SECURITY.md`, `docs/BUG_BOUNTY.md` (safe harbor, private advisory reporting, SLAs, severity tiers), and store-compliant zero-telemetry `PRIVACY.md`.
- [x] **Automated Hardening Verification:** `apps/mobile/test/hardening_audit_test.dart` programmatically asserts manifest flags, zero AccessibilityService, R8/F-Droid Gradle settings, zero telemetry dependencies, required governance artifacts, and About Audit Status UI.
