import 'package:meta/meta.dart';

/// Groundwork data model for WebAuthn / FIDO2 discoverable Passkeys (Phase 5 groundwork
/// preparing for Android Credential Manager & iOS Passkey provider in Phase 6).
///
/// Stored strictly inside the XChaCha20-Poly1305 encrypted item payload (`ct`).
@immutable
class PasskeyCredential {
  const PasskeyCredential({
    required this.credentialIdB64,
    required this.rpId,
    required this.rpName,
    required this.userHandleB64,
    required this.userName,
    this.userDisplayName = '',
    required this.privateKeyPkcs8B64,
    this.algorithm = -7, // COSE ES256 (ECDSA w/ SHA-256)
    this.signCount = 0,
    required this.createdAt,
  });

  final String credentialIdB64;
  final String rpId;
  final String rpName;
  final String userHandleB64;
  final String userName;
  final String userDisplayName;

  /// PKCS#8 private key material (encrypted inside the vault item blob).
  final String privateKeyPkcs8B64;

  /// COSE algorithm identifier (-7 = ES256, -8 = EdDSA).
  final int algorithm;
  final int signCount;
  final int createdAt;

  PasskeyCredential copyWith({int? signCount}) => PasskeyCredential(
        credentialIdB64: credentialIdB64,
        rpId: rpId,
        rpName: rpName,
        userHandleB64: userHandleB64,
        userName: userName,
        userDisplayName: userDisplayName,
        privateKeyPkcs8B64: privateKeyPkcs8B64,
        algorithm: algorithm,
        signCount: signCount ?? this.signCount,
        createdAt: createdAt,
      );

  Map<String, dynamic> toJson() => {
        'credentialId': credentialIdB64,
        'rpId': rpId,
        'rpName': rpName,
        'userHandle': userHandleB64,
        'userName': userName,
        'userDisplayName': userDisplayName,
        'privateKeyPkcs8': privateKeyPkcs8B64,
        'algorithm': algorithm,
        'signCount': signCount,
        'createdAt': createdAt,
      };

  factory PasskeyCredential.fromJson(Map<String, dynamic> json) =>
      PasskeyCredential(
        credentialIdB64: json['credentialId'] as String? ?? '',
        rpId: json['rpId'] as String? ?? '',
        rpName: json['rpName'] as String? ?? '',
        userHandleB64: json['userHandle'] as String? ?? '',
        userName: json['userName'] as String? ?? '',
        userDisplayName: json['userDisplayName'] as String? ?? '',
        privateKeyPkcs8B64: json['privateKeyPkcs8'] as String? ?? '',
        algorithm: json['algorithm'] as int? ?? -7,
        signCount: json['signCount'] as int? ?? 0,
        createdAt: json['createdAt'] as int? ?? 0,
      );

  /// Never expose private key material in logs or `toString()`.
  @override
  String toString() => 'PasskeyCredential(rpId: $rpId, signCount: $signCount)';
}
