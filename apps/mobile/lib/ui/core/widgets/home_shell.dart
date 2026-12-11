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
/// - `>= 840dp`: Custom polished Desktop Sidebar (extended at `>= 1040dp`) where
///   both the icon and label highlight together inside a unified rounded pill.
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
            final useSidebar =
                constraints.maxWidth >= HomeShell.desktopRailBreakpoint;
            if (!useSidebar) {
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
                  _DesktopSidebar(
                    key: const Key('desktop_navigation_rail'),
                    extended: extended,
                    selectedIndex: widget.navigationShell.currentIndex,
                    onSelect: _goBranch,
                    onShowShortcuts: () => showDesktopShortcutsDialog(context),
                    onLockVault: () =>
                        ref.read(vaultSessionProvider.notifier).lock(),
                    items: [
                      _SidebarDestination(
                        icon: LucideIcons.shield,
                        label: l10n.navVault,
                      ),
                      _SidebarDestination(
                        icon: LucideIcons.sparkles,
                        label: l10n.navGenerator,
                      ),
                      _SidebarDestination(
                        icon: LucideIcons.heartPulse,
                        label: l10n.navHealth,
                      ),
                      _SidebarDestination(
                        icon: LucideIcons.settings,
                        label: l10n.navSettings,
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

@immutable
class _SidebarDestination {
  const _SidebarDestination({required this.icon, required this.label});

  final IconData icon;
  final String label;
}

/// Custom Desktop Sidebar where active & hover states highlight BOTH the icon
/// and label inside a unified rounded pill (never an isolated icon-only pill).
class _DesktopSidebar extends StatelessWidget {
  const _DesktopSidebar({
    super.key,
    required this.extended,
    required this.selectedIndex,
    required this.onSelect,
    required this.onShowShortcuts,
    required this.onLockVault,
    required this.items,
  });

  final bool extended;
  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final VoidCallback onShowShortcuts;
  final VoidCallback onLockVault;
  final List<_SidebarDestination> items;

  @override
  Widget build(BuildContext context) {
    final c = context.tc;
    final l10n = AppLocalizations.of(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    return AnimatedContainer(
      duration:
          reduceMotion ? Duration.zero : const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      width: extended ? 236 : 92,
      color: c.surface,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: TalachabiSpace.sm,
            vertical: TalachabiSpace.md,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Brand header
              Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: extended ? TalachabiSpace.xs : 0,
                  vertical: TalachabiSpace.xs,
                ),
                child: Row(
                  mainAxisAlignment: extended
                      ? MainAxisAlignment.start
                      : MainAxisAlignment.center,
                  children: [
                    const TalachabiLockIcon(isUnlocked: true, size: 34),
                    if (extended) ...[
                      const SizedBox(width: TalachabiSpace.sm),
                      Expanded(
                        child: Text(
                          l10n.appName,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context)
                              .textTheme
                              .titleLarge
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: TalachabiSpace.lg),

              // Primary navigation items
              for (var i = 0; i < items.length; i++) ...[
                _SidebarNavTile(
                  key: Key('desktop_sidebar_item_$i'),
                  icon: items[i].icon,
                  label: items[i].label,
                  selected: selectedIndex == i,
                  extended: extended,
                  onTap: () => onSelect(i),
                ),
                const SizedBox(height: TalachabiSpace.xs),
              ],

              const Spacer(),
              Divider(color: c.border, height: TalachabiSpace.lg),

              // Footer utility actions
              _SidebarActionTile(
                key: const Key('rail_shortcuts_button'),
                icon: LucideIcons.keyboard,
                label: l10n.keyboardShortcutsTitle,
                extended: extended,
                foreground: c.textMuted,
                onTap: onShowShortcuts,
              ),
              const SizedBox(height: TalachabiSpace.xs),
              _SidebarActionTile(
                key: const Key('rail_lock_button'),
                icon: LucideIcons.lock,
                label: l10n.shortcutLockVault,
                extended: extended,
                foreground: c.primary,
                onTap: onLockVault,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SidebarNavTile extends StatefulWidget {
  const _SidebarNavTile({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.extended,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final bool extended;
  final VoidCallback onTap;

  @override
  State<_SidebarNavTile> createState() => _SidebarNavTileState();
}

class _SidebarNavTileState extends State<_SidebarNavTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final c = context.tc;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final selected = widget.selected;

    final Color bgColor;
    final Color borderColor;
    final Color fgColor;

    if (selected) {
      bgColor = c.primary.withValues(alpha: 0.16);
      borderColor = c.primary.withValues(alpha: 0.45);
      fgColor = c.primary;
    } else if (_hovered) {
      bgColor = c.surface2;
      borderColor = c.border;
      fgColor = c.text;
    } else {
      bgColor = Colors.transparent;
      borderColor = Colors.transparent;
      fgColor = c.textMuted;
    }

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: widget.onTap,
          borderRadius: BorderRadius.circular(TalachabiSpace.radiusCard),
          splashColor: c.primary.withValues(alpha: 0.14),
          highlightColor: c.primary.withValues(alpha: 0.08),
          child: AnimatedContainer(
            duration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            constraints: const BoxConstraints(
              minHeight: TalachabiSpace.minTapTarget,
            ),
            padding: EdgeInsets.symmetric(
              horizontal: widget.extended ? TalachabiSpace.sm : TalachabiSpace.xs,
              vertical: widget.extended ? TalachabiSpace.sm : TalachabiSpace.xs,
            ),
            decoration: BoxDecoration(
              color: bgColor,
              borderRadius: BorderRadius.circular(TalachabiSpace.radiusCard),
              border: Border.all(color: borderColor, width: 1),
              boxShadow: selected
                  ? [
                      BoxShadow(
                        color: c.primary.withValues(alpha: 0.12),
                        blurRadius: 12,
                        offset: const Offset(0, 2),
                      ),
                    ]
                  : const [],
            ),
            child: widget.extended
                ? Row(
                    children: [
                      AnimatedContainer(
                        duration: reduceMotion
                            ? Duration.zero
                            : const Duration(milliseconds: 180),
                        curve: Curves.easeOutCubic,
                        width: 3,
                        height: selected ? 20 : 0,
                        margin: const EdgeInsets.only(right: TalachabiSpace.sm),
                        decoration: BoxDecoration(
                          color: selected ? c.primary : Colors.transparent,
                          borderRadius: BorderRadius.circular(
                            TalachabiSpace.radiusPill,
                          ),
                        ),
                      ),
                      Icon(widget.icon, size: 20, color: fgColor),
                      const SizedBox(width: TalachabiSpace.sm),
                      Expanded(
                        child: Text(
                          widget.label,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context)
                              .textTheme
                              .labelLarge
                              ?.copyWith(
                                color: fgColor,
                                fontWeight: selected
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                              ),
                        ),
                      ),
                    ],
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(widget.icon, size: 20, color: fgColor),
                      const SizedBox(height: 4),
                      Text(
                        widget.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: fgColor,
                              fontWeight: selected
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

class _SidebarActionTile extends StatefulWidget {
  const _SidebarActionTile({
    super.key,
    required this.icon,
    required this.label,
    required this.extended,
    required this.foreground,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool extended;
  final Color foreground;
  final VoidCallback onTap;

  @override
  State<_SidebarActionTile> createState() => _SidebarActionTileState();
}

class _SidebarActionTileState extends State<_SidebarActionTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final c = context.tc;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    return Tooltip(
      message: widget.extended ? '' : widget.label,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: widget.onTap,
            borderRadius: BorderRadius.circular(TalachabiSpace.radiusCard),
            child: AnimatedContainer(
              duration: reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 160),
              curve: Curves.easeOutCubic,
              constraints: const BoxConstraints(
                minHeight: TalachabiSpace.minTapTarget,
              ),
              padding: EdgeInsets.symmetric(
                horizontal:
                    widget.extended ? TalachabiSpace.sm : TalachabiSpace.xs,
                vertical: TalachabiSpace.xs,
              ),
              decoration: BoxDecoration(
                color: _hovered ? c.surface2 : Colors.transparent,
                borderRadius: BorderRadius.circular(TalachabiSpace.radiusCard),
                border: Border.all(
                  color: _hovered ? c.border : Colors.transparent,
                ),
              ),
              child: widget.extended
                  ? Row(
                      children: [
                        const SizedBox(width: 15),
                        Icon(widget.icon, size: 19, color: widget.foreground),
                        const SizedBox(width: TalachabiSpace.sm),
                        Expanded(
                          child: Text(
                            widget.label,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context)
                                .textTheme
                                .labelLarge
                                ?.copyWith(
                                  color: widget.foreground,
                                  fontWeight: FontWeight.w500,
                                ),
                          ),
                        ),
                      ],
                    )
                  : Center(
                      child: Icon(
                        widget.icon,
                        size: 20,
                        color: widget.foreground,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
