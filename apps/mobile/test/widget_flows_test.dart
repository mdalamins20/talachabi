import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sodium/sodium_sumo.dart';
import 'package:talachabi/data/repositories/vault_repository.dart';
import 'package:talachabi/data/services/local_vault_storage.dart';
import 'package:talachabi/data/services/settings_storage_service.dart';
import 'package:talachabi/state/app_providers.dart';
import 'package:talachabi/talachabi_app.dart';

import 'test_helpers.dart';

void main() {
  late SodiumSumo sodium;

  setUpAll(() async {
    sodium = await loadFlutterTestSodium();
  });

  group('Talachabi end-to-end Phase 0 & Phase 1 UI flows', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('talachabi_ui_test_');
    });

    tearDown(() async {
      try {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      } catch (_) {
        // Ignore transient Windows handle release during teardown.
      }
    });

    Widget buildTestApp() {
      return ProviderScope(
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
        child: const TalachabiApp(),
      );
    }

    Future<void> pumpUntilFound(
      WidgetTester tester,
      Finder finder, {
      int maxAttempts = 20,
    }) async {
      for (var i = 0; i < maxAttempts; i++) {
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

    testWidgets('Onboarding supports instant EN <-> BN switching and full vault lifecycle', (tester) async {
      await tester.pumpWidget(buildTestApp());
      await pumpUntilFound(tester, find.text('Zero-knowledge by design'));

      // Lands on Onboarding in English
      expect(find.text('Zero-knowledge by design'), findsOneWidget);

      // Switch to Bengali on Onboarding (Phase 0 acceptance criterion)
      await tester.tap(find.text('বাংলা'));
      await pumpUntilFound(tester, find.text('সম্পূর্ণ জিরো-নলেজ সুরক্ষা'));
      expect(find.text('সম্পূর্ণ জিরো-নলেজ সুরক্ষা'), findsOneWidget);

      // Switch back to English and skip to Create Vault
      await tester.tap(find.text('English'));
      await pumpUntilFound(tester, find.text('Skip'));
      await tester.tap(find.text('Skip'));
      await pumpUntilFound(tester, find.text('Create your vault'));

      // Create Vault screen
      expect(find.text('Create your vault'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('create_master_password_field')),
        'Talachabi-Master-Pass-2026!',
      );
      await tester.enterText(
        find.byKey(const Key('confirm_master_password_field')),
        'Talachabi-Master-Pass-2026!',
      );
      await tester.pumpAndSettle();

      final createBtn = find.byKey(const Key('create_vault_submit_button'));
      await tester.ensureVisible(createBtn);
      await tester.tap(createBtn);
      await pumpUntilFound(tester, find.text('Save your Recovery Key'));

      // Recovery Key screen: Continue must be gated by checkbox
      expect(find.text('Save your Recovery Key'), findsOneWidget);
      final continueBtn = find.byKey(const Key('recovery_continue_button'));
      expect(tester.widget<FilledButton>(continueBtn).onPressed, isNull);

      final checkbox = find.byKey(const Key('recovery_saved_checkbox'));
      await tester.ensureVisible(checkbox);
      await tester.tap(checkbox);
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(continueBtn).onPressed, isNotNull);

      await tester.ensureVisible(continueBtn);
      await tester.tap(continueBtn);
      await pumpUntilFound(tester, find.text('Your vault is empty'));

      // Empty Vault screen
      expect(find.text('Your vault is empty'), findsOneWidget);

      // Add a Login item
      await tester.tap(find.byKey(const Key('add_item_fab')));
      await pumpUntilFound(tester, find.byKey(const Key('item_title_field')));

      await tester.enterText(find.byKey(const Key('item_title_field')), 'GitHub');
      await tester.enterText(
        find.byKey(const Key('item_username_field')),
        'mdalamins20',
      );
      await tester.enterText(
        find.byKey(const Key('item_password_field')),
        'Strong-Gh-Pass-987!',
      );
      final saveBtn = find.byKey(const Key('item_save_button'));
      await tester.ensureVisible(saveBtn);
      await tester.tap(saveBtn);
      await pumpUntilFound(tester, find.byKey(const Key('lock_vault_button')));

      // Verify item appears in Vault list
      expect(find.text('GitHub'), findsOneWidget);
      expect(find.text('mdalamins20'), findsOneWidget);

      // Lock the vault
      await tester.tap(find.byKey(const Key('lock_vault_button')));
      await pumpUntilFound(tester, find.text('Unlock vault'));
      expect(find.text('Unlock vault'), findsOneWidget);

      // Wrong password shows clean error
      await tester.enterText(
        find.byKey(const Key('unlock_password_field')),
        'Wrong-Password-000',
      );
      await tester.tap(find.byKey(const Key('unlock_submit_button')));
      await pumpUntilFound(
        tester,
        find.text('Incorrect master password. Please try again.'),
      );
      expect(
        find.text('Incorrect master password. Please try again.'),
        findsOneWidget,
      );

      // Correct password unlocks and restores item
      await tester.enterText(
        find.byKey(const Key('unlock_password_field')),
        'Talachabi-Master-Pass-2026!',
      );
      await tester.tap(find.byKey(const Key('unlock_submit_button')));
      await pumpUntilFound(tester, find.text('GitHub'));
      expect(find.text('GitHub'), findsOneWidget);
    });

    testWidgets('respects 200% text scaling without crashing on Onboarding', (tester) async {
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
          child: buildTestApp(),
        ),
      );
      await pumpUntilFound(tester, find.text('Zero-knowledge by design'));
      expect(tester.takeException(), isNull);
    });
  });
}
