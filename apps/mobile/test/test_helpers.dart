import 'dart:ffi';
import 'dart:io';

import 'package:sodium/sodium_sumo.dart';

/// Loads native libsodium for Flutter VM unit & widget tests across Windows, Linux, and macOS.
Future<SodiumSumo> loadFlutterTestSodium() {
  return SodiumSumoInit.init(_openLibsodium);
}

DynamicLibrary _openLibsodium() {
  final envOverride = Platform.environment['TALACHABI_LIBSODIUM_PATH'];
  if (envOverride != null && envOverride.isNotEmpty) {
    return DynamicLibrary.open(envOverride);
  }

  if (Platform.isWindows) {
    final localAppData = Platform.environment['LOCALAPPDATA'] ?? '';
    final candidates = <String>[
      '../../.dart_tool/libsodium/libsodium.dll',
      '.dart_tool/libsodium/libsodium.dll',
      if (localAppData.isNotEmpty)
        '$localAppData\\Pub\\Cache\\hosted\\pub.dev\\sodium_libs-3.4.6+4\\windows\\lib\\Release\\v143\\libsodium.dll',
      'libsodium.dll',
    ];
    for (final path in candidates) {
      if (File(path).existsSync()) {
        return DynamicLibrary.open(path);
      }
    }
    return DynamicLibrary.open('libsodium.dll');
  }

  if (Platform.isLinux) {
    for (final name in ['libsodium.so.23', 'libsodium.so.26', 'libsodium.so']) {
      try {
        return DynamicLibrary.open(name);
      } on ArgumentError {
        continue;
      }
    }
  }

  if (Platform.isMacOS) {
    for (final name in [
      'libsodium.dylib',
      '/opt/homebrew/lib/libsodium.dylib',
      '/usr/local/lib/libsodium.dylib',
    ]) {
      try {
        return DynamicLibrary.open(name);
      } on ArgumentError {
        continue;
      }
    }
  }

  return DynamicLibrary.process();
}
