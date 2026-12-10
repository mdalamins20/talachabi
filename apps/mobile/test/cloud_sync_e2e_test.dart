import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sodium/sodium_sumo.dart';
import 'package:sync_drive/sync_drive.dart';
import 'package:talachabi/data/repositories/vault_repository.dart';
import 'package:talachabi/data/services/cloud_auth_service.dart';
import 'package:talachabi/data/services/local_vault_storage.dart';
import 'package:talachabi/data/services/settings_storage_service.dart';
import 'package:talachabi/state/app_providers.dart';
import 'package:talachabi/state/sync_controller.dart';
import 'package:talachabi/talachabi_app.dart';
import 'package:vault_model/vault_model.dart';

import 'test_helpers.dart';

class _FakeCloudAuthGateway implements CloudAuthGateway {
  static const _defaultAccount = CloudAccount(email: 'alice@example.com');
  CloudAccount? _current;

  @override
  CloudAccount? get currentAccount => _current;

  @override
  Future<String?> getDriveAccessToken() async =>
      _current != null ? 'fake-appdata-token' : null;

  @override
  Future<CloudAccount?> restoreSessionSilently() async => _current;

  @override
  Future<CloudAccount?> signInWithGoogle() async {
    _current = _defaultAccount;
    return _current;
  }

  @override
  Future<CloudAccount?> signInWithApple() async {
    _current = const CloudAccount(
      email: 'alice@icloud.com',
      provider: CloudAuthProvider.apple,
    );
    return _current;
  }

  @override
  Future<CloudAccount?> linkGoogleForDriveStorage() async {
    _current = CloudAccount(
      email: _current?.email ?? _defaultAccount.email,
      provider: _current?.provider ?? CloudAuthProvider.google,
      driveEmail: _defaultAccount.email,
    );
    return _current;
  }

  @override
  Future<void> signOut() async {
    _current = null;
  }
}

/// Shared simulated Google Drive `appDataFolder` with ETag concurrency + offline switch.
class _InMemoryDriveServer implements DriveVaultSyncClient {
  bool isOffline = false;
  int _etagSeq = 0;
  String _etag = '';
  VaultEnvelope? stored;

  @override
  Future<RemoteVaultSnapshot?> downloadVault() async {
    if (isOffline) throw const SyncOfflineException();
    if (stored == null) return null;
    return RemoteVaultSnapshot(
      fileId: 'drive-file-1',
      etag: _etag,
      envelope: stored!,
    );
  }

  @override
  Future<({String fileId, String etag})> uploadVault({
    required VaultEnvelope envelope,
    String? knownFileId,
    String? expectedEtag,
  }) async {
    if (isOffline) throw const SyncOfflineException();
    if (stored != null && expectedEtag != null && expectedEtag != _etag) {
      throw const SyncConflictException();
    }
    _etagSeq++;
    _etag = '"etag-$_etagSeq"';
    stored = envelope;
    return (fileId: 'drive-file-1', etag: _etag);
  }
}

void main() {
  late SodiumSumo sodium;

  setUpAll(() async {
    sodium = await loadFlutterTestSodium();
  });

  group('Phase 2 two-device zero-knowledge cloud sync', () {
    late Directory dirA;
    late Directory dirB;
    late _InMemoryDriveServer driveServer;

    setUp(() async {
      dirA = await Directory.systemTemp.createTemp('talachabi_devA_');
      dirB = await Directory.systemTemp.createTemp('talachabi_devB_');
      driveServer = _InMemoryDriveServer();
    });

    tearDown(() async {
      for (final d in [dirA, dirB]) {
        try {
          if (await d.exists()) await d.delete(recursive: true);
        } catch (_) {}
      }
    });

    ProviderContainer makeDevice(Directory dir, _FakeCloudAuthGateway auth) {
      return ProviderContainer(
        overrides: [
          sodiumProvider.overrideWithValue(sodium),
          localVaultStorageProvider.overrideWithValue(
            LocalVaultStorage(overrideDirectory: dir),
          ),
          settingsStorageProvider.overrideWithValue(
            SettingsStorageService(overrideDirectory: dir),
          ),
          vaultRepositoryProvider.overrideWith(
            (ref) => VaultRepository(
              crypto: ref.watch(coreCryptoProvider),
              storage: ref.watch(localVaultStorageProvider),
              kdfMemKiB: 8192,
              kdfIter: 2,
            ),
          ),
          cloudAuthGatewayProvider.overrideWithValue(auth),
          driveSyncClientProvider.overrideWithValue(driveServer),
          syncDebounceDurationProvider.overrideWithValue(
            const Duration(milliseconds: 20),
          ),
        ],
      );
    }

    test('Device A vault restores on Device B, offline edits on both merge cleanly, and Drive sees zero plaintext', () async {
      const masterPw = 'Shared-Master-Password-2026!';
      final authA = _FakeCloudAuthGateway();
      final authB = _FakeCloudAuthGateway();
      final devA = makeDevice(dirA, authA);
      final devB = makeDevice(dirB, authB);
      addTearDown(devA.dispose);
      addTearDown(devB.dispose);

      // 1. Device A creates vault, adds GitHub & OldAccount, signs in and syncs to Drive.
      await devA.read(vaultSessionProvider.notifier).initialize(
            minSplashDuration: Duration.zero,
          );
      await devA.read(vaultSessionProvider.notifier).createVault(masterPw);
      devA.read(vaultSessionProvider.notifier).confirmRecoveryKeySaved();

      final now = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
      final githubItem = await devA.read(vaultSessionProvider.notifier).saveItem(
            VaultItem(
              id: VaultItem.generateId(),
              type: VaultItemType.login,
              title: 'GitHub',
              createdAt: now,
              updatedAt: now,
              login: const LoginData(
                username: 'mdalamins20',
                password: 'Initial-Gh-Password!',
              ),
            ),
          );
      final oldItem = await devA.read(vaultSessionProvider.notifier).saveItem(
            VaultItem(
              id: VaultItem.generateId(),
              type: VaultItemType.login,
              title: 'OldAccount',
              createdAt: now,
              updatedAt: now,
              login: const LoginData(
                username: 'old@example.com',
                password: 'Old-Secret-Value!',
              ),
            ),
          );

      final signedInA = await devA.read(syncStatusProvider.notifier).signInForSync();
      expect(signedInA, isTrue);
      expect(devA.read(syncStatusProvider).state, equals(SyncState.synced));
      expect(driveServer.stored, isNotNull);

      // ZERO-KNOWLEDGE CLOUD AUDIT: Raw JSON on Google Drive must contain zero plaintext secrets.
      final cloudJson = driveServer.stored!.toJsonString();
      expect(cloudJson, isNot(contains(masterPw)));
      expect(cloudJson, isNot(contains('GitHub')));
      expect(cloudJson, isNot(contains('mdalamins20')));
      expect(cloudJson, isNot(contains('Initial-Gh-Password!')));
      expect(cloudJson, isNot(contains('OldAccount')));

      // 2. Fresh Device B signs in, restores remote vault, and unlocks with master password.
      await devB.read(vaultSessionProvider.notifier).initialize(
            minSplashDuration: Duration.zero,
          );
      expect(devB.read(vaultSessionProvider).phase, equals(VaultSessionPhase.noVault));

      final restoreOutcome = await devB
          .read(syncStatusProvider.notifier)
          .signInAndRestoreRemoteVault();
      expect(restoreOutcome, equals(CloudRestoreOutcome.restoredRemoteVault));
      expect(devB.read(vaultSessionProvider).phase, equals(VaultSessionPhase.locked));

      final unlockedB =
          await devB.read(vaultSessionProvider.notifier).unlockWithPassword(masterPw);
      expect(unlockedB, isTrue);
      expect(
        devB.read(vaultSessionProvider).credentialItems.map((e) => e.title).toList(),
        equals(['GitHub', 'OldAccount']),
      );

      // 3. BOTH devices go OFFLINE and perform concurrent edits.
      driveServer.isOffline = true;

      // Device A edits GitHub + adds Email offline.
      await devA.read(vaultSessionProvider.notifier).saveItem(
            githubItem.copyWith(
              login: githubItem.login!.copyWith(password: 'DeviceA-Edit-Pass!'),
            ),
          );
      await devA.read(vaultSessionProvider.notifier).saveItem(
            VaultItem(
              id: VaultItem.generateId(),
              type: VaultItemType.login,
              title: 'Email',
              createdAt: now,
              updatedAt: now,
              login: const LoginData(username: 'a@mail.com', password: 'Email-Pass-1!'),
            ),
          );
      await devA.read(syncStatusProvider.notifier).syncNow();
      expect(devA.read(syncStatusProvider).state, equals(SyncState.offline));

      // Wait >1s so Device B's edit has strictly newer Unix second `updatedAt` for deterministic tie-break.
      await Future<void>.delayed(const Duration(milliseconds: 1100));

      // Device B edits GitHub (newer timestamp) + deletes OldAccount + adds Bank offline.
      final devBGithub = devB
          .read(vaultSessionProvider)
          .credentialItems
          .firstWhere((e) => e.id == githubItem.id);
      await devB.read(vaultSessionProvider.notifier).saveItem(
            devBGithub.copyWith(
              login: devBGithub.login!.copyWith(password: 'DeviceB-Newer-Pass!'),
            ),
          );
      await devB.read(vaultSessionProvider.notifier).deleteItem(oldItem.id);
      await devB.read(vaultSessionProvider.notifier).saveItem(
            VaultItem(
              id: VaultItem.generateId(),
              type: VaultItemType.login,
              title: 'Bank',
              createdAt: now,
              updatedAt: now,
              login: const LoginData(username: 'acct', password: 'Bank-Pass-2!'),
            ),
          );
      await devB.read(syncStatusProvider.notifier).syncNow();
      expect(devB.read(syncStatusProvider).state, equals(SyncState.offline));

      // 4. Both devices return ONLINE and sync.
      driveServer.isOffline = false;
      await devA.read(syncStatusProvider.notifier).syncNow();
      await devB.read(syncStatusProvider.notifier).syncNow();
      await devA.read(syncStatusProvider.notifier).syncNow();

      expect(devA.read(syncStatusProvider).state, equals(SyncState.synced));
      expect(devB.read(syncStatusProvider).state, equals(SyncState.synced));

      // Both devices must show identical merged items: Bank, Email, GitHub (with DeviceB's newer password).
      final titlesA = devA
          .read(vaultSessionProvider)
          .credentialItems
          .map((e) => e.title)
          .toList();
      final titlesB = devB
          .read(vaultSessionProvider)
          .credentialItems
          .map((e) => e.title)
          .toList();
      expect(titlesA, equals(['Bank', 'Email', 'GitHub']));
      expect(titlesB, equals(['Bank', 'Email', 'GitHub']));

      final mergedGhA = devA
          .read(vaultSessionProvider)
          .credentialItems
          .firstWhere((e) => e.id == githubItem.id);
      final mergedGhB = devB
          .read(vaultSessionProvider)
          .credentialItems
          .firstWhere((e) => e.id == githubItem.id);
      expect(mergedGhA.login?.password, equals('DeviceB-Newer-Pass!'));
      expect(mergedGhB.login?.password, equals('DeviceB-Newer-Pass!'));
    });

    testWidgets('New-device UI restore flow opens Unlock with Google email and Settings Sync controls', (tester) async {
      const masterPw = 'DeviceB-Restore-Pass-2026!';

      // Seed cloud Drive from Device A first.
      final devA = makeDevice(dirA, _FakeCloudAuthGateway());
      addTearDown(devA.dispose);
      await tester.runAsync(() async {
        await devA
            .read(vaultSessionProvider.notifier)
            .initialize(minSplashDuration: Duration.zero);
        await devA.read(vaultSessionProvider.notifier).createVault(masterPw);
        devA.read(vaultSessionProvider.notifier).confirmRecoveryKeySaved();
        final now = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
        await devA.read(vaultSessionProvider.notifier).saveItem(
              VaultItem(
                id: VaultItem.generateId(),
                type: VaultItemType.login,
                title: 'Gmail',
                createdAt: now,
                updatedAt: now,
                login: const LoginData(
                  username: 'alice@example.com',
                  password: 'Gmail-Secret-Password!',
                ),
              ),
            );
        await devA.read(syncStatusProvider.notifier).signInForSync();
      });

      Future<void> pumpUntil(Finder finder) async {
        for (var i = 0; i < 20; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pump(const Duration(milliseconds: 100));
          if (finder.evaluate().isNotEmpty) {
            await tester.pumpAndSettle();
            return;
          }
        }
        await tester.pumpAndSettle();
      }

      // Launch fresh Device B UI
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sodiumProvider.overrideWithValue(sodium),
            localVaultStorageProvider.overrideWithValue(
              LocalVaultStorage(overrideDirectory: dirB),
            ),
            settingsStorageProvider.overrideWithValue(
              SettingsStorageService(overrideDirectory: dirB),
            ),
            vaultRepositoryProvider.overrideWith(
              (ref) => VaultRepository(
                crypto: ref.watch(coreCryptoProvider),
                storage: ref.watch(localVaultStorageProvider),
                kdfMemKiB: 8192,
                kdfIter: 2,
              ),
            ),
            cloudAuthGatewayProvider.overrideWithValue(_FakeCloudAuthGateway()),
            driveSyncClientProvider.overrideWithValue(driveServer),
            syncDebounceDurationProvider.overrideWithValue(
              const Duration(milliseconds: 20),
            ),
          ],
          child: const TalachabiApp(),
        ),
      );

      // Lands on Onboarding -> tap Restore from Google Drive
      await pumpUntil(find.byKey(const Key('restore_from_drive_button')));
      await tester.tap(find.byKey(const Key('restore_from_drive_button')));
      await pumpUntil(find.text('Unlock vault'));

      // Unlock screen displays signed-in Google email in muted text
      expect(find.text('alice@example.com'), findsOneWidget);

      // Unlock with master password -> restored Gmail item appears!
      await tester.enterText(
        find.byKey(const Key('unlock_password_field')),
        masterPw,
      );
      await tester.tap(find.byKey(const Key('unlock_submit_button')));
      await pumpUntil(find.text('Gmail'));
      expect(find.text('Gmail'), findsOneWidget);
      expect(find.byKey(const Key('vault_sync_status_button')), findsOneWidget);

      // Open Settings tab -> verify Sync card & Sign out cleanly
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      final signOutTile = find.byKey(const Key('settings_sign_out_tile'));
      await tester.scrollUntilVisible(
        signOutTile,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(signOutTile);
      await tester.pumpAndSettle();
      expect(find.text('alice@example.com'), findsOneWidget);
      expect(find.text('Synced with Google Drive'), findsOneWidget);

      await tester.tap(signOutTile);
      await tester.pumpAndSettle();
      final googleSignInTile = find.byKey(const Key('settings_google_signin_tile'));
      await tester.scrollUntilVisible(
        googleSignInTile,
        -200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Sign in with Google'), findsOneWidget);
    });
  });
}
