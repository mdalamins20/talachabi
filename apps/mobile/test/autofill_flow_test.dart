import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sodium/sodium_sumo.dart';
import 'package:talachabi/data/repositories/vault_repository.dart';
import 'package:talachabi/data/services/autofill_bridge_service.dart';
import 'package:talachabi/data/services/biometric_key_service.dart';
import 'package:talachabi/data/services/local_vault_storage.dart';
import 'package:talachabi/data/services/platform_security_service.dart';
import 'package:talachabi/data/services/settings_storage_service.dart';
import 'package:talachabi/state/app_providers.dart';
import 'package:talachabi/state/autofill_controller.dart';
import 'package:talachabi/talachabi_app.dart';
import 'package:vault_model/vault_model.dart';

import 'test_helpers.dart';

class _FakeAutofillBridge implements AutofillBridgeGateway {
  _FakeAutofillBridge({this.initialRequest});

  AutofillPendingRequest? initialRequest;
  final bool enabled = true;
  void Function(AutofillPendingRequest)? _listener;

  final List<({String username, String password, String title})> filled = [];
  bool cancelled = false;
  bool openedSettings = false;

  void emitIncoming(AutofillPendingRequest request) {
    _listener?.call(request);
  }

  @override
  void setIncomingRequestListener(
    void Function(AutofillPendingRequest request)? listener,
  ) {
    _listener = listener;
  }

  @override
  Future<AutofillPendingRequest?> getPendingRequest() async {
    final req = initialRequest;
    initialRequest = null;
    return req;
  }

  @override
  Future<bool> completeFill({
    required String username,
    required String password,
    required String title,
  }) async {
    filled.add((username: username, password: password, title: title));
    return true;
  }

  @override
  Future<void> cancelAutofill() async {
    cancelled = true;
  }

  @override
  Future<bool> isAutofillServiceEnabled() async => enabled;

  @override
  Future<bool> openAutofillSettings() async {
    openedSettings = true;
    return true;
  }
}

class _FakeBiometricKeyService extends BiometricKeyService {
  _FakeBiometricKeyService({
    required super.crypto,
    required super.platformSecurity,
    this.available = true,
    this.approvePresence = true,
  });

  bool available;
  bool approvePresence;
  int promptCount = 0;

  @override
  Future<bool> isBiometricAvailable() async => available;

  @override
  Future<bool> verifyBiometricPresence({required String localizedReason}) async {
    promptCount++;
    return approvePresence;
  }
}

void main() {
  late SodiumSumo sodium;

  setUpAll(() async {
    sodium = await loadFlutterTestSodium();
  });

  group('Phase 3 Android Autofill security & UI flows', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('talachabi_af_test_');
    });

    tearDown(() async {
      try {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      } catch (_) {}
    });

    Future<void> seedVault(String masterPw) async {
      final container = ProviderContainer(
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
      addTearDown(container.dispose);

      await container
          .read(vaultSessionProvider.notifier)
          .initialize(minSplashDuration: Duration.zero);
      await container.read(vaultSessionProvider.notifier).createVault(masterPw);
      container.read(vaultSessionProvider.notifier).confirmRecoveryKeySaved();

      final now = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
      await container.read(vaultSessionProvider.notifier).saveItem(
            VaultItem(
              id: 'item-github',
              type: VaultItemType.login,
              title: 'GitHub',
              createdAt: now,
              updatedAt: now,
              login: const LoginData(
                username: 'mdalamins20',
                password: 'Gh-Secret-Password-1!',
                urls: ['https://github.com/login'],
              ),
            ),
          );
      await container.read(vaultSessionProvider.notifier).saveItem(
            VaultItem(
              id: 'item-bank',
              type: VaultItemType.login,
              title: 'MyBank',
              createdAt: now,
              updatedAt: now,
              login: const LoginData(
                username: 'bankuser',
                password: 'Bank-Secret-Password-2!',
                urls: ['https://secure.mybank.com.bd'],
              ),
            ),
          );
    }

    test('enforces biometric prompt before filling and blocks mismatched domains at controller layer', () async {
      const masterPw = 'Autofill-Master-2026!';
      await seedVault(masterPw);

      final bridge = _FakeAutofillBridge(
        initialRequest: const AutofillFillRequest(
          target: AutofillTarget(
            packageName: 'com.android.chrome',
            webDomain: 'github.com',
            isBrowser: true,
          ),
          hasUsernameField: true,
          hasPasswordField: true,
        ),
      );
      late _FakeBiometricKeyService fakeBio;

      final container = ProviderContainer(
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
          autofillBridgeProvider.overrideWithValue(bridge),
          biometricKeyServiceProvider.overrideWith((ref) {
            fakeBio = _FakeBiometricKeyService(
              crypto: ref.watch(coreCryptoProvider),
              platformSecurity: PlatformSecurityService(),
              available: true,
              approvePresence: false,
            );
            return fakeBio;
          }),
        ],
      );
      addTearDown(container.dispose);

      await container
          .read(vaultSessionProvider.notifier)
          .initialize(minSplashDuration: Duration.zero);
      await container
          .read(vaultSessionProvider.notifier)
          .unlockWithPassword(masterPw);

      final items = container.read(vaultSessionProvider).credentialItems;
      final githubItem = items.firstWhere((e) => e.id == 'item-github');
      final bankItem = items.firstWhere((e) => e.id == 'item-bank');

      // 1. Attempting to fill a mismatched domain item (MyBank into github.com) MUST be blocked!
      final mismatchOutcome = await container
          .read(autofillProvider.notifier)
          .authenticateAndFill(
            item: bankItem,
            biometricReason: 'Confirm biometrics',
          );
      expect(mismatchOutcome, equals(AutofillFillOutcome.domainMismatchBlocked));
      expect(bridge.filled, isEmpty);

      // 2. Matching item rejected when biometrics fail!
      final rejectedOutcome = await container
          .read(autofillProvider.notifier)
          .authenticateAndFill(
            item: githubItem,
            biometricReason: 'Confirm biometrics',
          );
      expect(rejectedOutcome, equals(AutofillFillOutcome.biometricRejected));
      expect(fakeBio.promptCount, equals(1));
      expect(bridge.filled, isEmpty);

      // 3. Matching item fills cleanly once biometrics succeed!
      fakeBio.approvePresence = true;
      final okOutcome = await container
          .read(autofillProvider.notifier)
          .authenticateAndFill(
            item: githubItem,
            biometricReason: 'Confirm biometrics',
          );
      expect(okOutcome, equals(AutofillFillOutcome.filled));
      expect(fakeBio.promptCount, equals(2));
      expect(bridge.filled, hasLength(1));
      expect(bridge.filled.single.username, equals('mdalamins20'));
      expect(bridge.filled.single.password, equals('Gh-Secret-Password-1!'));
    });

    testWidgets('Chrome mismatched domain shows 0 matches and Chrome save-prompt prefills Add Login', (tester) async {
      const masterPw = 'Autofill-UI-Pass-2026!';
      await tester.runAsync(() => seedVault(masterPw));

      final bridge = _FakeAutofillBridge(
        initialRequest: const AutofillFillRequest(
          target: AutofillTarget(
            packageName: 'com.android.chrome',
            webDomain: 'evil-github.com',
            isBrowser: true,
          ),
          hasUsernameField: true,
          hasPasswordField: true,
        ),
      );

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

      await tester.pumpWidget(
        ProviderScope(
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
            autofillBridgeProvider.overrideWithValue(bridge),
            biometricKeyServiceProvider.overrideWith(
              (ref) => _FakeBiometricKeyService(
                crypto: ref.watch(coreCryptoProvider),
                platformSecurity: PlatformSecurityService(),
                available: true,
                approvePresence: true,
              ),
            ),
          ],
          child: const TalachabiApp(),
        ),
      );

      // Unlock first
      await pumpUntil(find.byKey(const Key('unlock_password_field')));
      await tester.enterText(
        find.byKey(const Key('unlock_password_field')),
        masterPw,
      );
      await tester.tap(find.byKey(const Key('unlock_submit_button')));

      // Lands on AutofillPickerScreen for evil-github.com with ZERO matching logins!
      await pumpUntil(find.byKey(const Key('autofill_target_text')));
      expect(find.text('evil-github.com'), findsOneWidget);
      expect(find.text('No matching logins'), findsOneWidget);
      expect(find.text('GitHub'), findsNothing);
      expect(bridge.filled, isEmpty);

      // Simulate warm-launch Android Autofill Save prompt for a brand new site
      bridge.emitIncoming(
        const AutofillSaveRequest(
          target: AutofillTarget(
            packageName: 'com.android.chrome',
            webDomain: 'example.org',
            isBrowser: true,
          ),
          username: 'newuser@example.org',
          password: 'BrandNew-Autofill-Pass!42',
        ),
      );
      await pumpUntil(find.byKey(const Key('item_save_button')));

      // Verify prefilled form fields and save into encrypted vault!
      expect(find.text('example.org'), findsOneWidget);
      expect(find.text('newuser@example.org'), findsOneWidget);

      final saveBtn = find.byKey(const Key('item_save_button'));
      await tester.ensureVisible(saveBtn);
      await tester.tap(saveBtn);
      await pumpUntil(find.byKey(const Key('lock_vault_button')));

      // Newly saved login is now in the Vault list!
      expect(find.text('example.org'), findsOneWidget);
    });
  });
}
