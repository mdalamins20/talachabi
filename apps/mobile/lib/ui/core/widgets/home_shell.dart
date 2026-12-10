import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../../state/app_providers.dart';
import '../../../state/sync_controller.dart';
import '../../../widgets/app_update_dialog.dart';
import '../shortcuts/desktop_shortcuts.dart';
import '../theme/talachabi_colors.dart';
import '../theme/talachabi_typography.dart';
import 'talachabi_lock_icon.dart';

/// Adaptive 4-tab navigation shell: Vault | Generator | Health | Settings.
/// Uses `LayoutBuilder` window width breakpoints (Material 3 Window Size Classes):
/// - `< 840dp`: Mobile/compact bottom `NavigationBar`
/// - `>= 840dp`: Desktop/expanded `NavigationRail` (extended at `>= 1040dp`)
/// Also binds desktop keyboard shortcuts (`Ctrl/Cmd + F/N/L/G/S/,//`).
class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  static const double desktopRailBreakpoint = 840;
  static const double extendedRailBreakpoint = 1040;

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      AppUpdateDialog.checkOnStartup(context);
    });
  }

  void _goBranch(int index) {
    widget.navigationShell.goBranch(
      index,
      initialLocation: index == widget.navigationShell.currentIndex,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.tc;

    final bindings = buildDesktopShortcutBindings(
      onFocusSearch: () {
        _goBranch(0);
        ref.read(vaultSearchFocusTriggerProvider.notifier).trigger();
      },
      onAddItem: () {
        _goBranch(0);
        context.push('/vault/add');
      },
      onLockVault: () => ref.read(vaultSessionProvider.notifier).lock(),
      onOpenGenerator: () => _goBranch(1),
      onSyncNow: () => ref.read(syncStatusProvider.notifier).syncNow(),
      onOpenSettings: () => _goBranch(3),
      onShowHelp: () => showDesktopShortcutsDialog(context),
    );

    return CallbackShortcuts(
      bindings: bindings,
      child: Focus(
        autofocus: true,
        includeSemantics: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final useRail = constraints.maxWidth >= HomeShell.desktopRailBreakpoint;
            if (!useRail) {
              return Scaffold(
                body: widget.navigationShell,
                bottomNavigationBar: Container(
                  decoration: BoxDecoration(
                    border: Border(top: BorderSide(color: c.border)),
                  ),
                  child: NavigationBar(
                    key: const Key('mobile_bottom_nav'),
                    selectedIndex: widget.navigationShell.currentIndex,
                    onDestinationSelected: _goBranch,
                    destinations: [
                      NavigationDestination(
                        icon: const Icon(LucideIcons.shield),
                        label: l10n.navVault,
                      ),
                      NavigationDestination(
                        icon: const Icon(LucideIcons.sparkles),
                        label: l10n.navGenerator,
                      ),
                      NavigationDestination(
                        icon: const Icon(LucideIcons.heartPulse),
                        label: l10n.navHealth,
                      ),
                      NavigationDestination(
                        icon: const Icon(LucideIcons.settings),
                        label: l10n.navSettings,
                      ),
                    ],
                  ),
                ),
              );
            }

            final extended =
                constraints.maxWidth >= HomeShell.extendedRailBreakpoint;
            return Scaffold(
              body: Row(
                children: [
                  NavigationRail(
                    key: const Key('desktop_navigation_rail'),
                    backgroundColor: c.surface,
                    extended: extended,
                    labelType: extended
                        ? NavigationRailLabelType.none
                        : NavigationRailLabelType.all,
                    minWidth: 80,
                    minExtendedWidth: 224,
                    selectedIndex: widget.navigationShell.currentIndex,
                    onDestinationSelected: _goBranch,
                    leading: Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: TalachabiSpace.md,
                        horizontal: TalachabiSpace.sm,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const TalachabiLockIcon(isUnlocked: true, size: 32),
                          if (extended) ...[
                            const SizedBox(width: TalachabiSpace.sm),
                            Text(
                              l10n.appName,
                              style: Theme.of(context)
                                  .textTheme
                                  .titleLarge
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ],
                        ],
                      ),
                    ),
                    trailing: Expanded(
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: Padding(
                          padding: const EdgeInsets.only(
                            bottom: TalachabiSpace.md,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                key: const Key('rail_shortcuts_button'),
                                tooltip: l10n.keyboardShortcutsTitle,
                                icon: const Icon(LucideIcons.keyboard),
                                onPressed: () =>
                                    showDesktopShortcutsDialog(context),
                              ),
                              const SizedBox(height: TalachabiSpace.xs),
                              IconButton(
                                key: const Key('rail_lock_button'),
                                tooltip: l10n.shortcutLockVault,
                                icon: Icon(LucideIcons.lock, color: c.primary),
                                onPressed: () => ref
                                    .read(vaultSessionProvider.notifier)
                                    .lock(),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    destinations: [
                      NavigationRailDestination(
                        icon: const Icon(LucideIcons.shield),
                        label: Text(l10n.navVault),
                      ),
                      NavigationRailDestination(
                        icon: const Icon(LucideIcons.sparkles),
                        label: Text(l10n.navGenerator),
                      ),
                      NavigationRailDestination(
                        icon: const Icon(LucideIcons.heartPulse),
                        label: Text(l10n.navHealth),
                      ),
                      NavigationRailDestination(
                        icon: const Icon(LucideIcons.settings),
                        label: Text(l10n.navSettings),
                      ),
                    ],
                  ),
                  VerticalDivider(width: 1, thickness: 1, color: c.border),
                  Expanded(child: widget.navigationShell),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
