# Manual Test Checklist — Phase 2 (Cloud Sync)

## 1. Google Sign-In & Drive `appDataFolder` Scope
- [ ] Configure `google-services.json` per `docs/CLOUD_SYNC_SETUP.md` (verify app still runs cleanly in Local-only mode without it).
- [ ] Open Settings → Sync → tap **Sign in with Google**.
- [ ] Verify the Google OAuth consent sheet requests ONLY hidden app-specific Drive storage (`drive.appdata`) and NOT access to normal Drive files.
- [ ] Confirm Settings displays signed-in Google email, `Synced with Google Drive` badge, and last-synced timestamp.
- [ ] Confirm `talachabi-vault.json` does NOT appear in the user's visible Google Drive root folder.

## 2. Device A → Device B New-Device Restore
- [ ] On Device A, create a vault, add 2+ login items, and confirm sync completes.
- [ ] On fresh Device B (no local vault), launch app → tap **Restore vault from Google Drive** on Onboarding.
- [ ] Sign in with the same Google account → app downloads encrypted vault and navigates directly to Unlock Screen displaying the Google email in muted text.
- [ ] Enter wrong master password → fails cleanly with error message.
- [ ] Enter correct master password → all items created on Device A appear on Device B.

## 3. Offline-then-Online Concurrent Conflict Merge
- [ ] Turn on Airplane Mode (offline) on both Device A and Device B.
- [ ] On Device A: edit Item 1, add Item 2 → confirm edits save locally and sync badge shows `Offline`.
- [ ] Wait 2 seconds, then on Device B: edit Item 1, delete Item 3, add Item 4 → confirm local save.
- [ ] Reconnect both devices to the internet → trigger sync (or wait 3s debounce) on both.
- [ ] Verify both devices converge to the exact same items: Item 1 has Device B's newer edit, Item 2 & Item 4 both exist, Item 3 stays deleted.

## 4. Debounced Sync, Master Password Change & Sign Out
- [ ] Edit an item while online → verify automatic sync triggers ~3 seconds later without blocking UI.
- [ ] Tap the compact cloud icon in Vault AppBar or **Sync now** in Settings → verify manual sync works.
- [ ] Change master password on Device A → sync → unlock Device B after sync with the new master password.
- [ ] Tap **Sign out** in Settings → verify sync returns to Local-only mode while local encrypted vault remains intact.
