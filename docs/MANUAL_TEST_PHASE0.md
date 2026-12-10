# Manual Test Checklist — Phase 0 (Setup)

- [ ] Repository builds cleanly on Android and desktop with `flutter pub get`.
- [ ] `dart analyze` is clean (0 issues) in `packages/core_crypto`, `packages/vault_model`, and `packages/sync_drive`.
- [ ] `flutter analyze` is clean (0 issues) in `apps/mobile`.
- [ ] `docs/TEST_VECTORS.json` tests pass in the Dart test suite using real `libsodium`.
- [ ] App launches with the dark theme (`#0E1116` background, `#F2B134` brass-key gold primary) by default.
- [ ] Switching language between English (`en`) and Bengali (`bn`) renders Inter (Latin), Hind Siliguri (Bengali with >= 1.5 line-height, no clipped matras), and JetBrains Mono (codes/passwords) with zero network font requests.
- [ ] Light theme (`#F7F8FA` background, `#B7770B` primary) maintains >= 4.5:1 body contrast.
- [ ] LICENSE (AGPL-3.0), `docs/SECURITY.md`, `docs/ARCHITECTURE.md`, `docs/DEPENDENCIES.md`, and `.github/workflows/ci.yml` exist and are up to date.
