import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:vault_model/vault_model.dart';

void main() {
  group('TotpGenerator (RFC 6238 official test vectors)', () {
    // Official RFC 6238 Appendix B ASCII secret "12345678901234567890"
    final rfcSha1Key = Uint8List.fromList(utf8.encode('12345678901234567890'));

    test('matches official RFC 6238 SHA-1 8-digit vectors exactly', () {
      expect(
        TotpGenerator.generateFromRawKey(
          key: rfcSha1Key,
          unixSeconds: 59,
          digits: 8,
        ),
        equals('94287082'),
      );
      expect(
        TotpGenerator.generateFromRawKey(
          key: rfcSha1Key,
          unixSeconds: 1111111109,
          digits: 8,
        ),
        equals('07081804'),
      );
      expect(
        TotpGenerator.generateFromRawKey(
          key: rfcSha1Key,
          unixSeconds: 1234567890,
          digits: 8,
        ),
        equals('89005924'),
      );
      expect(
        TotpGenerator.generateFromRawKey(
          key: rfcSha1Key,
          unixSeconds: 2000000000,
          digits: 8,
        ),
        equals('69279037'),
      );
    });

    test('parses raw Base32 and otpauth://totp URIs cleanly', () {
      final rawCode = TotpGenerator.generateFromInput(
        'GEZD GNBV GY3T QOJQ GEZD GNBV GY3T QOJQ',
        now: DateTime.fromMillisecondsSinceEpoch(59 * 1000, isUtc: true),
      );
      expect(rawCode, isNotNull);
      expect(rawCode!.code, equals('287082')); // last 6 digits of 94287082
      expect(rawCode.formatted, equals('287 082'));
      expect(rawCode.remainingSeconds, equals(1));

      final uriCode = TotpGenerator.generateFromInput(
        'otpauth://totp/Talachabi:alice@example.com?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&digits=6&period=30&algorithm=SHA1',
        now: DateTime.fromMillisecondsSinceEpoch(59 * 1000, isUtc: true),
      );
      expect(uriCode, isNotNull);
      expect(uriCode!.code, equals('287082'));

      expect(TotpGenerator.generateFromInput('not-valid-***'), isNull);
    });
  });

  group('PasskeyCredential groundwork', () {
    test('round-trips inside LoginData and never leaks private key in toString', () {
      const pk = PasskeyCredential(
        credentialIdB64: 'Y3JlZC0x',
        rpId: 'github.com',
        rpName: 'GitHub',
        userHandleB64: 'dXNlci0x',
        userName: 'mdalamins20',
        privateKeyPkcs8B64: 'SECRET_PKCS8_PRIVATE_KEY_MATERIAL',
        createdAt: 1730000000,
      );
      const item = VaultItem(
        id: 'pk-1',
        type: VaultItemType.login,
        title: 'GitHub Passkey',
        createdAt: 1730000000,
        updatedAt: 1730000000,
        login: LoginData(
          username: 'mdalamins20',
          urls: ['https://github.com'],
          passkey: pk,
        ),
      );

      final restored = VaultItem.fromUtf8Bytes(
        item.toUtf8Bytes(),
        rev: 1,
        deleted: false,
      );
      expect(restored.login?.passkey?.rpId, equals('github.com'));
      expect(
        restored.login?.passkey?.privateKeyPkcs8B64,
        equals('SECRET_PKCS8_PRIVATE_KEY_MATERIAL'),
      );
      expect(
        pk.toString(),
        isNot(contains('SECRET_PKCS8_PRIVATE_KEY_MATERIAL')),
      );
    });
  });

  group('VaultImportExport (Bitwarden JSON/CSV, Chrome, LastPass, 1Password, Plain CSV)', () {
    test('imports Bitwarden JSON including logins, notes, cards, and identities', () {
      const bwJson = '''
      {
        "items": [
          {
            "type": 1,
            "name": "GitHub",
            "favorite": true,
            "notes": "Dev account",
            "login": {
              "username": "alice",
              "password": "pw1",
              "totp": "JBSWY3DPEHPK3PXP",
              "uris": [{"uri": "https://github.com"}]
            }
          },
          {
            "type": 2,
            "name": "Recovery Backup",
            "notes": "Safe combination"
          },
          {
            "type": 3,
            "name": "Visa",
            "card": {
              "cardholderName": "Alice",
              "number": "4111111111111111",
              "expMonth": "12",
              "expYear": "2029",
              "code": "123",
              "brand": "Visa"
            }
          }
        ]
      }
      ''';
      final imported = VaultImportExport.importFromString(bwJson);
      expect(imported, hasLength(3));
      expect(imported[0].type, equals(VaultItemType.login));
      expect(imported[0].login?.totpSecret, equals('JBSWY3DPEHPK3PXP'));
      expect(imported[1].type, equals(VaultItemType.note));
      expect(imported[2].type, equals(VaultItemType.card));
      expect(imported[2].card?.expiry, equals('12/2029'));
    });

    test('imports Bitwarden CSV, Chrome CSV, LastPass CSV, and 1Password CSV', () {
      const bwCsv =
          'folder,favorite,type,name,notes,fields,reprompt,login_uri,login_username,login_password,login_totp\n'
          ',1,login,GitLab,"Note, with comma",,,https://gitlab.com,dev,s3cr3t,JBSWY3DPEHPK3PXP\n';
      final bw = VaultImportExport.importFromString(bwCsv);
      expect(bw.single.title, equals('GitLab'));
      expect(bw.single.notes, equals('Note, with comma'));
      expect(bw.single.login?.totpSecret, equals('JBSWY3DPEHPK3PXP'));

      const chromeCsv =
          'name,url,username,password,note\n'
          'Gmail,https://mail.google.com,user@gmail.com,gm-pass,primary\n';
      final ch = VaultImportExport.importFromString(chromeCsv);
      expect(ch.single.title, equals('Gmail'));
      expect(ch.single.login?.username, equals('user@gmail.com'));

      const lpCsv =
          'url,username,password,totp,extra,name,grouping,fav\n'
          'https://reddit.com,u1,p1,ABCDEF,my extra,Reddit,Social,1\n'
          'http://sn,,,,Secret text,WiFi Note,,0\n';
      final lp = VaultImportExport.importFromString(lpCsv);
      expect(lp, hasLength(2));
      expect(lp[0].favorite, isTrue);
      expect(lp[1].type, equals(VaultItemType.note));

      const opCsv =
          'Title,Url,Username,Password,OTPAuth,Notes\n'
          'Stripe,https://stripe.com,ops@co.io,st-pw,otpauth://totp/Stripe?secret=JBSWY3DPEHPK3PXP,billing\n';
      final op = VaultImportExport.importFromString(opCsv);
      expect(op.single.title, equals('Stripe'));
      expect(op.single.login?.totpSecret, contains('JBSWY3DPEHPK3PXP'));
    });

    test('exports RFC 4180 plain CSV preserving commas and quotes', () {
      final csv = VaultImportExport.exportPlainCsv([
        const VaultItem(
          id: '1',
          type: VaultItemType.login,
          title: 'Bank, Ltd',
          createdAt: 1,
          updatedAt: 1,
          notes: 'Line "quoted"',
          favorite: true,
          login: LoginData(
            username: 'u@b.com',
            password: 'p,w',
            urls: ['https://bank.example'],
            totpSecret: 'JBSWY3DPEHPK3PXP',
          ),
        ),
      ]);
      expect(csv, contains('"Bank, Ltd"'));
      expect(csv, contains('"p,w"'));
      expect(csv, contains('"Line ""quoted"""'));
    });
  });
}
