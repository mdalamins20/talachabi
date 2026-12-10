# Talachabi Architecture

## 1. Monorepo Package Boundaries

Talachabi enforces strict separation of concerns across modular packages:

```text
packages/core_crypto  ---> Pure Dart libsodium wrapper (KDF, AEAD, Key Wrapping, Recovery Key, CSPRNG Generator)
packages/vault_model  ---> Encrypted VaultEnvelope v1 + Decrypted Item Models + Deterministic Conflict Merge
packages/sync_drive   ---> Google Drive appDataFolder sync interface & engine (Phase 2)
apps/mobile           ---> Flutter application (UI, Riverpod state, GoRouter, platform channels, local storage)
apps/extension        ---> Chrome Manifest V3 extension (Phase 4)
```

## 2. Mobile App Layered Architecture (`apps/mobile/lib/`)

```text
lib/
  data/
    services/         # LocalVaultStorage, BiometricKeyService, PlatformSecurityChannel, SettingsStorage, RecoveryPdfService, CloudAuthService
    repositories/     # VaultRepository (orchestrates CoreCrypto + VaultEnvelope + LocalVaultStorage)
  state/              # VaultSessionNotifier, SettingsNotifier, SyncController (Riverpod)
  domain/
    models/           # AppSettings, VaultSessionState, PasswordStrengthResult, HealthSummary
  l10n/               # ARB localization files (app_en.arb, app_bn.arb) + generated AppLocalizations
  ui/
    core/
      theme/          # Dark/Light ColorTokens, StrengthScale, Typography, ThemeData
      routing/        # GoRouter with smooth custom transitions (respecting reduce motion)
      widgets/        # TalachabiLockIcon (animated shackle), StrengthBar, WarningCard, EmptyState, ResponsiveShell
    features/
      splash/
      onboarding/
      create_vault/
      recovery_key/
      unlock/
      vault/
      generator/
      health/
      settings/
```

## 3. Data Flow (Zero-Knowledge Lifecycle)

1. **Create Vault:**
   - User enters Master Password -> evaluated locally by `zxcvbnm`.
   - `CoreCrypto` generates 16-byte salt, 32-byte VK, and 32-byte Recovery Key using `sodium.randombytes`.
   - `KEK = Argon2id(masterPassword, salt)` wraps VK -> `wrappedByPassword`.
   - `RecoveryKey` wraps VK -> `wrappedByRecovery`.
   - `VaultEnvelope(v: 1, ...)` is serialized to JSON and written atomically to `<appDocs>/talachabi-vault.json`.
   - Master password & KEK buffers are zeroed immediately; Recovery Key is shown once and zeroed upon confirmation.
2. **Unlock Vault:**
   - Read encrypted `talachabi-vault.json`.
   - Derive KEK via header KDF params (or retrieve VK via biometric-protected Keystore/Keychain entry if permitted by policy).
   - Unwrap VK using XChaCha20-Poly1305 AEAD; failure throws `VaultAuthException`.
   - Decrypt non-deleted items in memory into `VaultSessionState`.
3. **Lock Vault:**
   - Triggered manually, on background timeout, on screen off, or on idle timeout.
   - Immediately calls `zeroBytes(vk)` and clears all decrypted items from Riverpod state.
   - Router redirects to `/unlock`.
4. **Cloud Sync & New-Device Restore (Phase 2):**
   - `GoogleFirebaseAuthGateway` acquires OAuth 2.0 access token with `drive.appdata` scope only and links Firebase Auth for identity only.
   - `GoogleDriveAppDataClient` reads/writes one hidden file `talachabi-vault.json` inside `spaces=appDataFolder` using `If-Match` ETag optimistic locking.
   - `VaultSyncEngine` downloads remote envelope, verifies every active item's XChaCha20-Poly1305 AEAD tag using active VK, merges deterministically (`rev` -> `updatedAt` -> tombstones), uploads merged envelope, and automatically retries on HTTP 412 concurrent conflict.
   - Triggers automatically on unlock, on edits (3-second debounce), and manually; works completely offline in Local-only mode.
5. **Android Autofill (Phase 3):**
   - `TalachabiAutofillService` parses `AssistStructure` (100% accessibility-free), checks single-origin `webDomain` for browsers, builds Android 11+ `InlinePresentation` + `SaveInfo`, and gates all fills via authentication `PendingIntent` to `MainActivity`.
   - `MainActivity` bridges `com.talachabi/autofill` to Flutter `AutofillController`, which strictly filters credentials via `AutofillMatcher`, prompts biometrics via `BiometricKeyService.verifyBiometricPresence`, and returns an Android `Dataset` only for verified fields.
   - `onSaveRequest` stores captured credentials strictly in ephemeral RAM (`PendingAutofillSaveHolder`) until reviewed and encrypted inside `AddEditItemScreen`.
6. **Chrome MV3 Extension (Phase 4):**
   - `src/crypto/coreCrypto.ts` wraps `libsodium-wrappers-sumo` with byte-identical Argon2id, XChaCha20-Poly1305, AAD, and Base32 Recovery Key verified against `docs/TEST_VECTORS.json`.
   - `src/background/serviceWorker.ts` stores ONLY the encrypted `VaultEnvelope` in `chrome.storage.local`; active VK and pending save prompts live strictly in RAM / `chrome.storage.session` (`TRUSTED_CONTEXTS`), wiped on lock or `chrome.alarms` auto-lock.
   - `src/content/autofillContent.ts` runs only in top frames (`all_frames: false`) and checks `isSafeFrameForFill` before filling, preventing cross-origin iframe credential theft.
7. **Power Features (Phase 5):**
   - **TOTP (RFC 6238):** `TotpGenerator` in `packages/vault_model` parses raw Base32 secrets and `otpauth://totp/...` URIs, computing 6/8-digit rotating codes locally. `TotpCodeCard` renders a 1-second ticking countdown ring in `accent` (`#2DD4BF`) with one-tap sensitive copy.
   - **Opt-in HIBP k-Anonymity:** `HibpBreachService` is OFF by default (`AppSettings.breachCheckEnabled = false`). When explicitly enabled by the user, it hashes each login password locally with SHA-1 and queries `https://api.pwnedpasswords.com/range/<5-char-prefix>` with `Add-Padding: true`, comparing the remaining 35-char suffix locally.
   - **5-Category Password Health:** `VaultHealthSummary` reports weak, reused, old (> 180 days), breached (when scanned), and missing 2FA logins.
   - **Import / Export:** `VaultImportExport` supports Bitwarden JSON/CSV, Chrome CSV, LastPass CSV, and 1Password CSV import, plus Encrypted Talachabi JSON export and warning-gated Plain CSV export.
   - **All 6 Item Types & Passkey Groundwork:** Full CRUD UI for `login` (including TOTP, password history, and encrypted `PasskeyCredential` groundwork), `card`, `note`, `identity` (optional NID), `wifi`, and `api_key`.
8. **Other Platforms — iOS, Windows, Linux & macOS (Phase 6):**
   - **Adaptive Layout & Keyboard Shortcuts:** `HomeShell` uses `LayoutBuilder` breakpoints (`< 840dp` bottom `NavigationBar`, `>= 840dp` compact/extended `NavigationRail`) and `CallbackShortcuts` (`Ctrl/Cmd + F/N/L/G/S/,//` + `F1`) with an EN/BN cheat-sheet dialog (`desktop_shortcuts.dart`).
   - **Apple Sign-In & Storage Choice:** `CloudAuthGateway.signInWithApple` + `linkGoogleForDriveStorage` and `SyncStatus.isAppleWithoutDrive` cleanly separate Apple identity from optional Google Drive `appDataFolder` storage or local encrypted backups.
   - **Native Platform Security Channels (`com.talachabi/security`):**
     - **iOS (`ios/Runner/AppDelegate.swift` + `ios/CredentialProvider/`):** Privacy blur on `willResignActive`, `.localOnly` pasteboard, non-blocking jailbreak warning, and `ASCredentialProviderViewController` + `TalachabiDomainMatcher`.
     - **Windows (`windows/runner/flutter_window.cpp`):** `WDA_EXCLUDEFROMCAPTURE` screen protection + Win32 Clipboard History / Cloud Sync exclusion formats.
     - **macOS (`macos/Runner/MainFlutterWindow.swift`):** `NSWindow.sharingType = .none` + `org.nspasteboard.ConcealedType` / `TransientType` + App Sandbox entitlements.
     - **Linux (`linux/runner/my_application.cc`):** GTK branding, minimum size, and `#0E1116` dark startup background.
