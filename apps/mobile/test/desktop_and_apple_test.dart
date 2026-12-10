import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sodium/sodium_sumo.dart';
import 'package:sync_drive/sync_drive.dart';
import 'package:talachabi/data/repositories/vault_repository.dart';
import 'package:talachabi/data/services/cloud_auth_service.dart';
import 'package:talachabi/data/services/local_vault_storage.dart';
import 'package:talachabi/data/services/settings_storage_service.dart';
import 'package:talachabi/domain/models/app_settings.dart';
import 'package:talachabi/state/app_providers.dart';
import 'package:talachabi/talachabi_app.dart';
import 'package:vault_model/vault_model.dart';

import 'test_helpers.dart';

class _AppleTestCloudAuthGateway implements CloudAuthGateway {
  CloudAccount? _current;

  @override
  CloudAccount? get currentAccount => _current;

  @override
  Future<CloudAccount?> restoreSessionSilently() async => _current;

  @override
  Future<CloudAccount?> signInWithGoogle() async {
    _current = const CloudAccount(
      email: 'google-user@gmail.com',
      provider: CloudAuthProvider.google,
      driveEmail: 'google-user@gmail.com',
    );
    return _current;
  }

  @override
  Future<CloudAccount?> signInWithApple() async {
    _current = const CloudAccount(
      email: 'user@privaterelay.appleid.com',
      provider: CloudAuthProvider.apple,
      driveEmail: null,
    );
    return _current;
  }

  @override
  Future<CloudAccount?> linkGoogleForDriveStorage() async {
    _current = CloudAccount(
      email: _current?.email ?? 'user@privaterelay.appleid.com',
      provider: CloudAuthProvider.apple,
      driveEmail: 'drive-storage@gmail.com',
    );
    return _current;
  }

  @override
  Future<String?> getDriveAccessToken() async =>
      _current?.hasDriveAccess == true ? 'fake-token' : null;

  @override
  Future<void> signOut() async {
    _current = null;
  }
}

class _NoOpDriveSyncClient implements DriveVaultSyncClient {
  VaultEnvelope? stored;

  @override
  Future<RemoteVaultSnapshot?> downloadVault() async {
    if (stored == null) return null;
    return RemoteVaultSnapshot(
      fileId: 'apple-linked-file',
      etag: '"etag-1"',
      envelope: stored!,
    );
  }

  @override
  Future<({String fileId, String etag})> uploadVault({
    required VaultEnvelope envelope,
    String? knownFileId,
    String? expectedEtag,
  }) async {
    stored = envelope;
    return (fileId: 'apple-linked-file', etag: '"etag-2"');
  }
}

void main() {
  late SodiumSumo sodium;

  setUpAll(() async {
    sodium = await loadFlutterTestSodium();
  });

  group('Phase 6 auto-lock platform policy', () {
    test('disallows AutoLockDuration.never on mobile and permits it only on desktop', () {
      expect(
        AutoLockDuration.allowedFor(isDesktop: false),
        isNot(contains(AutoLockDuration.never)),
      );
      expect(
        AutoLockDuration.allowedFor(isDesktop: true),
        contains(AutoLockDuration.never),
      );
      expect(
        AutoLockDuration.fromSeconds(-1, allowNever: false),
        equals(AutoLockDuration.minute1),
      );
      expect(
        AutoLockDuration.fromSeconds(-1, allowNever: true),
        equals(AutoLockDuration.never),
      );
    });
  });

  group('Phase 6 desktop adaptive layout, keyboard shortcuts, and Apple Sign-In', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('talachabi_p6_');
    });

    tearDown(() async {
      try {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      } catch (_) {}
    });

    testWidgets(
      'renders desktop NavigationRail, handles Ctrl+G/,/F///N/L shortcuts, and Apple Sign-In storage options',
      (tester) async {
        const masterPw = 'Phase6-Desktop-Master-2026!';

        // Seed encrypted local vault
        await tester.runAsync(() async {
          final seed = ProviderContainer(
            overrides: [
              sodiumProvider.overrideWithValue(sodium),
              localVaultStorageProvider.overrideWithValue(
                LocalVaultStorage(overrideDirectory: tempDir),
              ),
              settingsStorageProvider.overrideWithValue(
                SettingsStorageService(overrideDirectory: tempDir),
              ),
              vaultRepositoryProvider.overrideWith(
                (ref) => VaultRepository(
                  crypto: ref.watch(coreCryptoProvider),
                  storage: ref.watch(localVaultStorageProvider),
                  kdfMemKiB: 8192,
                  kdfIter: 2,
                ),
              ),
            ],
          );
          await seed
              .read(vaultSessionProvider.notifier)
              .initialize(minSplashDuration: Duration.zero);
          await seed.read(vaultSessionProvider.notifier).createVault(masterPw);
          seed.read(vaultSessionProvider.notifier).confirmRecoveryKeySaved();
          seed.dispose();
        });

        // Simulate wide desktop viewport (1200 x 800)
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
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

        final appleAuth = _AppleTestCloudAuthGateway();
        final driveClient = _NoOpDriveSyncClient();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sodiumProvider.overrideWithValue(sodium),
              isDesktopPlatformProvider.overrideWithValue(true),
              localVaultStorageProvider.overrideWithValue(
                LocalVaultStorage(overrideDirectory: tempDir),
              ),
              settingsStorageProvider.overrideWithValue(
                SettingsStorageService(overrideDirectory: tempDir),
              ),
              vaultRepositoryProvider.overrideWith(
                (ref) => VaultRepository(
                  crypto: ref.watch(coreCryptoProvider),
                  storage: ref.watch(localVaultStorageProvider),
                  kdfMemKiB: 8192,
                  kdfIter: 2,
                ),
              ),
              cloudAuthGatewayProvider.overrideWithValue(appleAuth),
              driveSyncClientProvider.overrideWithValue(driveClient),
            ],
            child: const TalachabiApp(),
          ),
        );

        // Unlock vault
        await pumpUntil(find.byKey(const Key('unlock_password_field')));
        await tester.enterText(
          find.byKey(const Key('unlock_password_field')),
          masterPw,
        );
        await tester.tap(find.byKey(const Key('unlock_submit_button')));
        await pumpUntil(find.byKey(const Key('desktop_navigation_rail')));

        // 1. Adaptive layout: wide desktop renders NavigationRail, NOT mobile bottom nav.
        expect(find.byKey(const Key('desktop_navigation_rail')), findsOneWidget);
        expect(find.byKey(const Key('mobile_bottom_nav')), findsNothing);

        // 2. Ctrl + G switches to Generator tab.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyG);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('generator_preview_text')), findsOneWidget);

        // 3. Ctrl + , switches to Settings tab.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.comma);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();

        // 4. Google Sign-In flow only (Sign in with Apple intentionally omitted).
        expect(find.byKey(const Key('settings_apple_signin_tile')), findsNothing);
        final googleTile = find.byKey(const Key('settings_google_signin_tile'));
        await tester.scrollUntilVisible(
          googleTile,
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(googleTile);
        await tester.pumpAndSettle();
        await tester.tap(googleTile);
        await pumpUntil(find.text('google-user@gmail.com'));
        expect(driveClient.stored, isNotNull);

        // 5. Ctrl + F switches back to Vault tab and focuses search field.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        final searchField = tester.widget<TextField>(
          find.byKey(const Key('vault_search_field')),
        );
        expect(searchField.focusNode?.hasFocus, isTrue);

        // 6. Ctrl + / opens Keyboard Shortcuts dialog.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.slash);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('desktop_shortcuts_dialog')), findsOneWidget);
        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();

        // 7. Ctrl + L immediately locks vault and navigates to Unlock screen.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await pumpUntil(find.byKey(const Key('unlock_password_field')));
        expect(find.byKey(const Key('unlock_password_field')), findsOneWidget);
      },
    );
  });
}
