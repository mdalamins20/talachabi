import 'dart:convert';

import 'vault_item.dart';

/// Supported third-party password manager import formats (Spec Section 3.5).
enum VaultImportFormat {
  autoDetect,
  bitwardenJson,
  bitwardenCsv,
  chromeCsv,
  lastPassCsv,
  onePasswordCsv,
}

/// Pure Dart importer & exporter for Talachabi (Bitwarden JSON/CSV, Chrome CSV,
/// LastPass CSV, 1Password CSV, and Talachabi Plain CSV export).
class VaultImportExport {
  const VaultImportExport._();

  /// Exports decrypted items as RFC 4180 CSV.
  /// Callers MUST show a loud plaintext warning dialog before saving/sharing!
  static String exportPlainCsv(List<VaultItem> items) {
    final buf = StringBuffer()
      ..writeln('type,title,username,password,urls,totp,notes,favorite');

    for (final item in items) {
      if (item.deleted || item.type == VaultItemType.folder) continue;
      final username = switch (item.type) {
        VaultItemType.login => item.login?.username ?? '',
        VaultItemType.card => item.card?.holder ?? '',
        VaultItemType.identity => item.identity?.name ?? '',
        VaultItemType.wifi => item.wifi?.ssid ?? '',
        VaultItemType.apiKey => item.apiKey?.name ?? '',
        _ => '',
      };
      final secret = switch (item.type) {
        VaultItemType.login => item.login?.password ?? '',
        VaultItemType.card => item.card?.number ?? '',
        VaultItemType.wifi => item.wifi?.password ?? '',
        VaultItemType.apiKey => item.apiKey?.key ?? '',
        _ => '',
      };
      final urls = item.login?.urls.join(' ') ?? '';
      final totp = item.login?.totpSecret ?? '';

      final row = [
        item.type.wireName,
        item.title,
        username,
        secret,
        urls,
        totp,
        item.notes,
        item.favorite ? '1' : '0',
      ].map(_escapeCsvCell).join(',');
      buf.writeln(row);
    }
    return buf.toString();
  }

  /// Imports items from Bitwarden JSON/CSV, Chrome CSV, LastPass CSV, or 1Password CSV.
  static List<VaultItem> importFromString(
    String rawContent, {
    VaultImportFormat format = VaultImportFormat.autoDetect,
  }) {
    final trimmed = rawContent.trim();
    if (trimmed.isEmpty) return const [];

    final resolved = format == VaultImportFormat.autoDetect
        ? _detectFormat(trimmed)
        : format;

    return switch (resolved) {
      VaultImportFormat.bitwardenJson => _importBitwardenJson(trimmed),
      VaultImportFormat.bitwardenCsv => _importBitwardenCsv(trimmed),
      VaultImportFormat.chromeCsv => _importChromeCsv(trimmed),
      VaultImportFormat.lastPassCsv => _importLastPassCsv(trimmed),
      VaultImportFormat.onePasswordCsv => _importOnePasswordCsv(trimmed),
      VaultImportFormat.autoDetect => _importChromeCsv(trimmed),
    };
  }

  static VaultImportFormat _detectFormat(String raw) {
    if (raw.startsWith('{')) return VaultImportFormat.bitwardenJson;
    final firstLine = raw.split(RegExp(r'\r?\n')).first.toLowerCase();
    if (firstLine.contains('login_username') ||
        firstLine.contains('login_password')) {
      return VaultImportFormat.bitwardenCsv;
    }
    if (firstLine.contains('grouping') && firstLine.contains('extra')) {
      return VaultImportFormat.lastPassCsv;
    }
    if (firstLine.contains('otpauth') ||
        (firstLine.contains('title') && firstLine.contains('password'))) {
      return VaultImportFormat.onePasswordCsv;
    }
    return VaultImportFormat.chromeCsv;
  }

  static List<VaultItem> _importBitwardenJson(String raw) {
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    final rawItems = decoded['items'] as List<dynamic>? ?? const <dynamic>[];
    final now = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
    final out = <VaultItem>[];

    for (final entry in rawItems) {
      if (entry is! Map<String, dynamic>) continue;
      final bwType = entry['type'] as int? ?? 1;
      final title = (entry['name'] as String? ?? '').trim();
      if (title.isEmpty) continue;
      final notes = entry['notes'] as String? ?? '';
      final favorite = entry['favorite'] as bool? ?? false;

      if (bwType == 1) {
        final login = entry['login'] as Map<String, dynamic>? ?? const {};
        final uris = (login['uris'] as List<dynamic>? ?? const <dynamic>[])
            .whereType<Map<String, dynamic>>()
            .map((u) => (u['uri'] as String? ?? '').trim())
            .where((u) => u.isNotEmpty)
            .toList(growable: false);
        out.add(
          VaultItem(
            id: VaultItem.generateId(),
            type: VaultItemType.login,
            title: title,
            favorite: favorite,
            createdAt: now,
            updatedAt: now,
            notes: notes,
            login: LoginData(
              username: login['username'] as String? ?? '',
              password: login['password'] as String? ?? '',
              urls: uris,
              totpSecret: login['totp'] as String?,
            ),
          ),
        );
      } else if (bwType == 2) {
        out.add(
          VaultItem(
            id: VaultItem.generateId(),
            type: VaultItemType.note,
            title: title,
            favorite: favorite,
            createdAt: now,
            updatedAt: now,
            notes: notes,
          ),
        );
      } else if (bwType == 3) {
        final card = entry['card'] as Map<String, dynamic>? ?? const {};
        final expM = card['expMonth'] as String? ?? '';
        final expY = card['expYear'] as String? ?? '';
        out.add(
          VaultItem(
            id: VaultItem.generateId(),
            type: VaultItemType.card,
            title: title,
            favorite: favorite,
            createdAt: now,
            updatedAt: now,
            notes: notes,
            card: CardData(
              holder: card['cardholderName'] as String? ?? '',
              number: card['number'] as String? ?? '',
              expiry: (expM.isNotEmpty && expY.isNotEmpty) ? '$expM/$expY' : '',
              cvv: card['code'] as String? ?? '',
              brand: card['brand'] as String? ?? '',
            ),
          ),
        );
      } else if (bwType == 4) {
        final ident = entry['identity'] as Map<String, dynamic>? ?? const {};
        final fullName = [
          ident['firstName'] as String? ?? '',
          ident['lastName'] as String? ?? '',
        ].where((s) => s.trim().isNotEmpty).join(' ');
        out.add(
          VaultItem(
            id: VaultItem.generateId(),
            type: VaultItemType.identity,
            title: title,
            favorite: favorite,
            createdAt: now,
            updatedAt: now,
            notes: notes,
            identity: IdentityData(
              name: fullName,
              phone: ident['phone'] as String? ?? '',
              address: ident['address1'] as String? ?? '',
              nid: ident['ssn'] as String?,
            ),
          ),
        );
      }
    }
    return out;
  }

  static List<VaultItem> _importBitwardenCsv(String raw) {
    final rows = _parseCsvRows(raw);
    if (rows.length < 2) return const [];
    final header = _headerIndex(rows.first);
    final now = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
    final out = <VaultItem>[];

    for (final row in rows.skip(1)) {
      final type = _cell(row, header, 'type').toLowerCase();
      final name = _cell(row, header, 'name').trim();
      if (name.isEmpty) continue;
      final notes = _cell(row, header, 'notes');
      final fav = _cell(row, header, 'favorite') == '1';

      if (type == 'note') {
        out.add(
          VaultItem(
            id: VaultItem.generateId(),
            type: VaultItemType.note,
            title: name,
            favorite: fav,
            createdAt: now,
            updatedAt: now,
            notes: notes,
          ),
        );
      } else {
        final uri = _cell(row, header, 'login_uri').trim();
        final totp = _cell(row, header, 'login_totp').trim();
        out.add(
          VaultItem(
            id: VaultItem.generateId(),
            type: VaultItemType.login,
            title: name,
            favorite: fav,
            createdAt: now,
            updatedAt: now,
            notes: notes,
            login: LoginData(
              username: _cell(row, header, 'login_username'),
              password: _cell(row, header, 'login_password'),
              urls: uri.isEmpty ? const [] : [uri],
              totpSecret: totp.isEmpty ? null : totp,
            ),
          ),
        );
      }
    }
    return out;
  }

  static List<VaultItem> _importChromeCsv(String raw) {
    final rows = _parseCsvRows(raw);
    if (rows.length < 2) return const [];
    final header = _headerIndex(rows.first);
    final now = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
    final out = <VaultItem>[];

    for (final row in rows.skip(1)) {
      final url = _cell(row, header, 'url').trim();
      final name = _cell(row, header, 'name').trim();
      final title = name.isNotEmpty ? name : url;
      if (title.isEmpty) continue;

      out.add(
        VaultItem(
          id: VaultItem.generateId(),
          type: VaultItemType.login,
          title: title,
          createdAt: now,
          updatedAt: now,
          notes: _cell(row, header, 'note'),
          login: LoginData(
            username: _cell(row, header, 'username'),
            password: _cell(row, header, 'password'),
            urls: url.isEmpty ? const [] : [url],
          ),
        ),
      );
    }
    return out;
  }

  static List<VaultItem> _importLastPassCsv(String raw) {
    final rows = _parseCsvRows(raw);
    if (rows.length < 2) return const [];
    final header = _headerIndex(rows.first);
    final now = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
    final out = <VaultItem>[];

    for (final row in rows.skip(1)) {
      final url = _cell(row, header, 'url').trim();
      final name = _cell(row, header, 'name').trim();
      final title = name.isNotEmpty ? name : url;
      if (title.isEmpty) continue;
      final totp = _cell(row, header, 'totp').trim();
      final fav = _cell(row, header, 'fav') == '1';
      final extra = _cell(row, header, 'extra');

      if (url == 'http://sn') {
        out.add(
          VaultItem(
            id: VaultItem.generateId(),
            type: VaultItemType.note,
            title: title,
            favorite: fav,
            createdAt: now,
            updatedAt: now,
            notes: extra,
          ),
        );
      } else {
        out.add(
          VaultItem(
            id: VaultItem.generateId(),
            type: VaultItemType.login,
            title: title,
            favorite: fav,
            createdAt: now,
            updatedAt: now,
            notes: extra,
            login: LoginData(
              username: _cell(row, header, 'username'),
              password: _cell(row, header, 'password'),
              urls: url.isEmpty ? const [] : [url],
              totpSecret: totp.isEmpty ? null : totp,
            ),
          ),
        );
      }
    }
    return out;
  }

  static List<VaultItem> _importOnePasswordCsv(String raw) {
    final rows = _parseCsvRows(raw);
    if (rows.length < 2) return const [];
    final header = _headerIndex(rows.first);
    final now = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
    final out = <VaultItem>[];

    for (final row in rows.skip(1)) {
      final url = _cell(row, header, 'url').isNotEmpty
          ? _cell(row, header, 'url').trim()
          : _cell(row, header, 'website').trim();
      final title = _cell(row, header, 'title').trim();
      final resolvedTitle = title.isNotEmpty ? title : url;
      if (resolvedTitle.isEmpty) continue;
      final otp = _cell(row, header, 'otpauth').isNotEmpty
          ? _cell(row, header, 'otpauth').trim()
          : _cell(row, header, 'one-time password').trim();

      out.add(
        VaultItem(
          id: VaultItem.generateId(),
          type: VaultItemType.login,
          title: resolvedTitle,
          createdAt: now,
          updatedAt: now,
          notes: _cell(row, header, 'notes'),
          login: LoginData(
            username: _cell(row, header, 'username'),
            password: _cell(row, header, 'password'),
            urls: url.isEmpty ? const [] : [url],
            totpSecret: otp.isEmpty ? null : otp,
          ),
        ),
      );
    }
    return out;
  }

  static Map<String, int> _headerIndex(List<String> row) {
    final map = <String, int>{};
    for (var i = 0; i < row.length; i++) {
      map[row[i].trim().toLowerCase()] = i;
    }
    return map;
  }

  static String _cell(List<String> row, Map<String, int> header, String col) {
    final idx = header[col];
    if (idx == null || idx < 0 || idx >= row.length) return '';
    return row[idx];
  }

  // DECISION: Quote every CSV cell containing commas, quotes, or newlines per RFC 4180,
  // and guard against spreadsheet formula injection only if needed on import/export consumers;
  // here we preserve exact passwords verbatim inside standard RFC 4180 quotes so re-importing
  // passwords starting with `=`, `+`, or `-` never corrupts user credentials.
  static String _escapeCsvCell(String value) {
    final needsQuotes = value.contains(',') ||
        value.contains('"') ||
        value.contains('\n') ||
        value.contains('\r');
    if (!needsQuotes) return value;
    return '"${value.replaceAll('"', '""')}"';
  }

  /// Standards-compliant RFC 4180 CSV parser supporting quoted newlines and escaped quotes.
  static List<List<String>> _parseCsvRows(String input) {
    final rows = <List<String>>[];
    var row = <String>[];
    final field = StringBuffer();
    var inQuotes = false;

    for (var i = 0; i < input.length; i++) {
      final ch = input[i];
      if (inQuotes) {
        if (ch == '"') {
          if (i + 1 < input.length && input[i + 1] == '"') {
            field.write('"');
            i++;
          } else {
            inQuotes = false;
          }
        } else {
          field.write(ch);
        }
      } else {
        if (ch == '"') {
          inQuotes = true;
        } else if (ch == ',') {
          row.add(field.toString());
          field.clear();
        } else if (ch == '\r') {
          if (i + 1 < input.length && input[i + 1] == '\n') i++;
          row.add(field.toString());
          field.clear();
          rows.add(row);
          row = <String>[];
        } else if (ch == '\n') {
          row.add(field.toString());
          field.clear();
          rows.add(row);
          row = <String>[];
        } else {
          field.write(ch);
        }
      }
    }

    if (field.isNotEmpty || row.isNotEmpty) {
      row.add(field.toString());
      rows.add(row);
    }
    return rows;
  }
}
