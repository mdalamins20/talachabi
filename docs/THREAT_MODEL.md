# Talachabi Public Threat Model

**Version:** 1.0.0  
**License:** GNU AGPL-3.0  
**Cryptographic Primitive Library:** `libsodium` exclusively (Argon2id + XChaCha20-Poly1305-IETF + OS CSPRNG)

---

## 1. Security Promise & System Boundaries

Talachabi is a **zero-knowledge, serverless** password manager. The developer operates no backend servers, no databases, and no telemetry endpoints. Every secret is encrypted on the user's device before touching disk or Google Drive.

### Allowed Network Endpoints (Complete List)
1. **Google Drive API v3 (`https://www.googleapis.com/drive/v3/...`, `https://www.googleapis.com/upload/drive/v3/...`)** — strictly restricted to OAuth scope `https://www.googleapis.com/auth/drive.appdata` for syncing the single encrypted `talachabi-vault.json` blob.
2. **Firebase Authentication** — identity-only sign-in (Google / Apple). Firebase UIDs and OAuth tokens are **never** used as encryption keys.
3. **Have I Been Pwned Range API (`https://api.pwnedpasswords.com/range/<5-char-prefix>`)** — strictly **opt-in (OFF by default)**, sending only the first 5 uppercase hex characters of the SHA-1 password hash with `Add-Padding: true`.

No analytics, crash reporters, ad SDKs, remote font fetchers, or third-party trackers exist anywhere in the codebase.

---

## 2. Protected Assets

| Asset | Storage Location | Protection |
| --- | --- | --- |
| Master Password | User's memory only | Never persisted, never transmitted, never logged; zeroed after KDF derivation. |
| Key Encryption Key (KEK) | Ephemeral RAM during unlock / password change | Derived via Argon2id (`mem: 65536` KiB, `iter: 3`, `par: 1`, 16-byte random salt); zeroed immediately after VK wrap/unwrap. |
| Vault Key (VK, 32 bytes) | RAM only while unlocked; encrypted on disk inside `wrappedByPassword` and `wrappedByRecovery`; optionally wrapped in OS Keystore / Keychain for biometrics | XChaCha20-Poly1305 AEAD with context-bound AAD (`talachabi:v1:wrap:password` / `talachabi:v1:wrap:recovery`); zeroed on lock (`zeroBytes` / `SecureKey.dispose`). |
| Recovery Key (32 bytes) | Shown once at vault creation / explicit rotation (Base32 13x4 + offline PDF) | Generated from OS CSPRNG; cleared from app memory immediately upon user confirmation. |
| Vault Items (logins, cards, notes, identities, Wi-Fi, API keys, TOTP secrets, password history, passkeys, folder names) | Encrypted blobs inside `talachabi-vault.json` | Individual XChaCha20-Poly1305 AEAD ciphertexts with random 24-byte nonces and AAD `talachabi:v1:item:<id>:<rev>`. |
| Plaintext Sync Metadata (`id`, `rev`, `updatedAt`, `deleted`) | Envelope JSON | Required for deterministic conflict resolution without decrypting on a server. Item titles, URLs, usernames, passwords, TOTP secrets, and notes remain inside `ct`. |

---

## 3. Adversary Models & Mitigations

### A1. Compromised Cloud Provider (Google Drive Account / `appDataFolder` Breached)
- **Capability:** Reads, modifies, deletes, or replays `talachabi-vault.json`.
- **Mitigation:**
  - Confidentiality: Attacker sees only Argon2id parameters, wrapped VK ciphertexts, and encrypted item blobs. Offline cracking is slowed by Argon2id (64 MiB memory-hard KDF) and user master password strength (`zxcvbn` meter).
  - Integrity & anti-substitution: Swapping ciphertexts between items, rolling back revisions, or modifying headers fails Poly1305 AEAD verification (`talachabi:v1:item:<id>:<rev>`). Tampered remote envelopes are rejected before merging (`SyncRemoteCorruptedException`).
  - Concurrency safety: `If-Match` ETag optimistic locking prevents silent overwrite of concurrent device edits (`412` conflict retry loop).

### A2. Active Network Attacker (Public Wi-Fi / MitM)
- **Capability:** Sniffs or tampers with network packets.
- **Mitigation:**
  - Android enforces `usesCleartextTraffic="false"` and `network_security_config.xml` (TLS system trust anchors only).
  - Even if TLS were broken, vault payloads are already end-to-end encrypted by `libsodium` before leaving the device.
  - HIBP queries use k-anonymity + `Add-Padding: true` to resist response-length traffic analysis.

### A3. Lost or Stolen Locked Device
- **Capability:** Forensic extraction of app storage or unencrypted backups.
- **Mitigation:**
  - `android:allowBackup="false"`, `android:fullBackupContent="false"`, and Android 12+ `data_extraction_rules.xml` block Google Auto Backup and device-to-device file extraction.
  - Local `talachabi-vault.json` contains zero plaintext secrets (verified by automated storage inspection test).
  - Biometric unlock requires master password after OS reboot, 5 failed attempts, or every 7 days; exponential backoff delays local brute-force after 5 failed tries.

### A4. Shoulder Surfing, Screenshots, Recents Preview & Unattended Unlocked Device
- **Capability:** Visual observation, screen recording, or picking up an unlocked phone/laptop.
- **Mitigation:**
  - Android `FLAG_SECURE`, iOS `willResignActive` privacy blur, Windows `WDA_EXCLUDEFROMCAPTURE`, and macOS `NSWindow.sharingType = .none` enabled by default.
  - Secrets are masked by default and auto-hide 15 seconds after reveal.
  - Auto-lock triggers on background, screen off, and idle timeout (`never` is strictly disallowed on mobile).
  - Instant lock via `Ctrl/Cmd + L` on desktop.

### A5. Malicious Website, Phishing Domain, or Cross-Origin Iframe
- **Capability:** Tricks autofill into injecting credentials into a lookalike domain (e.g. `google.com.evil.com`), sibling multi-part suffix (`shop.com.bd` vs `evil.com.bd`), insecure HTTP site, or cross-origin iframe.
- **Mitigation:**
  - Strict registrable domain (`eTLD+1`) matching in Dart (`AutofillMatcher`), Chrome extension (`isDomainMatch`), and iOS (`TalachabiDomainMatcher`).
  - Android `AutofillService` fails closed if a browser supplies a missing or ambiguous `webDomain` and requires biometric verification before filling.
  - Chrome MV3 content script runs with `all_frames: false`, verifies `isSafeFrameForFill` (HTTPS/localhost, same-origin top frame), and never fills cross-origin iframes.

### A6. Malicious Local App or Clipboard History Sniffer
- **Capability:** Reads clipboard contents or syncs clipboard across devices.
- **Mitigation:**
  - Android 13+ `ClipDescription.EXTRA_IS_SENSITIVE`, iOS `UIPasteboard` `.localOnly: true` + expiration, Windows `ExcludeClipboardContentFromMonitorProcessing` + `CanIncludeInClipboardHistory = 0` + `CanUploadClipboardDataToCloud = 0`, and macOS `org.nspasteboard.ConcealedType` + `TransientType`.
  - Automatic clipboard clearing after configurable timeout (default 30s) only if clipboard still matches the copied secret.

### A7. Compromised Distribution Channel / Build Tampering
- **Capability:** Injects telemetry or backdoors into a compiled APK or extension package.
- **Mitigation:**
  - 100% AGPL-3.0 open source with reproducible build scripts (`scripts/reproducible_build.sh`), F-Droid metadata (`metadata/com.talachabi.talachabi.yml`), and deterministic `docs/TEST_VECTORS.json` verified in CI.

---

## 4. Explicit Out-of-Scope Threats (Physical / OS Compromise)

Like all client-side password managers, Talachabi cannot protect secrets against:
- An attacker who already holds root/SYSTEM/kernel privileges with an active keylogger or memory dumper while the vault is actively unlocked. (Talachabi displays a non-blocking root/jailbreak warning to alert users of elevated OS risk.)
- A weak, easily guessable master password chosen despite the live `zxcvbn` warning.
- Physical theft of a printed Recovery Key sheet left unsecured.
- Malware reading a user-exported Plain CSV file (explicitly gated behind a loud danger warning dialog).
