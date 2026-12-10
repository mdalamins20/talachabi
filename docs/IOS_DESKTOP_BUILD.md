# Talachabi — iOS, Windows, Linux & macOS Build Guide (Phase 6)

This guide covers building and configuring Talachabi on iOS and desktop platforms while preserving strict zero-knowledge guarantees.

## 1. iOS Setup & AutoFill Credential Provider Extension

The Flutter iOS runner is hardened in `apps/mobile/ios/Runner/` (`AppDelegate.swift`, `Info.plist`, `Runner.entitlements`), and the AutoFill extension source lives in `apps/mobile/ios/CredentialProvider/`.

### Xcode Target Steps (macOS)

1. Open `apps/mobile/ios/Runner.xcworkspace` in Xcode.
2. Select the **Runner** target → **Signing & Capabilities**:
   - Enable **Sign in with Apple** (`com.apple.developer.applesignin`).
   - Enable **App Groups** → `group.com.talachabi.vault`.
   - Enable **Keychain Sharing** → `$(AppIdentifierPrefix)com.talachabi.shared`.
3. Add the AutoFill extension target: **File → New → Target → AutoFill Credential Provider Extension** named `CredentialProvider`:
   - Replace generated files with `apps/mobile/ios/CredentialProvider/CredentialProviderViewController.swift`, `DomainMatcher.swift`, `Info.plist`, and `CredentialProvider.entitlements`.
   - Enable **AutoFill Credential Provider**, **App Groups** (`group.com.talachabi.vault`), and **Keychain Sharing** (`$(AppIdentifierPrefix)com.talachabi.shared`).
   - Link the `libsodium` XCFramework to decrypt the shared encrypted `talachabi-vault.json` envelope using XChaCha20-Poly1305.
4. For Firebase Auth (Apple Sign-In identity only), place your project's `GoogleService-Info.plist` inside `ios/Runner/` (gitignored).
5. Build locally:
   ```bash
   cd apps/mobile
   flutter pub get && flutter gen-l10n
   flutter build ios --release --no-codesign
   ```

### Apple Sign-In & Storage Policy

- Sign in with Apple provides identity only and has no Google Drive access.
- Inside **Settings → Sync**, Apple users choose between:
  - **(a) Link Google account for sync storage** (`drive.appdata` scope only), or
  - **(b) Stay Local-only** with encrypted JSON backups.
- Native iCloud (CloudKit) sync is planned for a later phase.

## 2. Windows Build

- Native security channel in `apps/mobile/windows/runner/flutter_window.cpp`:
  - Enables `SetWindowDisplayAffinity(WDA_EXCLUDEFROMCAPTURE)` by default to block screen capture of vault contents.
  - Attaches `ExcludeClipboardContentFromMonitorProcessing`, `CanIncludeInClipboardHistory = 0`, and `CanUploadClipboardDataToCloud = 0` so Windows Clipboard History (`Win+V`) and Cloud Clipboard never record copied secrets.
- Prerequisites: Visual Studio 2022 with **Desktop development with C++** workload.
- Build command:
  ```bash
  cd apps/mobile
  flutter pub get && flutter gen-l10n
  flutter build windows --release
  ```

## 3. Linux Build

- GTK runner configured in `apps/mobile/linux/runner/my_application.cc` with dark background `#0E1116` and minimum size `400x600`.
- Prerequisites (Ubuntu/Debian):
  ```bash
  sudo apt-get install -y clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libsecret-1-dev libjsoncpp-dev
  ```
- Build command:
  ```bash
  cd apps/mobile
  flutter pub get && flutter gen-l10n
  flutter build linux --release
  ```

## 4. macOS Build

- Native security channel in `apps/mobile/macos/Runner/MainFlutterWindow.swift`:
  - Sets `NSWindow.sharingType = .none` by default to prevent screen capture.
  - Marks copied secrets with `org.nspasteboard.ConcealedType` and `org.nspasteboard.TransientType`.
- Entitlements (`DebugProfile.entitlements`, `Release.entitlements`) enable App Sandbox and `com.apple.security.network.client` strictly for user-initiated Google Drive sync and opt-in HIBP checks.
- Build command:
  ```bash
  cd apps/mobile
  flutter pub get && flutter gen-l10n
  flutter build macos --release
  ```

## 5. Desktop Keyboard Shortcuts

| Windows / Linux | macOS | Action |
| --- | --- | --- |
| `Ctrl + F` | `⌘ + F` | Focus Vault search bar |
| `Ctrl + N` | `⌘ + N` | Add new vault item |
| `Ctrl + L` | `⌘ + L` | Lock vault immediately (zeroes VK) |
| `Ctrl + G` | `⌘ + G` | Open Password Generator |
| `Ctrl + S` | `⌘ + S` | Sync vault now |
| `Ctrl + ,` | `⌘ + ,` | Open Settings |
| `Ctrl + /` or `F1` | `⌘ + /` or `F1` | Show Keyboard Shortcuts cheat sheet |
