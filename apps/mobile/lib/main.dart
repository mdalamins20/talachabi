import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sodium_libs/sodium_libs_sumo.dart';

import 'state/app_providers.dart';
import 'talachabi_app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Zero-telemetry global error shield: prevents non-fatal async / background
  // platform exceptions from terminating the app, while NEVER logging secrets.
  FlutterError.onError = (FlutterErrorDetails details) {
    // Intentionally silent in release/profile to obey zero-logging rule.
  };
  PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
    return true;
  };

  final sodium = await SodiumSumoInit.init();

  runApp(
    ProviderScope(
      overrides: [
        sodiumProvider.overrideWithValue(sodium),
      ],
      child: const TalachabiApp(),
    ),
  );
}
