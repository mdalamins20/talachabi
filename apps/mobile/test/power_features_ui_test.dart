import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sodium/sodium_sumo.dart';
import 'package:talachabi/data/repositories/vault_repository.dart';
import 'package:talachabi/data/services/hibp_breach_service.dart';
import 'package:talachabi/data/services/local_vault_storage.dart';
import 'package:talachabi/data/services/settings_storage_service.dart';
import 'package:talachabi/domain/models/vault_health.dart';
import 'package:talachabi/state/app_providers.dart';
import 'package:talachabi/talachabi_app.dart';
import 'package:vault_model/vault_model.dart';

import 'test_helpers.dart';

void main() {
  late SodiumSumo sodium;

  setUpAll(() async {
    sodium = await loadFlutterTestSodium();
  });

  group('HIBP k-Anonymity Breach Service (privacy & accuracy)', () {
    test('sends ONLY 5-char SHA-1 prefix with Add-Padding header and never leaks password or full hash', () async {
      // SHA-1("password") = 5BAA61E4C9B93F3F0682250B6CF8331B7EE68FD8
      const pw = 'password';
      final fullHash = HibpBreachService.sha1HexUpper(pw);
      expect(fullHash, equals('5BAA61E4C9B93F3F0682250B6CF8331B7EE68FD8'));

      String? capturedUrl;
      String? addPaddingHeader;

      final mockHttp = MockClient((request) async {
        capturedUrl = request.url.toString();
        addPaddingHeader = request.headers['Add-Padding'];
        expect(request.url.path, isNot(contains(pw)));
        expect(capturedUrl, isNot(contains(fullHash)));
        expect(request.url.path, equals('/range/5BAA6'));
        expect(request.url.pathSegments.last.length, equals(5));
        return http.Response(
          '00000000000000000000000000000000000:0\r\n'
          '1E4C9B93F3F0682250B6CF8331B7EE68FD8:9876543\r\n',
          200,
        );
      });

      final service = HibpBreachService(httpClient: mockHttp);
      final count = await service.checkPassword(pw);
      expect(addPaddingHeader, equals('true'));
      expect(count, equals(9876543));
    });

    test('VaultHealthSummary tracks missing 2FA and breached counts', () {
      final now = DateTime.utc(2026, 12, 2);
      final ts = now.millisecondsSinceEpoch ~/ 1000;
      final summary = VaultHealthSummary.analyze(
        [
          VaultItem(
            id: 'a',
            type: VaultItemType.login,
            title: 'No2FA',
            createdAt: ts,
            updatedAt: ts,
            login: const LoginData(username: 'u', password: 'password'),
          ),
          VaultItem(
            id: 'b',
            type: VaultItemType.login,
            title: 'Has2FA',
            createdAt: ts,
            updatedAt: ts,
            login: const LoginData(
              username: 'u2',
              password: 'Unique-Strong-Password-2026!@#',
              totpSecret: 'JBSWY3DPEHPK3PXP',
            ),
          ),
        ],
        breachedCountsById: const {'a': 5000},
        now: now,
      );

      expect(summary.breachedItems.map((e) => e.id), equals(['a']));
      expect(summary.missing2faItems.map((e) => e.id), equals(['a']));
    });
  });

  group('Phase 5 UI flows (TOTP ring, Card type, Opt-in HIBP, Import)', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('talachabi_p5_ui_');
    });

    tearDown(() async {
      try {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      } catch (_) {}
    });

    testWidgets('renders live TOTP ring, opt-in HIBP scan (off by default), and imports Chrome CSV', (tester) async {
      const masterPw = 'Phase5-Master-Pass-2026!';

      // Seed vault with a login that has a TOTP secret and a weak password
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
        final now = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
        await seed.read(vaultSessionProvider.notifier).saveItem(
              VaultItem(
                id: 'totp-item',
                type: VaultItemType.login,
                title: 'GitHub 2FA',
                createdAt: now,
                updatedAt: now,
                login: const LoginData(
                  username: 'alice',
                  password: 'password',
                  urls: ['https://github.com'],
                  totpSecret: 'JBSWY3DPEHPK3PXP',
                ),
              ),
            );
        seed.dispose();
      });

      final mockHibp = HibpBreachService(
        httpClient: MockClient(
          (_) async => http.Response(
            '1E4C9B93F3F0682250B6CF8331B7EE68FD8:42000\r\n',
            200,
          ),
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
            hibpBreachServiceProvider.overrideWithValue(mockHibp),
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
      await pumpUntil(find.text('GitHub 2FA'));

      // 1. Open Item Detail -> verify live TOTP code card renders!
      await tester.tap(find.text('GitHub 2FA'));
      await pumpUntil(find.byKey(const Key('totp_code_card')));
      expect(find.byKey(const Key('totp_code_text')), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      // 2. Open Health tab -> HIBP opt-in MUST be OFF by default -> toggle ON -> scan!
      await tester.tap(find.text('Health'));
      await tester.pumpAndSettle();
      final optInSwitch = find.byKey(const Key('hibp_opt_in_switch'));
      expect(tester.widget<SwitchListTile>(optInSwitch).value, isFalse);
      expect(find.byKey(const Key('hibp_scan_button')), findsNothing);

      await tester.tap(optInSwitch);
      await pumpUntil(find.byKey(const Key('hibp_scan_button')));
      await tester.tap(find.byKey(const Key('hibp_scan_button')));
      await pumpUntil(find.text('Breached passwords (HIBP)'));
      expect(find.text('Breached passwords (HIBP)'), findsOneWidget);

      // 3. Open Settings -> Import Chrome CSV -> verify imported item appears in Vault!
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      final importTile = find.byKey(const Key('settings_import_tile'));
      await tester.scrollUntilVisible(
        importTile,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(importTile);
      await tester.pumpAndSettle();
      await tester.tap(importTile);
      await pumpUntil(find.byKey(const Key('import_text_field')));

      await tester.enterText(
        find.byKey(const Key('import_text_field')),
        'name,url,username,password,note\nImportedSite,https://imported.example,bob,ImpPass!99,ok\n',
      );
      await tester.tap(find.byKey(const Key('import_confirm_button')));
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 100));
        if (find.byKey(const Key('import_text_field')).evaluate().isEmpty) {
          break;
        }
      }
      await tester.pumpAndSettle();

      await tester.tap(find.text('Vault'));
      await pumpUntil(find.text('ImportedSite'));
      expect(find.text('ImportedSite'), findsOneWidget);
    });
  });
}
