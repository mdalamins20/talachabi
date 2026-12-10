# Reproducible Builds & Verification Guide

Talachabi is designed so any independent security researcher or F-Droid build server can compile the exact same binary from source and confirm that the distributed APK/extension contains zero hidden telemetry, backdoors, or unauthorized modifications.

## 1. Reproducibility Measures in Place

1. **No Play DependencyInfo Block:** `apps/mobile/android/app/build.gradle.kts` explicitly sets `dependenciesInfo { includeInApk = false; includeInBundle = false }`, removing Google's non-deterministic encrypted metadata block (required by F-Droid).
2. **Locked Dependencies:** `pubspec.lock` and `apps/extension/package-lock.json` pin exact package versions; scripts invoke `flutter pub get --enforce-lockfile` and `npm ci`.
3. **Deterministic Timestamps & Locale:** Build scripts pin `TZ=UTC`, `LC_ALL=C.UTF-8`, and `SOURCE_DATE_EPOCH` from the tagged Git commit timestamp.
4. **R8 Shrinking + Obfuscation + Split Debug Info:** Release builds run `--obfuscate --split-debug-info` and R8 shrinking (`isMinifyEnabled = true`, `isShrinkResources = true`), keeping per-ABI APKs strictly below 25 MB.
5. **No Network Fonts or Remote Assets:** Inter, Hind Siliguri, and JetBrains Mono are bundled offline in `apps/mobile/assets/fonts/`.

## 2. How to Reproduce an Android APK

```bash
# 1. Check out the exact release tag
git checkout v1.0.0

# 2. Verify pinned Flutter & Dart SDK versions (match CI / release notes)
flutter --version

# 3. Run the deterministic build script
./scripts/reproducible_build.sh
# (Or on Windows PowerShell: .\scripts\reproducible_build.ps1)

# 4. Compare SHA-256 hashes against the published release SHA256SUMS.txt
sha256sum -c build/reproducible/SHA256SUMS.txt
```

### Comparing Signed vs. Unsigned APKs (`apkdiff` / `apksigcopier`)

Because release APKs are signed with the maintainer's private keystore (never committed to Git), use `apksigcopier` or `diffoscope` to compare unsigned contents:

```bash
apksigcopier compare published-arm64-v8a.apk build/reproducible/app-arm64-v8a-release.apk
```

## 3. How to Reproduce the Chrome Extension

```bash
cd apps/extension
npm ci
npm test
npm run build
# Hash the dist/ tree deterministically
find dist -type f | sort | xargs sha256sum
```

## 4. APK Signing Setup (Maintainers Only)

Never commit keystores or passwords. Create an untracked `apps/mobile/android/key.properties` locally:

```properties
storeFile=/absolute/path/to/talachabi-release.jks
storePassword=YOUR_STORE_PASSWORD
keyAlias=talachabi
keyPassword=YOUR_KEY_PASSWORD
```
