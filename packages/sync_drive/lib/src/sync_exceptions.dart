/// Base sealed exception for all cloud sync failures.
/// Never include OAuth tokens, passwords, or vault contents in error messages.
sealed class SyncException implements Exception {
  const SyncException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => '$runtimeType($code): $message';
}

/// OAuth token is missing, expired, or rejected by Google Drive (401/403).
final class SyncAuthException extends SyncException {
  const SyncAuthException([
    String message = 'Google Drive authorization is missing or expired.',
  ]) : super('auth_required', message);
}

/// Device is offline or the network request timed out.
final class SyncOfflineException extends SyncException {
  const SyncOfflineException([
    String message = 'Unable to reach Google Drive while offline.',
  ]) : super('offline', message);
}

/// Concurrent modification detected via HTTP 412 Precondition Failed (`If-Match`).
final class SyncConflictException extends SyncException {
  const SyncConflictException([
    String message = 'Remote vault changed concurrently.',
  ]) : super('conflict', message);
}

/// Remote vault file is malformed or failed AEAD integrity verification.
final class SyncRemoteCorruptedException extends SyncException {
  const SyncRemoteCorruptedException([
    String message = 'Remote vault file could not be verified.',
  ]) : super('remote_corrupted', message);
}

/// Unexpected Drive API error (e.g., 5xx or quota error).
final class SyncServerException extends SyncException {
  const SyncServerException(int statusCode)
      : super('http_$statusCode', 'Google Drive returned HTTP $statusCode.');
}

/// Platform OAuth or cloud sync configuration is missing (e.g., Desktop Client ID).
final class SyncConfigException extends SyncException {
  const SyncConfigException([
    super.code = 'config_required',
    super.message = 'Cloud sync OAuth configuration is missing.',
  ]);
}
