# Manual Test Checklist — Phase 7 (Hardening & Release Readiness)

Complete this checklist prior to publishing `v1.0.0` to F-Droid, GitHub Releases, Play Store, App Store, or Chrome Web Store.

## 1. Android Release Hardening & APK Size (< 25 MB)
- [ ] Run `./scripts/reproducible_build.sh` (or `.\scripts\reproducible_build.ps1`) on a clean checkout of tag `v1.0.0`.
- [ ] Confirm `app-arm64-v8a-release.apk` and `app-armeabi-v7a-release.apk` are each strictly under **25 MB**.
- [ ] Confirm `build/reproducible/SHA256SUMS.txt` is generated and debug symbols are separated into `build/reproducible/debug-symbols/`.
- [ ] Inspect the release APK with `apkanalyzer` / `aapt2 dump badging`:
  - `allowBackup=false`, `usesCleartextTraffic=false`.
  - Zero `AccessibilityService` declarations or permissions.
  - Zero Google Play `DependencyInfoBlock` (`dependenciesInfo.includeInApk = false`).
  - Zero Firebase Analytics, Crashlytics, or ad SDK classes.

## 2. Reproducible Build Verification
- [ ] Rebuild `v1.0.0` on a second machine or clean container using the pinned Flutter SDK version.
- [ ] Verify unsigned APK parity via `apksigcopier compare` or matching `SHA256SUMS.txt`.
- [ ] Rebuild Chrome extension (`cd apps/extension && npm ci && npm test && npm run build`) and verify deterministic `dist/` hashes.

## 3. F-Droid & Store Compliance
- [ ] Validate `metadata/com.talachabi.talachabi.yml` with `fdroid lint com.talachabi.talachabi`.
- [ ] Confirm `fastlane/metadata/android/en-US/` and `bn-BD/` descriptions, titles, and changelogs render cleanly with zero "military grade" claims.
- [ ] Confirm `PRIVACY.md` covers zero telemetry, optional Google Drive `appDataFolder`, opt-in HIBP k-anonymity, and clear user data deletion instructions.

## 4. In-App About & Security Transparency
- [ ] Open **Settings → About** in English and Bengali:
  - Version displays `1.0.0`.
  - License displays `GNU AGPL-3.0`.
  - Cryptography displays `libsodium (Argon2id + XChaCha20-Poly1305)`.
  - Security Audit displays `Pre-audit — Ready for independent review (reproducible builds)`.
  - Threat Model & Bug Bounty row displays public repository reference.
- [ ] Confirm `SECURITY.md`, `docs/THREAT_MODEL.md`, `docs/SECURITY_AUDIT_SCOPE.md`, and `docs/BUG_BOUNTY.md` have working GitHub Private Vulnerability Reporting links.
