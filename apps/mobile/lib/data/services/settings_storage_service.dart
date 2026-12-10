import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../../domain/models/app_settings.dart';

/// Stores non-sensitive UI/security preferences in `talachabi-prefs.json`.
/// Never stores master passwords, derived keys, vault keys, or decrypted items.
class SettingsStorageService {
  SettingsStorageService({Directory? overrideDirectory})
      : _overrideDirectory = overrideDirectory;

  static const String prefsFileName = 'talachabi-prefs.json';
  final Directory? _overrideDirectory;

  Future<File> _resolveFile() async {
    final dir = _overrideDirectory ?? await getApplicationDocumentsDirectory();
    return File('${dir.path}${Platform.pathSeparator}$prefsFileName');
  }

  Future<AppSettings> load({bool allowDesktopNever = false}) async {
    try {
      final file = await _resolveFile();
      if (!await file.exists()) return const AppSettings();
      final decoded =
          jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      return AppSettings.fromJson(
        decoded,
        allowDesktopNever: allowDesktopNever,
      );
    } catch (_) {
      return const AppSettings();
    }
  }

  Future<void> save(AppSettings settings) async {
    final file = await _resolveFile();
    if (!await file.parent.exists()) {
      await file.parent.create(recursive: true);
    }
    await file.writeAsString(jsonEncode(settings.toJson()), flush: true);
  }
}
