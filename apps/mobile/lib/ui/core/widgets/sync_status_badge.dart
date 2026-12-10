import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:sync_drive/sync_drive.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../theme/talachabi_colors.dart';
import '../theme/talachabi_typography.dart';

/// Displays clear, accessible sync status (Synced, Syncing, Offline, Error, Local-only)
/// using both icon/color AND explicit text label / TalkBack semantics.
class SyncStatusBadge extends StatelessWidget {
  const SyncStatusBadge({
    super.key,
    required this.status,
    this.compact = false,
    this.onTap,
  });

  final SyncStatus status;
  final bool compact;
  final VoidCallback? onTap;

  static String labelFor(AppLocalizations l10n, SyncState state) {
    return switch (state) {
      SyncState.localOnly => l10n.syncLocalOnly,
      SyncState.synced => l10n.syncStateSynced,
      SyncState.syncing => l10n.syncStateSyncing,
      SyncState.offline => l10n.syncStateOffline,
      SyncState.error => l10n.syncStateError,
    };
  }

  @override
  Widget build(BuildContext context) {
    final c = context.tc;
    final l10n = AppLocalizations.of(context);
    final baseLabel = labelFor(l10n, status.state);
    final label = status.state == SyncState.error &&
            status.errorCode != null &&
            status.errorCode!.isNotEmpty
        ? '$baseLabel (${status.errorCode})'
        : baseLabel;

    final (IconData icon, Color color) = switch (status.state) {
      SyncState.localOnly => (LucideIcons.hardDrive, c.textMuted),
      SyncState.synced => (LucideIcons.cloudCheck, c.accent),
      SyncState.syncing => (LucideIcons.refreshCw, c.primary),
      SyncState.offline => (LucideIcons.cloudOff, c.warning),
      SyncState.error => (LucideIcons.cloudAlert, c.danger),
    };

    if (compact) {
      return Semantics(
        label: label,
        button: onTap != null,
        child: IconButton(
          key: const Key('vault_sync_status_button'),
          tooltip: label,
          onPressed: status.state == SyncState.syncing ? null : onTap,
          icon: status.state == SyncState.syncing
              ? SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: color,
                  ),
                )
              : Icon(icon, size: 20, color: color),
        ),
      );
    }

    return Semantics(
      label: label,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: TalachabiSpace.sm,
          vertical: 6,
        ),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(TalachabiSpace.radiusPill),
          border: Border.all(color: color.withValues(alpha: 0.4)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (status.state == SyncState.syncing)
              SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2, color: color),
              )
            else
              Icon(icon, size: 15, color: color),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: color,
                      fontWeight: FontWeight.w600,
                    ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
