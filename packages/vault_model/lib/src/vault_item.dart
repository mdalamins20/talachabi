import 'dart:convert';
import 'dart:typed_data';

import 'package:meta/meta.dart';
import 'package:uuid/uuid.dart';

import 'passkey_model.dart';

/// All supported item types in Talachabi's decrypted vault schema.
// DECISION: Folders are stored as encrypted `VaultItemType.folder` items inside
// the same encrypted `items` array so folder names remain strictly zero-knowledge
// and automatically merge via the same per-item revision/tombstone sync protocol.
enum VaultItemType {
  login('login'),
  card('card'),
  note('note'),
  identity('identity'),
  wifi('wifi'),
  apiKey('api_key'),
  folder('folder');

  const VaultItemType(this.wireName);
  final String wireName;

  static VaultItemType fromWireName(String name) {
    for (final value in VaultItemType.values) {
      if (value.wireName == name) return value;
    }
    throw FormatException('Unknown vault item type: $name');
  }
}

/// Custom user-defined key/value field on any vault item.
@immutable
class CustomField {
  const CustomField({
    required this.label,
    required this.value,
    this.hidden = false,
  });

  final String label;
  final String value;
  final bool hidden;

  Map<String, dynamic> toJson() => {
        'label': label,
        'value': value,
        'hidden': hidden,
      };

  factory CustomField.fromJson(Map<String, dynamic> json) => CustomField(
        label: json['label'] as String? ?? '',
        value: json['value'] as String? ?? '',
        hidden: json['hidden'] as bool? ?? false,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CustomField &&
          label == other.label &&
          value == other.value &&
          hidden == other.hidden;

  @override
  int get hashCode => Object.hash(label, value, hidden);
}

/// Historical password record stored inside encrypted item blobs.
@immutable
class PasswordHistoryEntry {
  const PasswordHistoryEntry({
    required this.password,
    required this.changedAt,
  });

  final String password;

  /// Unix epoch seconds (UTC).
  final int changedAt;

  Map<String, dynamic> toJson() => {
        'password': password,
        'changedAt': changedAt,
      };

  factory PasswordHistoryEntry.fromJson(Map<String, dynamic> json) =>
      PasswordHistoryEntry(
        password: json['password'] as String? ?? '',
        changedAt: json['changedAt'] as int? ?? 0,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PasswordHistoryEntry &&
          password == other.password &&
          changedAt == other.changedAt;

  @override
  int get hashCode => Object.hash(password, changedAt);
}

/// Login-specific fields (with optional RFC 6238 TOTP and Passkey groundwork).
@immutable
class LoginData {
  const LoginData({
    this.username = '',
    this.password = '',
    this.urls = const [],
    this.totpSecret,
    this.passkey,
  });

  final String username;
  final String password;
  final List<String> urls;
  final String? totpSecret;
  final PasskeyCredential? passkey;

  LoginData copyWith({
    String? username,
    String? password,
    List<String>? urls,
    Object? totpSecret = _sentinel,
    Object? passkey = _sentinel,
  }) =>
      LoginData(
        username: username ?? this.username,
        password: password ?? this.password,
        urls: urls ?? this.urls,
        totpSecret: identical(totpSecret, _sentinel)
            ? this.totpSecret
            : totpSecret as String?,
        passkey: identical(passkey, _sentinel)
            ? this.passkey
            : passkey as PasskeyCredential?,
      );

  Map<String, dynamic> toJson() => {
        'username': username,
        'password': password,
        'urls': urls,
        if (totpSecret != null && totpSecret!.isNotEmpty)
          'totpSecret': totpSecret,
        if (passkey != null) 'passkey': passkey!.toJson(),
      };

  factory LoginData.fromJson(Map<String, dynamic> json) => LoginData(
        username: json['username'] as String? ?? '',
        password: json['password'] as String? ?? '',
        urls: (json['urls'] as List<dynamic>? ?? const <dynamic>[])
            .cast<String>(),
        totpSecret: json['totpSecret'] as String?,
        passkey: json['passkey'] != null
            ? PasskeyCredential.fromJson(
                json['passkey'] as Map<String, dynamic>,
              )
            : null,
      );
}

/// Payment card fields (Phase 5 UI, model ready in Phase 0/1).
@immutable
class CardData {
  const CardData({
    this.holder = '',
    this.number = '',
    this.expiry = '',
    this.cvv = '',
    this.brand = '',
  });

  final String holder;
  final String number;
  final String expiry;
  final String cvv;
  final String brand;

  Map<String, dynamic> toJson() => {
        'holder': holder,
        'number': number,
        'expiry': expiry,
        'cvv': cvv,
        'brand': brand,
      };

  factory CardData.fromJson(Map<String, dynamic> json) => CardData(
        holder: json['holder'] as String? ?? '',
        number: json['number'] as String? ?? '',
        expiry: json['expiry'] as String? ?? '',
        cvv: json['cvv'] as String? ?? '',
        brand: json['brand'] as String? ?? '',
      );
}

/// Identity fields.
@immutable
class IdentityData {
  const IdentityData({
    this.name = '',
    this.phone = '',
    this.address = '',
    this.nid,
  });

  final String name;
  final String phone;
  final String address;
  final String? nid;

  Map<String, dynamic> toJson() => {
        'name': name,
        'phone': phone,
        'address': address,
        if (nid != null && nid!.isNotEmpty) 'nid': nid,
      };

  factory IdentityData.fromJson(Map<String, dynamic> json) => IdentityData(
        name: json['name'] as String? ?? '',
        phone: json['phone'] as String? ?? '',
        address: json['address'] as String? ?? '',
        nid: json['nid'] as String?,
      );
}

/// Wi-Fi credential fields.
@immutable
class WifiData {
  const WifiData({
    this.ssid = '',
    this.password = '',
    this.security = 'WPA2/WPA3',
  });

  final String ssid;
  final String password;
  final String security;

  Map<String, dynamic> toJson() => {
        'ssid': ssid,
        'password': password,
        'security': security,
      };

  factory WifiData.fromJson(Map<String, dynamic> json) => WifiData(
        ssid: json['ssid'] as String? ?? '',
        password: json['password'] as String? ?? '',
        security: json['security'] as String? ?? 'WPA2/WPA3',
      );
}

/// API key fields.
@immutable
class ApiKeyData {
  const ApiKeyData({
    this.name = '',
    this.key = '',
    this.service = '',
  });

  final String name;
  final String key;
  final String service;

  Map<String, dynamic> toJson() => {
        'name': name,
        'key': key,
        'service': service,
      };

  factory ApiKeyData.fromJson(Map<String, dynamic> json) => ApiKeyData(
        name: json['name'] as String? ?? '',
        key: json['key'] as String? ?? '',
        service: json['service'] as String? ?? '',
      );
}

/// Decrypted vault item held strictly in RAM while the vault is unlocked.
/// Never print or serialize decrypted items to disk.
@immutable
class VaultItem {
  const VaultItem({
    required this.id,
    required this.type,
    required this.title,
    this.folderId,
    this.tags = const [],
    this.favorite = false,
    required this.createdAt,
    required this.updatedAt,
    this.notes = '',
    this.customFields = const [],
    this.passwordHistory = const [],
    this.login,
    this.card,
    this.identity,
    this.wifi,
    this.apiKey,
    this.parentFolderId,
    this.rev = 1,
    this.deleted = false,
  });

  static const Uuid _uuid = Uuid();

  static String generateId() => _uuid.v4();

  final String id;
  final VaultItemType type;
  final String title;
  final String? folderId;
  final List<String> tags;
  final bool favorite;

  /// Unix epoch seconds (UTC).
  final int createdAt;

  /// Unix epoch seconds (UTC).
  final int updatedAt;
  final String notes;
  final List<CustomField> customFields;
  final List<PasswordHistoryEntry> passwordHistory;

  final LoginData? login;
  final CardData? card;
  final IdentityData? identity;
  final WifiData? wifi;
  final ApiKeyData? apiKey;

  /// Optional parent folder ID (max nesting depth = 1 per spec Section 4).
  final String? parentFolderId;

  /// Sync metadata (mirrored in plaintext envelope item wrapper).
  final int rev;
  final bool deleted;

  VaultItem copyWith({
    String? title,
    Object? folderId = _sentinel,
    List<String>? tags,
    bool? favorite,
    int? updatedAt,
    String? notes,
    List<CustomField>? customFields,
    List<PasswordHistoryEntry>? passwordHistory,
    LoginData? login,
    CardData? card,
    IdentityData? identity,
    WifiData? wifi,
    ApiKeyData? apiKey,
    Object? parentFolderId = _sentinel,
    int? rev,
    bool? deleted,
  }) {
    return VaultItem(
      id: id,
      type: type,
      title: title ?? this.title,
      folderId:
          identical(folderId, _sentinel) ? this.folderId : folderId as String?,
      tags: tags ?? this.tags,
      favorite: favorite ?? this.favorite,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      notes: notes ?? this.notes,
      customFields: customFields ?? this.customFields,
      passwordHistory: passwordHistory ?? this.passwordHistory,
      login: login ?? this.login,
      card: card ?? this.card,
      identity: identity ?? this.identity,
      wifi: wifi ?? this.wifi,
      apiKey: apiKey ?? this.apiKey,
      parentFolderId: identical(parentFolderId, _sentinel)
          ? this.parentFolderId
          : parentFolderId as String?,
      rev: rev ?? this.rev,
      deleted: deleted ?? this.deleted,
    );
  }

  /// Serializes the decrypted payload to JSON for AEAD encryption.
  Map<String, dynamic> toPayloadJson() => {
        'id': id,
        'type': type.wireName,
        'title': title,
        if (folderId != null) 'folderId': folderId,
        'tags': tags,
        'favorite': favorite,
        'createdAt': createdAt,
        'updatedAt': updatedAt,
        'notes': notes,
        'customFields': customFields.map((e) => e.toJson()).toList(),
        'passwordHistory': passwordHistory.map((e) => e.toJson()).toList(),
        if (login != null) 'login': login!.toJson(),
        if (card != null) 'card': card!.toJson(),
        if (identity != null) 'identity': identity!.toJson(),
        if (wifi != null) 'wifi': wifi!.toJson(),
        if (apiKey != null) 'apiKey': apiKey!.toJson(),
        if (parentFolderId != null) 'parentFolderId': parentFolderId,
      };

  /// Encodes payload as UTF-8 bytes ready for XChaCha20-Poly1305 encryption.
  Uint8List toUtf8Bytes() => Uint8List.fromList(utf8.encode(jsonEncode(toPayloadJson())));

  factory VaultItem.fromPayloadJson(
    Map<String, dynamic> json, {
    required int rev,
    required bool deleted,
  }) {
    final type = VaultItemType.fromWireName(json['type'] as String);
    return VaultItem(
      id: json['id'] as String,
      type: type,
      title: json['title'] as String? ?? '',
      folderId: json['folderId'] as String?,
      tags: (json['tags'] as List<dynamic>? ?? const <dynamic>[]).cast<String>(),
      favorite: json['favorite'] as bool? ?? false,
      createdAt: json['createdAt'] as int? ?? 0,
      updatedAt: json['updatedAt'] as int? ?? 0,
      notes: json['notes'] as String? ?? '',
      customFields: (json['customFields'] as List<dynamic>? ?? const <dynamic>[])
          .map((e) => CustomField.fromJson(e as Map<String, dynamic>))
          .toList(growable: false),
      passwordHistory:
          (json['passwordHistory'] as List<dynamic>? ?? const <dynamic>[])
              .map(
                (e) => PasswordHistoryEntry.fromJson(e as Map<String, dynamic>),
              )
              .toList(growable: false),
      login: json['login'] != null
          ? LoginData.fromJson(json['login'] as Map<String, dynamic>)
          : null,
      card: json['card'] != null
          ? CardData.fromJson(json['card'] as Map<String, dynamic>)
          : null,
      identity: json['identity'] != null
          ? IdentityData.fromJson(json['identity'] as Map<String, dynamic>)
          : null,
      wifi: json['wifi'] != null
          ? WifiData.fromJson(json['wifi'] as Map<String, dynamic>)
          : null,
      apiKey: json['apiKey'] != null
          ? ApiKeyData.fromJson(json['apiKey'] as Map<String, dynamic>)
          : null,
      parentFolderId: json['parentFolderId'] as String?,
      rev: rev,
      deleted: deleted,
    );
  }

  factory VaultItem.fromUtf8Bytes(
    Uint8List bytes, {
    required int rev,
    required bool deleted,
  }) {
    final decoded = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    return VaultItem.fromPayloadJson(decoded, rev: rev, deleted: deleted);
  }

  /// Never expose secret fields via `toString()` to prevent accidental leakage in logs.
  @override
  String toString() =>
      'VaultItem(id: $id, type: ${type.wireName}, rev: $rev, deleted: $deleted)';
}

const Object _sentinel = Object();
