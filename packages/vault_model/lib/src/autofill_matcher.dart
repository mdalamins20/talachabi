import 'package:meta/meta.dart';

import 'vault_item.dart';

/// Describes the target app or web page requesting Android Autofill.
@immutable
class AutofillTarget {
  const AutofillTarget({
    this.packageName,
    this.appName,
    this.webDomain,
    this.isBrowser = false,
  });

  final String? packageName;
  final String? appName;
  final String? webDomain;
  final bool isBrowser;

  String get displayTarget {
    final domain = webDomain?.trim();
    if (domain != null && domain.isNotEmpty) return domain;
    final label = appName?.trim();
    if (label != null && label.isNotEmpty) return label;
    return packageName?.trim() ?? '';
  }

  /// Suggested URL/URI stored when saving a newly captured login.
  String get canonicalUrl {
    final domain = AutofillMatcher.normalizeHost(webDomain);
    if (domain != null) return 'https://$domain';
    final pkg = packageName?.trim();
    if (pkg != null && pkg.isNotEmpty && !isBrowser) {
      return 'androidapp://$pkg';
    }
    return '';
  }
}

/// Strict zero-phishing domain & Android package matcher for Autofill (Spec Section 6 & 9).
///
/// Security guarantees:
/// - Never matches on blank or malformed domains/packages.
/// - For browsers, ONLY matches `webDomain` — NEVER falls back to matching the browser's
///   own package name (`com.android.chrome`, etc.).
/// - Uses exact host or exact registrable domain (eTLD+1) matching; never substring matching
///   (`evil-google.com` will NEVER match `google.com`).
class AutofillMatcher {
  const AutofillMatcher._();

  /// Known Android browsers whose package name must NEVER be matched directly as a credential app.
  static const Set<String> knownBrowserPackages = {
    'com.android.chrome',
    'com.chrome.beta',
    'com.chrome.dev',
    'com.chrome.canary',
    'org.mozilla.firefox',
    'org.mozilla.firefox_beta',
    'org.mozilla.fenix',
    'org.mozilla.focus',
    'com.brave.browser',
    'com.microsoft.emmx',
    'com.opera.browser',
    'com.opera.mini.native',
    'com.sec.android.app.sbrowser',
    'com.duckduckgo.mobile.android',
    'com.vivaldi.browser',
    'app.vanadium.browser',
    'org.cromite.cromite',
    'com.kiwibrowser.browser',
  };

  /// Multi-label public suffixes & multi-tenant hosting platforms so registrable
  /// domain extraction never treats unrelated tenants (e.g. `a.web.app` vs `b.web.app`
  /// or `a.github.io` vs `b.github.io`) as the same domain.
  static const Set<String> _multiPartSuffixes = {
    'co.uk',
    'org.uk',
    'ac.uk',
    'gov.uk',
    'com.bd',
    'net.bd',
    'org.bd',
    'edu.bd',
    'gov.bd',
    'ac.bd',
    'com.au',
    'net.au',
    'org.au',
    'co.in',
    'net.in',
    'org.in',
    'co.jp',
    'ne.jp',
    'or.jp',
    'com.br',
    'com.sg',
    'com.my',
    'com.pk',
    'com.tr',
    'co.nz',
    'co.za',
    'co.kr',
    'co.id',
    'com.cn',
    'com.hk',
    'com.tw',
    'com.mx',
    'com.ar',
    'co.il',
    'com.vn',
    'com.ph',
    'co.th',
    // Multi-tenant hosting platforms (PSL private suffixes)
    'web.app',
    'firebaseapp.com',
    'github.io',
    'gitlab.io',
    'vercel.app',
    'netlify.app',
    'pages.dev',
    'workers.dev',
    'herokuapp.com',
    'appspot.com',
    'azurewebsites.net',
    'cloudfront.net',
    'blogspot.com',
    'fly.dev',
    'onrender.com',
    'railway.app',
    'repl.co',
    's3.amazonaws.com',
  };

  // DECISION: Only explicitly vetted official Android package IDs map to their
  // official web domains. We never guess web domains from arbitrary reverse-DNS
  // package names to prevent malicious apps from spoofing package prefixes.
  static const Map<String, Set<String>> officialAppEquivalentDomains = {
    'com.github.android': {'github.com'},
    'com.facebook.katana': {'facebook.com', 'fb.com'},
    'com.facebook.lite': {'facebook.com', 'fb.com'},
    'com.facebook.orca': {'facebook.com', 'messenger.com'},
    'com.instagram.android': {'instagram.com'},
    'com.twitter.android': {'twitter.com', 'x.com'},
    'com.linkedin.android': {'linkedin.com'},
    'com.reddit.frontpage': {'reddit.com'},
    'com.spotify.music': {'spotify.com'},
    'com.netflix.mediaclient': {'netflix.com'},
    'com.amazon.mShop.android.shopping': {'amazon.com'},
    'com.discord': {'discord.com'},
    'com.Slack': {'slack.com'},
    'com.microsoft.office.outlook': {'outlook.com', 'live.com', 'microsoft.com'},
    'com.google.android.gm': {'google.com', 'gmail.com'},
    'com.paypal.android.p2pmobile': {'paypal.com'},
    'com.bkash.customerapp': {'bkash.com'},
    'com.konasl.nagad': {'nagad.com.bd'},
    'com.daraz.android': {'daraz.com.bd', 'daraz.com'},
    'com.pathao.user': {'pathao.com'},
    'com.global.foodpanda.android': {'foodpanda.com.bd', 'foodpanda.com'},
    'com.ubercab': {'uber.com'},
    'com.zhiliaoapp.musically': {'tiktok.com'},
    'com.ss.android.ugc.trill': {'tiktok.com'},
    'org.telegram.messenger': {'telegram.org'},
    'notion.id': {'notion.so'},
    'com.gitlab.android': {'gitlab.com'},
  };

  static bool isKnownBrowser(String? packageName) {
    if (packageName == null) return false;
    return knownBrowserPackages.contains(packageName.trim().toLowerCase());
  }

  /// Extracts and normalizes a lowercase hostname from a raw URL or bare domain.
  static String? normalizeHost(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim().toLowerCase();
    if (trimmed.isEmpty) return null;
    if (trimmed.startsWith('androidapp://')) return null;

    Uri? uri = Uri.tryParse(trimmed);
    if (uri == null || uri.host.isEmpty) {
      uri = Uri.tryParse('https://$trimmed');
    }
    var host = uri?.host.toLowerCase() ?? '';
    if (host.endsWith('.')) {
      host = host.substring(0, host.length - 1);
    }
    if (host.isEmpty || host.contains(' ') || !host.contains('.')) {
      return null;
    }
    return host;
  }

  /// Extracts an Android package name from an `androidapp://<pkg>` URI.
  static String? extractAndroidAppPackage(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (!trimmed.toLowerCase().startsWith('androidapp://')) return null;
    final pkg = trimmed.substring('androidapp://'.length).split('/').first.trim();
    if (pkg.isEmpty || !pkg.contains('.')) return null;
    return pkg;
  }

  /// Computes the registrable domain (eTLD+1) for safe subdomain matching.
  /// Returns exact string for IPv4 addresses or localhost.
  static String? registrableDomain(String? rawHostOrUrl) {
    final host = normalizeHost(rawHostOrUrl);
    if (host == null) return null;

    // IPv4 literal: require exact match, never treat last two octets as a domain.
    if (RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(host)) {
      return host;
    }

    final parts = host.split('.');
    if (parts.length <= 2) return host;

    final lastTwo = '${parts[parts.length - 2]}.${parts[parts.length - 1]}';
    if (_multiPartSuffixes.contains(lastTwo)) {
      if (parts.length < 3) return null;
      return '${parts[parts.length - 3]}.$lastTwo';
    }
    return lastTwo;
  }

  /// Returns true if two URLs/hosts share the exact same registrable domain.
  static bool domainsMatch(String? a, String? b) {
    final regA = registrableDomain(a);
    final regB = registrableDomain(b);
    if (regA == null || regB == null) return false;
    return regA == regB;
  }

  /// Filters [items] to strictly matching non-deleted login entries for [target].
  /// Returns an empty list if [target] has no verifiable domain or package.
  static List<VaultItem> findMatches(
    List<VaultItem> items,
    AutofillTarget target,
  ) {
    final pkg = target.packageName?.trim();
    final treatAsBrowser = target.isBrowser || isKnownBrowser(pkg);
    final targetHost = normalizeHost(target.webDomain);

    // Fail-closed: browsers MUST provide a valid webDomain.
    if (treatAsBrowser && targetHost == null) {
      return const [];
    }

    // Fail-closed: native apps must provide either a valid packageName or webDomain.
    if (!treatAsBrowser &&
        (pkg == null || pkg.isEmpty) &&
        targetHost == null) {
      return const [];
    }

    final exactMatches = <VaultItem>[];
    final domainMatches = <VaultItem>[];

    for (final item in items) {
      if (item.deleted || item.type != VaultItemType.login) continue;
      final urls = item.login?.urls ?? const <String>[];
      if (urls.isEmpty) continue;

      var matchedExact = false;
      var matchedDomain = false;

      for (final url in urls) {
        // 1. Web domain matching (for browsers or WebViews exposing webDomain)
        if (targetHost != null) {
          final itemHost = normalizeHost(url);
          if (itemHost != null) {
            if (itemHost == targetHost) {
              matchedExact = true;
              break;
            }
            if (domainsMatch(itemHost, targetHost)) {
              matchedDomain = true;
            }
          }
        }

        // 2. Native Android app package matching (strictly disabled for browsers!)
        if (!treatAsBrowser && pkg != null && pkg.isNotEmpty) {
          final itemPkg = extractAndroidAppPackage(url);
          if (itemPkg != null && itemPkg.toLowerCase() == pkg.toLowerCase()) {
            matchedExact = true;
            break;
          }

          final equivalentDomains = officialAppEquivalentDomains[pkg];
          if (equivalentDomains != null) {
            for (final eqDomain in equivalentDomains) {
              if (domainsMatch(url, eqDomain)) {
                matchedDomain = true;
                break;
              }
            }
          }
        }
      }

      if (matchedExact) {
        exactMatches.add(item);
      } else if (matchedDomain) {
        domainMatches.add(item);
      }
    }

    // Exact host / exact androidapp:// matches rank first, then registrable domain matches.
    return [...exactMatches, ...domainMatches];
  }
}
