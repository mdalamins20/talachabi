/// Base class for all cryptographic errors in Talachabi.
/// Never include secret material (passwords, keys, plaintexts) in messages.
sealed class CryptoException implements Exception {
  const CryptoException(this.message);

  final String message;

  @override
  String toString() => '$runtimeType: $message';
}

/// Thrown when AEAD tag verification fails (wrong password, wrong recovery key,
/// tampered ciphertext, or mismatched associated data).
final class AuthenticationFailedException extends CryptoException {
  const AuthenticationFailedException([
    super.message = 'Authentication failed.',
  ]);
}

/// Thrown when a key, salt, nonce, or encoded Recovery Key has an invalid format.
final class InvalidKeyFormatException extends CryptoException {
  const InvalidKeyFormatException(super.message);
}

/// Thrown when vault header KDF parameters are unsupported or unsafe.
final class UnsupportedKdfParamsException extends CryptoException {
  const UnsupportedKdfParamsException(super.message);
}
