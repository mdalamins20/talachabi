import 'dart:convert';

import 'package:meta/meta.dart';

/// Encrypted header KDF JSON representation stored in `talachabi-vault.json`.
@immutable
class EnvelopeKdfHeader {
  const EnvelopeKdfHeader({
    required this.alg,
    required this.saltB64,
    required this.mem,
    required this.iter,
    required this.par,
  });

  final String alg;
  final String saltB64;
  final int mem;
  final int iter;
  final int par;

  Map<String, dynamic> toJson() => {
        'alg': alg,
        'salt': saltB64,
        'mem': mem,
        'iter': iter,
        'par': par,
      };

  factory EnvelopeKdfHeader.fromJson(Map<String, dynamic> json) {
    return EnvelopeKdfHeader(
      alg: json['alg'] as String,
      saltB64: json['salt'] as String,
      mem: json['mem'] as int,
      iter: json['iter'] as int,
      par: json['par'] as int,
    );
  }
}

/// Base64-encoded AEAD nonce + ciphertext pair inside the vault JSON file.
@immutable
class EnvelopeCipherBlob {
  const EnvelopeCipherBlob({
    required this.nonceB64,
    required this.ctB64,
  });

  final String nonceB64;
  final String ctB64;

  Map<String, dynamic> toJson() => {
        'nonce': nonceB64,
        'ct': ctB64,
      };

  factory EnvelopeCipherBlob.fromJson(Map<String, dynamic> json) {
    return EnvelopeCipherBlob(
      nonceB64: json['nonce'] as String,
      ctB64: json['ct'] as String,
    );
  }
}

/// Encrypted vault item record. Only `id`, `rev`, `updatedAt`, and `deleted`
/// remain in plaintext (strictly required for zero-knowledge sync merging).
@immutable
class EncryptedVaultItem {
  const EncryptedVaultItem({
    required this.id,
    required this.rev,
    required this.updatedAt,
    required this.deleted,
    required this.nonceB64,
    required this.ctB64,
  });

  final String id;
  final int rev;

  /// Unix epoch seconds (UTC).
  final int updatedAt;
  final bool deleted;
  final String nonceB64;
  final String ctB64;

  Map<String, dynamic> toJson() => {
        'id': id,
        'rev': rev,
        'updatedAt': updatedAt,
        'deleted': deleted,
        'nonce': nonceB64,
        'ct': ctB64,
      };

  factory EncryptedVaultItem.fromJson(Map<String, dynamic> json) {
    return EncryptedVaultItem(
      id: json['id'] as String,
      rev: json['rev'] as int,
      updatedAt: json['updatedAt'] as int,
      deleted: json['deleted'] as bool,
      nonceB64: json['nonce'] as String,
      ctB64: json['ct'] as String,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EncryptedVaultItem &&
          id == other.id &&
          rev == other.rev &&
          updatedAt == other.updatedAt &&
          deleted == other.deleted &&
          nonceB64 == other.nonceB64 &&
          ctB64 == other.ctB64;

  @override
  int get hashCode => Object.hash(id, rev, updatedAt, deleted, nonceB64, ctB64);
}

/// Versioned encrypted vault file format (`talachabi-vault.json`).
@immutable
class VaultEnvelope {
  const VaultEnvelope({
    this.v = currentVersion,
    required this.kdf,
    required this.wrappedByPassword,
    required this.wrappedByRecovery,
    required this.items,
  });

  static const int currentVersion = 1;

  final int v;
  final EnvelopeKdfHeader kdf;
  final EnvelopeCipherBlob wrappedByPassword;
  final EnvelopeCipherBlob wrappedByRecovery;
  final List<EncryptedVaultItem> items;

  VaultEnvelope copyWith({
    int? v,
    EnvelopeKdfHeader? kdf,
    EnvelopeCipherBlob? wrappedByPassword,
    EnvelopeCipherBlob? wrappedByRecovery,
    List<EncryptedVaultItem>? items,
  }) {
    return VaultEnvelope(
      v: v ?? this.v,
      kdf: kdf ?? this.kdf,
      wrappedByPassword: wrappedByPassword ?? this.wrappedByPassword,
      wrappedByRecovery: wrappedByRecovery ?? this.wrappedByRecovery,
      items: items ?? this.items,
    );
  }

  Map<String, dynamic> toJson() => {
        'v': v,
        'kdf': kdf.toJson(),
        'wrappedByPassword': wrappedByPassword.toJson(),
        'wrappedByRecovery': wrappedByRecovery.toJson(),
        'items': items.map((e) => e.toJson()).toList(growable: false),
      };

  String toJsonString() => jsonEncode(toJson());

  factory VaultEnvelope.fromJson(Map<String, dynamic> json) {
    final version = json['v'] as int;
    if (version != currentVersion) {
      throw FormatException('Unsupported vault envelope version: $version');
    }
    final rawItems = (json['items'] as List<dynamic>? ?? const <dynamic>[])
        .map((e) => EncryptedVaultItem.fromJson(e as Map<String, dynamic>))
        .toList(growable: false);
    return VaultEnvelope(
      v: version,
      kdf: EnvelopeKdfHeader.fromJson(json['kdf'] as Map<String, dynamic>),
      wrappedByPassword: EnvelopeCipherBlob.fromJson(
        json['wrappedByPassword'] as Map<String, dynamic>,
      ),
      wrappedByRecovery: EnvelopeCipherBlob.fromJson(
        json['wrappedByRecovery'] as Map<String, dynamic>,
      ),
      items: rawItems,
    );
  }

  factory VaultEnvelope.fromJsonString(String raw) {
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    return VaultEnvelope.fromJson(decoded);
  }
}
