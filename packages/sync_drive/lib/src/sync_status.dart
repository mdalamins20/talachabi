import 'package:meta/meta.dart';
import 'package:vault_model/vault_model.dart';

/// User-visible sync status (Spec Section 3.4).
enum SyncState {
  localOnly,
  synced,
  syncing,
  offline,
  error,
}

/// Snapshot of the current cloud sync state.
@immutable
class SyncStatus {
  const SyncStatus({
    this.state = SyncState.localOnly,
    this.lastSyncedAt,
    this.errorCode,
    this.accountEmail,
    this.identityProvider,
    this.driveAccountEmail,
  });

  final SyncState state;
  final DateTime? lastSyncedAt;
  final String? errorCode;
  final String? accountEmail;

  /// `'google'` or `'apple'` (optional identity provider metadata).
  final String? identityProvider;

  /// Google account linked strictly for Google Drive `appDataFolder` sync
  /// when the user signed in with Apple (Spec Section 3.4).
  final String? driveAccountEmail;

  bool get isSignedIn => accountEmail != null && accountEmail!.isNotEmpty;

  /// True when Google Drive `appDataFolder` sync is actively linked.
  /// Apple Sign-In alone has no Drive access until a Google storage account is linked.
  bool get hasDriveSync {
    if (identityProvider == 'apple') {
      return driveAccountEmail != null && driveAccountEmail!.isNotEmpty;
    }
    return isSignedIn;
  }

  /// True when signed in with Apple without a linked Google Drive storage account.
  bool get isAppleWithoutDrive =>
      identityProvider == 'apple' && !hasDriveSync;

  SyncStatus copyWith({
    SyncState? state,
    Object? lastSyncedAt = _sentinel,
    Object? errorCode = _sentinel,
    Object? accountEmail = _sentinel,
    Object? identityProvider = _sentinel,
    Object? driveAccountEmail = _sentinel,
  }) {
    return SyncStatus(
      state: state ?? this.state,
      lastSyncedAt: identical(lastSyncedAt, _sentinel)
          ? this.lastSyncedAt
          : lastSyncedAt as DateTime?,
      errorCode: identical(errorCode, _sentinel)
          ? this.errorCode
          : errorCode as String?,
      accountEmail: identical(accountEmail, _sentinel)
          ? this.accountEmail
          : accountEmail as String?,
      identityProvider: identical(identityProvider, _sentinel)
          ? this.identityProvider
          : identityProvider as String?,
      driveAccountEmail: identical(driveAccountEmail, _sentinel)
          ? this.driveAccountEmail
          : driveAccountEmail as String?,
    );
  }
}

const Object _sentinel = Object();

/// Downloaded remote encrypted vault snapshot along with Drive concurrency metadata.
@immutable
class RemoteVaultSnapshot {
  const RemoteVaultSnapshot({
    required this.fileId,
    required this.etag,
    required this.envelope,
  });

  final String fileId;
  final String etag;
  final VaultEnvelope envelope;
}

/// Abstract remote storage contract implemented by [GoogleDriveAppDataClient].
abstract interface class DriveVaultSyncClient {
  /// Downloads `talachabi-vault.json` from `appDataFolder`, or returns `null` if absent.
  Future<RemoteVaultSnapshot?> downloadVault();

  /// Creates or updates `talachabi-vault.json` in `appDataFolder`.
  /// When [knownFileId] and [expectedEtag] are provided, sends `If-Match` to prevent
  /// overwriting a concurrent upload and throws `SyncConflictException` on HTTP 412.
  Future<({String fileId, String etag})> uploadVault({
    required VaultEnvelope envelope,
    String? knownFileId,
    String? expectedEtag,
  });
}
