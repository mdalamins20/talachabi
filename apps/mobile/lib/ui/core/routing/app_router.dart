import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../state/app_providers.dart';
import '../../../state/autofill_controller.dart';
import '../../features/autofill/autofill_picker_screen.dart';
import '../../features/create_vault/create_vault_screen.dart';
import '../../features/generator/generator_screen.dart';
import '../../features/health/health_screen.dart';
import '../../features/onboarding/onboarding_screen.dart';
import '../../features/qr_login/qr_login_panel.dart';
import '../../features/qr_login/qr_scanner_screen.dart';
import '../../features/recovery_key/recovery_key_screen.dart';
import '../../features/settings/settings_screen.dart';
import '../../features/splash/splash_screen.dart';
import '../../features/unlock/unlock_screen.dart';
import '../../features/vault/add_edit_item_screen.dart';
import '../../features/vault/item_detail_screen.dart';
import '../../features/vault/vault_list_screen.dart';
import '../widgets/home_shell.dart';

/// Smooth, subtle Fade + Slide transition respecting system "reduce motion".
CustomTransitionPage<void> _talachabiPage({
  required LocalKey key,
  required Widget child,
}) {
  return CustomTransitionPage<void>(
    key: key,
    child: child,
    transitionDuration: const Duration(milliseconds: 200),
    reverseTransitionDuration: const Duration(milliseconds: 180),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      if (MediaQuery.disableAnimationsOf(context)) {
        return child;
      }
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.025),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        ),
      );
    },
  );
}

class _RouterRefreshNotifier extends ChangeNotifier {
  _RouterRefreshNotifier(Ref ref) {
    ref.listen<VaultSessionState>(
      vaultSessionProvider,
      (prev, next) {
        if (prev?.phase != next.phase) {
          notifyListeners();
        }
      },
    );
    ref.listen<AutofillState>(
      autofillProvider,
      (prev, next) {
        if (prev?.pendingRequest != next.pendingRequest) {
          notifyListeners();
        }
      },
    );
  }
}

final appRouterProvider = Provider<GoRouter>((ref) {
  final refreshListenable = _RouterRefreshNotifier(ref);
  ref.onDispose(refreshListenable.dispose);

  return GoRouter(
    initialLocation: '/splash',
    refreshListenable: refreshListenable,
    redirect: (context, state) {
      final session = ref.read(vaultSessionProvider);
      final settings = ref.read(settingsProvider);
      final loc = state.matchedLocation;

      switch (session.phase) {
        case VaultSessionPhase.loading:
          return loc == '/splash' ? null : '/splash';
        case VaultSessionPhase.noVault:
          if (loc == '/onboarding' ||
              loc == '/create-vault' ||
              loc == '/qr-login') {
            return null;
          }
          return settings.onboardingCompleted ? '/create-vault' : '/onboarding';
        case VaultSessionPhase.awaitingRecoveryConfirmation:
          return loc == '/recovery-key' ? null : '/recovery-key';
        case VaultSessionPhase.locked:
          if (loc == '/unlock' || loc == '/qr-login') return null;
          return '/unlock';
        case VaultSessionPhase.unlocked:
          final autofill = ref.read(autofillProvider);
          if (autofill.hasPendingFill) {
            return loc == '/autofill-pick' ? null : '/autofill-pick';
          }
          if (autofill.hasPendingSave) {
            return loc == '/vault/add' ? null : '/vault/add';
          }
          if (loc == '/splash' ||
              loc == '/onboarding' ||
              loc == '/create-vault' ||
              loc == '/recovery-key' ||
              loc == '/unlock' ||
              loc == '/qr-login' ||
              loc == '/autofill-pick') {
            return '/vault';
          }
          return null;
      }
    },
    routes: [
      GoRoute(
        path: '/splash',
        pageBuilder: (context, state) => _talachabiPage(
          key: state.pageKey,
          child: const SplashScreen(),
        ),
      ),
      GoRoute(
        path: '/onboarding',
        pageBuilder: (context, state) => _talachabiPage(
          key: state.pageKey,
          child: const OnboardingScreen(),
        ),
      ),
      GoRoute(
        path: '/create-vault',
        pageBuilder: (context, state) => _talachabiPage(
          key: state.pageKey,
          child: const CreateVaultScreen(),
        ),
      ),
      GoRoute(
        path: '/recovery-key',
        pageBuilder: (context, state) => _talachabiPage(
          key: state.pageKey,
          child: const RecoveryKeyScreen(),
        ),
      ),
      GoRoute(
        path: '/unlock',
        pageBuilder: (context, state) => _talachabiPage(
          key: state.pageKey,
          child: const UnlockScreen(),
        ),
      ),
      GoRoute(
        path: '/qr-login',
        pageBuilder: (context, state) => _talachabiPage(
          key: state.pageKey,
          child: const QrLoginScreen(),
        ),
      ),
      GoRoute(
        path: '/qr-scan',
        pageBuilder: (context, state) => _talachabiPage(
          key: state.pageKey,
          child: const QrScannerScreen(),
        ),
      ),
      GoRoute(
        path: '/autofill-pick',
        pageBuilder: (context, state) => _talachabiPage(
          key: state.pageKey,
          child: const AutofillPickerScreen(),
        ),
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            HomeShell(navigationShell: navigationShell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/vault',
                builder: (context, state) => const VaultListScreen(),
                routes: [
                  GoRoute(
                    path: 'add',
                    pageBuilder: (context, state) {
                      final extra = state.extra is Map<String, String>
                          ? state.extra as Map<String, String>
                          : null;
                      return _talachabiPage(
                        key: state.pageKey,
                        child: AddEditItemScreen(prefill: extra),
                      );
                    },
                  ),
                  GoRoute(
                    path: 'item/:id',
                    pageBuilder: (context, state) => _talachabiPage(
                      key: state.pageKey,
                      child: ItemDetailScreen(
                        itemId: state.pathParameters['id']!,
                      ),
                    ),
                  ),
                  GoRoute(
                    path: 'edit/:id',
                    pageBuilder: (context, state) => _talachabiPage(
                      key: state.pageKey,
                      child: AddEditItemScreen(
                        editItemId: state.pathParameters['id']!,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/generator',
                builder: (context, state) => const GeneratorScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/health',
                builder: (context, state) => const HealthScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/settings',
                builder: (context, state) => const SettingsScreen(),
              ),
            ],
          ),
        ],
      ),
    ],
  );
});
