import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../theme/talachabi_colors.dart';
import '../theme/talachabi_typography.dart';

/// Builds cross-platform desktop shortcut bindings supporting both Ctrl (Windows/Linux)
/// and Cmd/Meta (macOS).
Map<ShortcutActivator, VoidCallback> buildDesktopShortcutBindings({
  required VoidCallback onFocusSearch,
  required VoidCallback onAddItem,
  required VoidCallback onLockVault,
  required VoidCallback onOpenGenerator,
  required VoidCallback onSyncNow,
  required VoidCallback onOpenSettings,
  required VoidCallback onShowHelp,
}) {
  return <ShortcutActivator, VoidCallback>{
    // Focus vault search: Ctrl+F / Cmd+F
    const SingleActivator(LogicalKeyboardKey.keyF, control: true):
        onFocusSearch,
    const SingleActivator(LogicalKeyboardKey.keyF, meta: true): onFocusSearch,

    // Add new item: Ctrl+N / Cmd+N
    const SingleActivator(LogicalKeyboardKey.keyN, control: true): onAddItem,
    const SingleActivator(LogicalKeyboardKey.keyN, meta: true): onAddItem,

    // Lock vault immediately: Ctrl+L / Cmd+L
    const SingleActivator(LogicalKeyboardKey.keyL, control: true): onLockVault,
    const SingleActivator(LogicalKeyboardKey.keyL, meta: true): onLockVault,

    // Open password generator: Ctrl+G / Cmd+G
    const SingleActivator(LogicalKeyboardKey.keyG, control: true):
        onOpenGenerator,
    const SingleActivator(LogicalKeyboardKey.keyG, meta: true): onOpenGenerator,

    // Sync vault now: Ctrl+S / Cmd+S
    const SingleActivator(LogicalKeyboardKey.keyS, control: true): onSyncNow,
    const SingleActivator(LogicalKeyboardKey.keyS, meta: true): onSyncNow,

    // Open settings: Ctrl+, / Cmd+,
    const SingleActivator(LogicalKeyboardKey.comma, control: true):
        onOpenSettings,
    const SingleActivator(LogicalKeyboardKey.comma, meta: true): onOpenSettings,

    // Show shortcuts cheat sheet: Ctrl+/ / Cmd+/ / F1
    const SingleActivator(LogicalKeyboardKey.slash, control: true): onShowHelp,
    const SingleActivator(LogicalKeyboardKey.slash, meta: true): onShowHelp,
    const SingleActivator(LogicalKeyboardKey.f1): onShowHelp,
  };
}

/// Shows an accessible cheat sheet of all desktop keyboard shortcuts in EN/BN.
Future<void> showDesktopShortcutsDialog(BuildContext context) {
  final l10n = AppLocalizations.of(context);
  final c = context.tc;
  final isMac = defaultTargetPlatform == TargetPlatform.macOS;
  final mod = isMac ? '⌘' : 'Ctrl';

  final rows = <(String, String)>[
    ('$mod + F', l10n.shortcutFocusSearch),
    ('$mod + N', l10n.shortcutNewItem),
    ('$mod + L', l10n.shortcutLockVault),
    ('$mod + G', l10n.shortcutOpenGenerator),
    ('$mod + S', l10n.shortcutSyncNow),
    ('$mod + ,', l10n.shortcutOpenSettings),
    ('$mod + /', l10n.shortcutShowHelp),
  ];

  return showDialog<void>(
    context: context,
    builder: (dialogCtx) => AlertDialog(
      key: const Key('desktop_shortcuts_dialog'),
      title: Row(
        children: [
          Icon(LucideIcons.keyboard, color: c.primary, size: 22),
          const SizedBox(width: TalachabiSpace.sm),
          Expanded(child: Text(l10n.keyboardShortcutsTitle)),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (keys, label) in rows)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    children: [
                      Expanded(child: Text(label)),
                      const SizedBox(width: TalachabiSpace.md),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: c.surface2,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: c.border),
                        ),
                        child: Text(
                          keys,
                          style: TextStyle(
                            fontFamily: 'JetBrainsMono',
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: c.primary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(dialogCtx).pop(),
          child: Text(l10n.done),
        ),
      ],
    ),
  );
}
