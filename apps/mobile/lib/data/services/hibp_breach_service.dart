import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:vault_model/vault_model.dart';

/// Opt-in Have I Been Pwned (HIBP) k-anonymity breach checker (Spec Section 3.5).
///
/// Privacy guarantees:
/// - Disabled by default; invoked ONLY when the user explicitly opts in.
/// - Sends ONLY the first 5 uppercase hex chars of the SHA-1 hash (`Add-Padding: true`).
/// - Plaintext passwords and full SHA-1 hashes NEVER leave the device.
class HibpBreachService {
  HibpBreachService({
    http.Client? httpClient,
    this.timeout = const Duration(seconds: 12),
  }) : _http = httpClient ?? http.Client();

  static const String _rangeEndpoint = 'https://api.pwnedpasswords.com/range/';

  final http.Client _http;
  final Duration timeout;

  /// Computes uppercase SHA-1 hex digest of [password] locally and zeroes raw UTF-8 bytes.
  static String sha1HexUpper(String password) {
    final bytes = List<int>.from(utf8.encode(password));
    try {
      return sha1.convert(bytes).toString().toUpperCase();
    } finally {
      bytes.fillRange(0, bytes.length, 0);
    }
  }

  /// Checks a single password using k-anonymity. Returns breach count (`0` if not found).
  Future<int> checkPassword(
    String password, {
    Map<String, String>? prefixCache,
  }) async {
    if (password.isEmpty) return 0;
    final fullHash = sha1HexUpper(password);
    final prefix = fullHash.substring(0, 5);
    final suffix = fullHash.substring(5);

    var body = prefixCache?[prefix];
    if (body == null) {
      final response = await _http.get(
        Uri.parse('$_rangeEndpoint$prefix'),
        headers: const {
          'Add-Padding': 'true',
          'User-Agent': 'Talachabi-ZeroKnowledge',
        },
      ).timeout(timeout);

      if (response.statusCode != 200) {
        throw Exception('HIBP range API returned HTTP ${response.statusCode}.');
      }
      body = response.body;
      prefixCache?[prefix] = body;
    }

    for (final line in body.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      final sep = trimmed.indexOf(':');
      if (sep <= 0) continue;
      final candidateSuffix = trimmed.substring(0, sep).toUpperCase();
      if (candidateSuffix == suffix) {
        return int.tryParse(trimmed.substring(sep + 1).trim()) ?? 0;
      }
    }
    return 0;
  }

  /// Scans all active login items locally, deduplicating 5-char SHA-1 prefixes.
  /// Returns map of `itemId -> breachCount` for breached logins only.
  Future<Map<String, int>> scanVaultLogins(List<VaultItem> items) async {
    final prefixCache = <String, String>{};
    final breached = <String, int>{};

    for (final item in items) {
      if (item.deleted || item.type != VaultItemType.login) continue;
      final pw = item.login?.password ?? '';
      if (pw.isEmpty) continue;
      final count = await checkPassword(pw, prefixCache: prefixCache);
      if (count > 0) {
        breached[item.id] = count;
      }
    }
    return breached;
  }
}
