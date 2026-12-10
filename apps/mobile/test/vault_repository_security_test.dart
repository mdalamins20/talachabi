import 'dart:convert';
import 'dart:io';

import 'package:core_crypto/core_crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sodium/sodium_sumo.dart';
import 'package:talachabi/data/repositories/vault_repository.dart';
import 'package:talachabi/data/services/biometric_key_service.dart';
import 'package:talachabi/data/services/local_vault_storage.dart';
import 'package:talachabi/data/services/recovery_pdf_service.dart';
import 'package:talachabi/data/services/settings_storage_service.dart';
import 'package:talachabi/domain/models/app_settings.dart';
import 'package:talachabi/domain/models/vault_health.dart';
import 'package:vault_model/vault_model.dart';

import 'test_helpers.dart';

void main() {
  late SodiumSumo sodium;
  late CoreCrypto crypto;

  setUpAll(() async {
    sodium = await loadFlutterTestSodium();
    crypto = CoreCrypto(sodium);
  });

  group('VaultRepository round-trip & storage security audit', () {
    late Directory tempDir;
    late LocalVaultStorage storage;
    late SettingsStorageService settingsStorage;
    late VaultRepository repo;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('talachabi_vault_test_');
      storage = LocalVaultStorage(overrideDirectory: tempDir);
      settingsStorage = SettingsStorageService(overrideDirectory: tempDir);
      repo = VaultRepository(
        crypto: crypto,
        storage: storage,
        kdfMemKiB: 8192, // Fast safe floor for unit test speed
        kdfIter: 2,
      );
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('round-trips create, add items, lock, unlock, and leaves ZERO plaintext secrets on disk', () async {
      const masterPassword = 'Correct-Horse-Battery-Staple-2026!';
      const secretTitle = 'My Secret Bank';
      const secretUsername = 'secret.user@bank.example';
      const secretPassword = 'UltraSecretBankPass#99';
      const secretUrl = 'https://private-bank.example';
      const secretNotes = 'PIN is 9876';
      const secretFolderName = 'Private Finance';

      final created = await repo.createVault(masterPassword: masterPassword);
      expect(RecoveryKeyCodec.isValid(created.formattedRecoveryKey), isTrue);

      final now = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
      final folder = VaultItem(
        id: VaultItem.generateId(),
        type: VaultItemType.folder,
        title: secretFolderName,
        createdAt: now,
        updatedAt: now,
      );
      final folderSaved = await repo.saveItem(
        currentEnvelope: created.envelope,
        item: folder,
        vaultKey: created.vaultKey,
      );

      final login = VaultItem(
        id: VaultItem.generateId(),
        type: VaultItemType.login,
        title: secretTitle,
        folderId: folder.id,
        favorite: true,
        createdAt: now,
        updatedAt: now,
        notes: secretNotes,
        login: const LoginData(
          username: secretUsername,
          password: secretPassword,
          urls: [secretUrl],
        ),
      );
      await repo.saveItem(
        currentEnvelope: folderSaved.envelope,
        item: login,
        vaultKey: created.vaultKey,
      );

      await settingsStorage.save(const AppSettings(localeCode: 'bn'));
      created.vaultKey.dispose();

      // STORAGE AUDIT: Inspect EVERY file in app storage directory.
      final allFiles = tempDir.listSync(recursive: true).whereType<File>().toList();
      expect(allFiles, isNotEmpty);
      for (final file in allFiles) {
        final rawText = file.readAsStringSync();
        expect(rawText, isNot(contains(masterPassword)));
        expect(rawText, isNot(contains(created.formattedRecoveryKey)));
        expect(rawText, isNot(contains(secretTitle)));
        expect(rawText, isNot(contains(secretUsername)));
        expect(rawText, isNot(contains(secretPassword)));
        expect(rawText, isNot(contains(secretUrl)));
        expect(rawText, isNot(contains(secretNotes)));
        expect(rawText, isNot(contains(secretFolderName)));
      }

      // Wrong password fails cleanly with AuthenticationFailedException.
      await expectLater(
        repo.unlockWithPassword(masterPassword: 'Wrong-Master-Password!'),
        throwsA(isA<AuthenticationFailedException>()),
      );

      // Correct password restores all items accurately.
      final unlocked = await repo.unlockWithPassword(
        masterPassword: masterPassword,
      );
      try {
        expect(unlocked.items, hasLength(2));
        final restoredLogin =
            unlocked.items.firstWhere((e) => e.id == login.id);
        expect(restoredLogin.title, equals(secretTitle));
        expect(restoredLogin.login?.username, equals(secretUsername));
        expect(restoredLogin.login?.password, equals(secretPassword));
        expect(restoredLogin.login?.urls, equals([secretUrl]));
        expect(restoredLogin.notes, equals(secretNotes));
      } finally {
        unlocked.vaultKey.dispose();
      }

      // Recovery Key unlocks the same vault cleanly.
      final recovered = await repo.unlockWithRecoveryKey(
        formattedRecoveryKey: created.formattedRecoveryKey,
      );
      try {
        expect(recovered.items, hasLength(2));
      } finally {
        recovered.vaultKey.dispose();
      }
    });

    test('changeMasterPassword re-wraps VK without re-encrypting items and delete writes tombstone', () async {
      final created = await repo.createVault(masterPassword: 'Old-Master-Pass-123!');
      final now = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
      final item = VaultItem(
        id: VaultItem.generateId(),
        type: VaultItemType.login,
        title: 'GitHub',
        createdAt: now,
        updatedAt: now,
        login: const LoginData(username: 'dev', password: 'gh-secret-value'),
      );
      final saved = await repo.saveItem(
        currentEnvelope: created.envelope,
        item: item,
        vaultKey: created.vaultKey,
      );
      final originalItemCt = saved.envelope.items.single.ctB64;

      final rewrapped = await repo.changeMasterPassword(
        currentEnvelope: saved.envelope,
        currentPassword: 'Old-Master-Pass-123!',
        newPassword: 'New-Strong-Master-Pass-456!',
        activeVaultKey: created.vaultKey,
      );
      // Item ciphertext must be untouched (items are not re-encrypted).
      expect(rewrapped.items.single.ctB64, equals(originalItemCt));

      // Delete writes an encrypted tombstone with rev + 1.
      final afterDelete = await repo.deleteItem(
        currentEnvelope: rewrapped,
        itemId: item.id,
        vaultKey: created.vaultKey,
      );
      expect(afterDelete.items.single.deleted, isTrue);
      expect(afterDelete.items.single.rev, equals(2));
      created.vaultKey.dispose();

      // Old password rejected, new password unlocks empty active items.
      await expectLater(
        repo.unlockWithPassword(masterPassword: 'Old-Master-Pass-123!'),
        throwsA(isA<AuthenticationFailedException>()),
      );
      final unlocked = await repo.unlockWithPassword(
        masterPassword: 'New-Strong-Master-Pass-456!',
      );
      try {
        expect(unlocked.items, isEmpty);
      } finally {
        unlocked.vaultKey.dispose();
      }
    });
  });

  group('Security utilities & offline PDF', () {
    test('RecoveryPdfService produces a valid offline PDF document', () async {
      const pdfService = RecoveryPdfService();
      final key = RecoveryKeyCodec.encode(crypto.generateRecoveryKeyBytes());
      final bytes = await pdfService.buildRecoverySheetPdf(
        formattedRecoveryKey: key,
        createdAtUtc: DateTime.utc(2026, 12, 2),
      );
      expect(bytes.length, greaterThan(500));
      expect(utf8.decode(bytes.sublist(0, 5)), equals('%PDF-'));
    });

    test('exponential backoff triggers strictly after 5 failed attempts', () {
      expect(BiometricKeyService.backoffDelaySeconds(0), equals(0));
      expect(BiometricKeyService.backoffDelaySeconds(4), equals(0));
      expect(BiometricKeyService.backoffDelaySeconds(5), equals(2));
      expect(BiometricKeyService.backoffDelaySeconds(6), equals(4));
      expect(BiometricKeyService.backoffDelaySeconds(7), equals(8));
      expect(BiometricKeyService.backoffDelaySeconds(20), equals(60));
    });

    test('VaultHealthSummary detects weak, reused, and old passwords locally', () {
      final now = DateTime.utc(2026, 12, 2);
      final oldEpoch =
          now.subtract(const Duration(days: 400)).millisecondsSinceEpoch ~/ 1000;
      final freshEpoch = now.millisecondsSinceEpoch ~/ 1000;

      final items = [
        VaultItem(
          id: '1',
          type: VaultItemType.login,
          title: 'WeakSite',
          createdAt: oldEpoch,
          updatedAt: oldEpoch,
          login: const LoginData(username: 'a', password: 'password123'),
        ),
        VaultItem(
          id: '2',
          type: VaultItemType.login,
          title: 'Reused1',
          createdAt: freshEpoch,
          updatedAt: freshEpoch,
          login: const LoginData(username: 'b', password: 'Same-Strong-Pass-987!'),
        ),
        VaultItem(
          id: '3',
          type: VaultItemType.login,
          title: 'Reused2',
          createdAt: freshEpoch,
          updatedAt: freshEpoch,
          login: const LoginData(username: 'c', password: 'Same-Strong-Pass-987!'),
        ),
      ];

      final summary = VaultHealthSummary.analyze(items, now: now);
      expect(summary.totalLogins, equals(3));
      expect(summary.weakItems.map((e) => e.id), contains('1'));
      expect(summary.reusedItems.map((e) => e.id), containsAll(['2', '3']));
      expect(summary.oldItems.map((e) => e.id), contains('1'));
      expect(summary.score, lessThan(80));
    });
  });
}
