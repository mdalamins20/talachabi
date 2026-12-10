import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'l10n/generated/app_localizations.dart';
import 'state/app_providers.dart';
import 'state/autofill_controller.dart';
import 'state/sync_controller.dart';
import 'ui/core/routing/app_router.dart';
import 'ui/core/theme/talachabi_theme.dart';

/// Root Talachabi application widget.
/// Watches lifecycle events (background/screen off) and pointer/key activity for auto-lock.
class TalachabiApp extends ConsumerStatefulWidget {
  const TalachabiApp({super.key});

  @override
  ConsumerState<TalachabiApp> createState() => _TalachabiAppState();
}

class _TalachabiAppState extends ConsumerState<TalachabiApp> {
  late final AppLifecycleListener _lifecycleListener;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onHardwareKeyEvent);
    _lifecycleListener = AppLifecycleListener(
      onPause: () => ref.read(vaultSessionProvider.notifier).onAppBackgrounded(),
      onHide: () => ref.read(vaultSessionProvider.notifier).onAppBackgrounded(),
      onResume: () {
        ref.read(vaultSessionProvider.notifier).onAppResumed();
        ref.read(autofillProvider.notifier).refreshServiceStatus();
        unawaited(ref.read(syncStatusProvider.notifier).onAppResumed());
      },
    );
  }

  bool _onHardwareKeyEvent(KeyEvent event) {
    if (event is KeyDownEvent) {
      ref.read(vaultSessionProvider.notifier).registerUserActivity();
    }
    return false;
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onHardwareKeyEvent);
    _lifecycleListener.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final router = ref.watch(appRouterProvider);

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) =>
          ref.read(vaultSessionProvider.notifier).registerUserActivity(),
      child: MaterialApp.router(
        title: 'Talachabi',
        debugShowCheckedModeBanner: false,
        themeMode: settings.themeMode,
        theme: TalachabiTheme.light(isBengali: settings.isBengali),
        darkTheme: TalachabiTheme.dark(isBengali: settings.isBengali),
        locale: settings.locale,
        supportedLocales: const [
          Locale('en'),
          Locale('bn'),
        ],
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        routerConfig: router,
      ),
    );
  }
}
