import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:vault_model/vault_model.dart';

/// Persists ONLY the encrypted `talachabi-vault.json` envelope in app-private storage.
/// Writes atomically (`talachabi-vault.json.tmp` -> rename) to prevent corruption.
class LocalVaultStorage {
  LocalVaultStorage({Directory? overrideDirectory})
      : _overrideDirectory = overrideDirectory;

  static const String vaultFileName = 'talachabi-vault.json';
  static const String _tempFileName = 'talachabi-vault.json.tmp';

  final Directory? _overrideDirectory;

  Future<Directory> _resolveDir() async {
    if (_overrideDirectory != null) return _overrideDirectory;
    return getApplicationDocumentsDirectory();
  }

  Future<File> getVaultFile() async {
    final dir = await _resolveDir();
    return File('${dir.path}${Platform.pathSeparator}$vaultFileName');
  }

  Future<bool> exists() async {
    final file = await getVaultFile();
    return file.exists();
  }

  Future<VaultEnvelope?> readEnvelope() async {
    final file = await getVaultFile();
    if (!await file.exists()) return null;
    final raw = await file.readAsString();
    return VaultEnvelope.fromJsonString(raw);
  }

  Future<void> writeEnvelope(VaultEnvelope envelope) async {
    final dir = await _resolveDir();
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final tmpFile = File('${dir.path}${Platform.pathSeparator}$_tempFileName');
    final targetFile = File('${dir.path}${Platform.pathSeparator}$vaultFileName');

    await tmpFile.writeAsString(envelope.toJsonString(), flush: true);
    if (await targetFile.exists()) {
      await targetFile.delete();
    }
    await tmpFile.rename(targetFile.path);
  }

  Future<void> deleteVault() async {
    final file = await getVaultFile();
    if (await file.exists()) {
      await file.delete();
    }
  }
}
