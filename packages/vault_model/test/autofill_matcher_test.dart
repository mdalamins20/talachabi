import 'package:test/test.dart';
import 'package:vault_model/vault_model.dart';

VaultItem _login(String id, String title, List<String> urls, {bool deleted = false}) {
  return VaultItem(
    id: id,
    type: VaultItemType.login,
    title: title,
    createdAt: 1730000000,
    updatedAt: 1730000000,
    deleted: deleted,
    login: LoginData(username: 'user@$id', password: 'secret-$id', urls: urls),
  );
}

void main() {
  group('AutofillMatcher web domain matching', () {
    test('matches exact host and subdomains of the same registrable domain', () {
      final items = [
        _login('1', 'GitHub', ['https://github.com/login']),
        _login('2', 'Google', ['https://accounts.google.com']),
        _login('3', 'Nagad', ['https://portal.nagad.com.bd']),
      ];

      expect(
        AutofillMatcher.findMatches(
          items,
          const AutofillTarget(
            packageName: 'com.android.chrome',
            webDomain: 'gist.github.com',
            isBrowser: true,
          ),
        ).map((e) => e.id),
        equals(['1']),
      );

      expect(
        AutofillMatcher.findMatches(
          items,
          const AutofillTarget(
            packageName: 'com.android.chrome',
            webDomain: 'mail.google.com',
            isBrowser: true,
          ),
        ).map((e) => e.id),
        equals(['2']),
      );

      expect(
        AutofillMatcher.findMatches(
          items,
          const AutofillTarget(
            packageName: 'com.android.chrome',
            webDomain: 'nagad.com.bd',
            isBrowser: true,
          ),
        ).map((e) => e.id),
        equals(['3']),
      );
    });

    test('NEVER fills on mismatched, lookalike, phishing, or multi-part suffix sibling domains', () {
      final items = [
        _login('1', 'GitHub', ['https://github.com']),
        _login('2', 'Google', ['https://google.com']),
        _login('3', 'Nagad', ['https://nagad.com.bd']),
        _login('4', 'ChromeFake', ['androidapp://com.android.chrome']),
      ];

      // Phishing lookalike domain
      expect(
        AutofillMatcher.findMatches(
          items,
          const AutofillTarget(
            packageName: 'com.android.chrome',
            webDomain: 'evil-github.com',
            isBrowser: true,
          ),
        ),
        isEmpty,
      );

      // Suffix phishing (github.com.evil.org)
      expect(
        AutofillMatcher.findMatches(
          items,
          const AutofillTarget(
            packageName: 'com.android.chrome',
            webDomain: 'github.com.evil.org',
            isBrowser: true,
          ),
        ),
        isEmpty,
      );

      // Sibling domain under multi-part public suffix (.com.bd)
      expect(
        AutofillMatcher.findMatches(
          items,
          const AutofillTarget(
            packageName: 'com.android.chrome',
            webDomain: 'otherbank.com.bd',
            isBrowser: true,
          ),
        ),
        isEmpty,
      );

      // Browser with missing webDomain MUST fail-closed (never match browser package!)
      expect(
        AutofillMatcher.findMatches(
          items,
          const AutofillTarget(
            packageName: 'com.android.chrome',
            webDomain: null,
            isBrowser: true,
          ),
        ),
        isEmpty,
      );
    });
  });

  group('AutofillMatcher Android app package matching', () {
    test('matches explicit androidapp:// URIs and curated popular apps', () {
      final items = [
        _login('gh', 'GitHub', ['https://github.com']),
        _login('fb', 'Facebook', ['https://www.facebook.com']),
        _login('ig', 'Instagram', ['https://instagram.com']),
        _login('li', 'LinkedIn', ['https://linkedin.com']),
        _login('rd', 'Reddit', ['https://www.reddit.com']),
        _login('custom', 'MyCorp', ['androidapp://com.mycorp.portal']),
      ];

      expect(
        AutofillMatcher.findMatches(
          items,
          const AutofillTarget(packageName: 'com.github.android'),
        ).map((e) => e.id),
        equals(['gh']),
      );
      expect(
        AutofillMatcher.findMatches(
          items,
          const AutofillTarget(packageName: 'com.facebook.katana'),
        ).map((e) => e.id),
        equals(['fb']),
      );
      expect(
        AutofillMatcher.findMatches(
          items,
          const AutofillTarget(packageName: 'com.instagram.android'),
        ).map((e) => e.id),
        equals(['ig']),
      );
      expect(
        AutofillMatcher.findMatches(
          items,
          const AutofillTarget(packageName: 'com.linkedin.android'),
        ).map((e) => e.id),
        equals(['li']),
      );
      expect(
        AutofillMatcher.findMatches(
          items,
          const AutofillTarget(packageName: 'com.reddit.frontpage'),
        ).map((e) => e.id),
        equals(['rd']),
      );
      expect(
        AutofillMatcher.findMatches(
          items,
          const AutofillTarget(packageName: 'com.mycorp.portal'),
        ).map((e) => e.id),
        equals(['custom']),
      );

      // Unknown / spoofed app package returns 0 matches
      expect(
        AutofillMatcher.findMatches(
          items,
          const AutofillTarget(packageName: 'com.evil.github.clone'),
        ),
        isEmpty,
      );
    });
  });
}
