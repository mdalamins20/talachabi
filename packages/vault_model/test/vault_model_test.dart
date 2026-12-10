import 'package:test/test.dart';
import 'package:vault_model/vault_model.dart';

void main() {
  group('VaultEnvelope serialization', () {
    test('round-trips JSON schema v1 accurately', () {
      const envelope = VaultEnvelope(
        kdf: EnvelopeKdfHeader(
          alg: 'argon2id',
          saltB64: 'AAAAAAAAAAAAAAAAAAAAAA==',
          mem: 65536,
          iter: 3,
          par: 1,
        ),
        wrappedByPassword: EnvelopeCipherBlob(
          nonceB64: 'BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB',
          ctB64: 'Q0lQSEVSVEVYVA==',
        ),
        wrappedByRecovery: EnvelopeCipherBlob(
          nonceB64: 'CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC',
          ctB64: 'UkVDT1ZFUlk=',
        ),
        items: [
          EncryptedVaultItem(
            id: '550e8400-e29b-41d4-a716-446655440000',
            rev: 7,
            updatedAt: 1730000000,
            deleted: false,
            nonceB64: 'DDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDD',
            ctB64: 'SVRFTTFBQ0s=',
          ),
        ],
      );

      final raw = envelope.toJsonString();
      final decoded = VaultEnvelope.fromJsonString(raw);

      expect(decoded.v, equals(1));
      expect(decoded.kdf.alg, equals('argon2id'));
      expect(decoded.kdf.mem, equals(65536));
      expect(decoded.kdf.iter, equals(3));
      expect(decoded.kdf.par, equals(1));
      expect(decoded.items, hasLength(1));
      expect(decoded.items.first, equals(envelope.items.first));
    });

    test('rejects unsupported vault version', () {
      const invalidJson = '{"v":99,"kdf":{"alg":"argon2id","salt":"a","mem":65536,"iter":3,"par":1},"wrappedByPassword":{"nonce":"a","ct":"b"},"wrappedByRecovery":{"nonce":"a","ct":"b"},"items":[]}';
      expect(
        () => VaultEnvelope.fromJsonString(invalidJson),
        throwsFormatException,
      );
    });
  });

  group('VaultItem serialization & hygiene', () {
    test('round-trips login item with history and custom fields', () {
      final item = VaultItem(
        id: VaultItem.generateId(),
        type: VaultItemType.login,
        title: 'GitHub',
        folderId: 'folder-work',
        tags: const ['dev', '2fa'],
        favorite: true,
        createdAt: 1730000000,
        updatedAt: 1730000500,
        notes: 'Personal coding account',
        customFields: const [
          CustomField(label: 'Recovery Email', value: 'user@example.com'),
        ],
        passwordHistory: const [
          PasswordHistoryEntry(password: 'old-pass-123', changedAt: 1729999000),
        ],
        login: const LoginData(
          username: 'mdalamins20',
          password: 'super-secret-password',
          urls: ['https://github.com'],
          totpSecret: 'JBSWY3DPEHPK3PXP',
        ),
        rev: 3,
      );

      final bytes = item.toUtf8Bytes();
      final restored = VaultItem.fromUtf8Bytes(bytes, rev: 3, deleted: false);

      expect(restored.id, equals(item.id));
      expect(restored.title, equals('GitHub'));
      expect(restored.login?.username, equals('mdalamins20'));
      expect(restored.login?.password, equals('super-secret-password'));
      expect(restored.login?.urls, equals(['https://github.com']));
      expect(restored.login?.totpSecret, equals('JBSWY3DPEHPK3PXP'));
      expect(restored.passwordHistory, hasLength(1));
      expect(restored.customFields, hasLength(1));

      // Hygiene check: toString must never leak secrets.
      final str = restored.toString();
      expect(str, isNot(contains('super-secret-password')));
      expect(str, isNot(contains('JBSWY3DPEHPK3PXP')));
      expect(str, isNot(contains('GitHub')));
    });
  });

  group('VaultMergeEngine', () {
    EncryptedVaultItem makeItem(
      String id, {
      required int rev,
      required int updatedAt,
      bool deleted = false,
      String ct = 'ct',
    }) {
      return EncryptedVaultItem(
        id: id,
        rev: rev,
        updatedAt: updatedAt,
        deleted: deleted,
        nonceB64: 'nonce',
        ctB64: ct,
      );
    }

    test('higher revision wins regardless of older updatedAt', () {
      final local = [makeItem('a', rev: 2, updatedAt: 2000, ct: 'local')];
      final remote = [makeItem('a', rev: 3, updatedAt: 1000, ct: 'remote')];

      final result = VaultMergeEngine.merge(
        localItems: local,
        remoteItems: remote,
      );

      expect(result.mergedItems.single.ctB64, equals('remote'));
      expect(result.localChanged, isTrue);
      expect(result.remoteChanged, isFalse);
    });

    test('equal revision breaks tie by higher updatedAt', () {
      final local = [makeItem('a', rev: 4, updatedAt: 5000, ct: 'newer')];
      final remote = [makeItem('a', rev: 4, updatedAt: 4000, ct: 'older')];

      final result = VaultMergeEngine.merge(
        localItems: local,
        remoteItems: remote,
      );

      expect(result.mergedItems.single.ctB64, equals('newer'));
      expect(result.localChanged, isFalse);
      expect(result.remoteChanged, isTrue);
    });

    test('equal revision and updatedAt prefers tombstone deletion deterministically', () {
      final local = [makeItem('a', rev: 5, updatedAt: 5000, deleted: false)];
      final remote = [makeItem('a', rev: 5, updatedAt: 5000, deleted: true)];

      final r1 = VaultMergeEngine.merge(localItems: local, remoteItems: remote);
      final r2 = VaultMergeEngine.merge(localItems: remote, remoteItems: local);

      expect(r1.mergedItems.single.deleted, isTrue);
      expect(r2.mergedItems.single.deleted, isTrue);
    });

    test('merges disjoint offline creations from both devices', () {
      final local = [makeItem('a', rev: 1, updatedAt: 100)];
      final remote = [makeItem('b', rev: 1, updatedAt: 200)];

      final result = VaultMergeEngine.merge(
        localItems: local,
        remoteItems: remote,
      );

      expect(result.mergedItems.map((e) => e.id), equals(['a', 'b']));
      expect(result.localChanged, isTrue);
      expect(result.remoteChanged, isTrue);
    });
  });
}
