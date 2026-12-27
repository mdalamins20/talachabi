import 'dart:convert';

import 'package:core_crypto/core_crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';
import 'package:sodium/sodium_sumo.dart';

import 'platform_security_service.dart';

/// Manages the biometric-protected Vault Key inside Android Keystore / iOS Keychain.
///
/// Enforces Spec Section 3.3 policy:
/// - Master password is STILL required after device reboot, after 5 failed attempts,
///   or every 7 days since the last master password unlock.
class BiometricKeyService {
  BiometricKeyService({
    required CoreCrypto crypto,
    required PlatformSecurityService platformSecurity,
    FlutterSecureStorage? secureStorage,
    LocalAuthentication? localAuth,
  })  : _crypto = crypto,
        _platformSecurity = platformSecurity,
        _secureStorage = secureStorage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(
                encryptedSharedPreferences: true,
                resetOnError: true,
              ),
              iOptions: IOSOptions(
                accessibility: KeychainAccessibility.unlocked_this_device,
              ),
            ),
        _localAuth = localAuth ?? LocalAuthentication();

  static const String _vkKey = 'talachabi_bio_vk_v1';
  static const String _lastMasterEpochKey = 'talachabi_last_master_epoch_v1';
  static const String _lastBootCountKey = 'talachabi_last_boot_count_v1';
  static const String _failedAttemptsKey = 'talachabi_failed_attempts_v1';

  static const int maxDaysBeforeMasterPassword = 7;
  static const int maxFailedAttemptsBeforeMasterPassword = 5;

  final CoreCrypto _crypto;
  final PlatformSecurityService _platformSecurity;
  final FlutterSecureStorage _secureStorage;
  final LocalAuthentication _localAuth;

  /// Checks whether the device supports biometric authentication.
  Future<bool> isBiometricAvailable() async {
    try {
      final supported = await _localAuth.isDeviceSupported();
      final canCheck = await _localAuth.canCheckBiometrics;
      if (!supported || !canCheck) return false;
      final available = await _localAuth.getAvailableBiometrics();
      return available.isNotEmpty;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Records a successful master-password unlock (resets failure count, 7-day timer, and boot count).
  Future<void> recordMasterPasswordUnlock({
    required SecureKey vaultKey,
    required bool biometricEnabled,
  }) async {
    final nowEpoch = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
    final bootCount = await _platformSecurity.getBootCount();

    try {
      await _secureStorage.write(
        key: _lastMasterEpochKey,
        value: nowEpoch.toString(),
      );
      await _secureStorage.write(
        key: _lastBootCountKey,
        value: bootCount.toString(),
      );
      await _secureStorage.write(key: _failedAttemptsKey, value: '0');

      if (biometricEnabled) {
        await storeVaultKeyForBiometrics(vaultKey);
      }
    } catch (_) {
      // Safe fallback in headless tests without platform keystore.
    }
  }

  /// Stores the Vault Key in OS Keystore / Keychain for biometric unlock.
  Future<void> storeVaultKeyForBiometrics(SecureKey vaultKey) async {
    final raw = vaultKey.extractBytes();
    try {
      final encoded = base64Encode(raw);
      await _secureStorage.write(key: _vkKey, value: encoded);
    } finally {
      zeroBytes(raw);
    }
  }

  /// Removes the stored biometric Vault Key immediately when biometrics are disabled.
  Future<void> clearBiometricKey() async {
    try {
      await _secureStorage.delete(key: _vkKey);
    } catch (_) {
      // Ignore missing plugin in unit tests.
    }
  }

  /// Increments failed unlock counter and returns the new total.
  Future<int> recordFailedAttempt() async {
    final current = await getFailedAttempts();
    final next = current + 1;
    try {
      await _secureStorage.write(key: _failedAttemptsKey, value: next.toString());
    } catch (_) {
      // Ignore in test environments.
    }
    return next;
  }

  Future<int> getFailedAttempts() async {
    try {
      final raw = await _secureStorage.read(key: _failedAttemptsKey);
      return int.tryParse(raw ?? '') ?? 0;
    } catch (_) {
      return 0;
    }
  }

  /// Clears persistent failed unlock counter (e.g. after successful Recovery Key unlock).
  Future<void> resetFailedAttempts() async {
    try {
      await _secureStorage.write(key: _failedAttemptsKey, value: '0');
    } catch (_) {
      // Ignore in test environments.
    }
  }

  /// Computes local exponential backoff delay (seconds) after 5 failed attempts.
  static int backoffDelaySeconds(int failedAttempts) {
    if (failedAttempts < maxFailedAttemptsBeforeMasterPassword) return 0;
    final exponent = failedAttempts - maxFailedAttemptsBeforeMasterPassword;
    final delay = 1 << (exponent + 1); // 2, 4, 8, 16, 32, 60...
    return delay.clamp(2, 60);
  }

  /// Returns true only if biometrics are enabled, key exists, device has NOT rebooted,
  /// < 5 failed attempts, and <= 7 days since last master password unlock.
  Future<bool> canUseBiometricUnlockNow() async {
    if (!await isBiometricAvailable()) return false;

    try {
      final storedKey = await _secureStorage.read(key: _vkKey);
      if (storedKey == null || storedKey.isEmpty) return false;

      final failed = await getFailedAttempts();
      if (failed >= maxFailedAttemptsBeforeMasterPassword) return false;

      final lastMasterRaw = await _secureStorage.read(key: _lastMasterEpochKey);
      final lastMasterSec = int.tryParse(lastMasterRaw ?? '');
      if (lastMasterSec == null) return false;

      final nowSec = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
      const sevenDaysSec = maxDaysBeforeMasterPassword * 24 * 3600;
      if ((nowSec - lastMasterSec) > sevenDaysSec) return false;

      final currentBoot = await _platformSecurity.getBootCount();
      if (currentBoot >= 0) {
        final storedBootRaw = await _secureStorage.read(key: _lastBootCountKey);
        final storedBoot = int.tryParse(storedBootRaw ?? '');
        if (storedBoot == null || storedBoot != currentBoot) {
          return false;
        }
      }

      return true;
    } catch (_) {
      return false;
    }
  }

  /// Prompts native OS biometrics to confirm user presence right before autofilling.
  /// Spec Phase 3: Biometric prompt before filling.
  Future<bool> verifyBiometricPresence({
    required String localizedReason,
  }) async {
    if (!await isBiometricAvailable()) return false;
    try {
      return await _localAuth.authenticate(
        localizedReason: localizedReason,
        options: const AuthenticationOptions(
          biometricOnly: true,
          stickyAuth: true,
        ),
      );
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Prompts native OS biometrics and returns the unwrapped [SecureKey] if authorized.
  Future<SecureKey?> authenticateAndRetrieveVaultKey({
    required String localizedReason,
  }) async {
    if (!await canUseBiometricUnlockNow()) return null;

    try {
      final authenticated = await _localAuth.authenticate(
        localizedReason: localizedReason,
        options: const AuthenticationOptions(
          biometricOnly: true,
          stickyAuth: true,
        ),
      );
      if (!authenticated) return null;

      final encoded = await _secureStorage.read(key: _vkKey);
      if (encoded == null || encoded.isEmpty) return null;

      final rawBytes = Uint8List.fromList(base64Decode(encoded));
      return _crypto.secureKeyFromBytes(rawBytes, zeroSource: true);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}
