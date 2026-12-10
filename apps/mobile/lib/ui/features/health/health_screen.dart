import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:vault_model/vault_model.dart';

import '../../../domain/models/vault_health.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../../state/app_providers.dart';
import '../../core/theme/talachabi_colors.dart';
import '../../core/theme/talachabi_typography.dart';
import '../../core/widgets/empty_state_view.dart';
import '../../core/widgets/item_avatar.dart';

/// Spec Section 7.10: Complete 5-category Password Health report:
/// weak, reused, old, breached (opt-in HIBP k-anonymity), and missing 2FA (TOTP).
class HealthScreen extends ConsumerStatefulWidget {
  const HealthScreen({super.key});

  @override
  ConsumerState<HealthScreen> createState() => _HealthScreenState();
}

class _HealthScreenState extends ConsumerState<HealthScreen> {
  Map<String, int> _breachedCounts = const {};
  bool _scanning = false;

  Future<void> _scanBreaches(List<VaultItem> items) async {
    if (_scanning) return;
    setState(() => _scanning = true);
    try {
      final result =
          await ref.read(hibpBreachServiceProvider).scanVaultLogins(items);
      if (mounted) {
        setState(() => _breachedCounts = result);
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppLocalizations.of(context).healthBreachScanError),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.tc;
    final l10n = AppLocalizations.of(context);
    final items = ref.watch(vaultSessionProvider).credentialItems;
    final settings = ref.watch(settingsProvider);
    final summary = VaultHealthSummary.analyze(
      items,
      breachedCountsById: settings.breachCheckEnabled ? _breachedCounts : const {},
    );

    final scoreColor = summary.score >= 85
        ? c.success
        : summary.score >= 60
            ? c.warning
            : c.danger;

    return Scaffold(
      appBar: AppBar(title: Text(l10n.healthTitle)),
      body: SafeArea(
        child: summary.totalLogins == 0
            ? EmptyStateView(
                icon: LucideIcons.heartPulse,
                title: l10n.healthTitle,
                body: l10n.healthNoItemsBody,
                actionLabel: l10n.addItem,
                onAction: () => context.push('/vault/add'),
              )
            : SingleChildScrollView(
                padding: const EdgeInsets.all(TalachabiSpace.md),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 540),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(TalachabiSpace.lg),
                            child: Row(
                              children: [
                                SizedBox(
                                  width: 84,
                                  height: 84,
                                  child: Stack(
                                    alignment: Alignment.center,
                                    children: [
                                      SizedBox.expand(
                                        child: CircularProgressIndicator(
                                          value: summary.score / 100.0,
                                          strokeWidth: 8,
                                          backgroundColor: c.surface2,
                                          color: scoreColor,
                                          strokeCap: StrokeCap.round,
                                        ),
                                      ),
                                      Text(
                                        '${summary.score}',
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleLarge
                                            ?.copyWith(
                                              color: scoreColor,
                                              fontWeight: FontWeight.w700,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: TalachabiSpace.lg),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        l10n.healthScoreLabel,
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodyMedium,
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        summary.weakItems.isEmpty &&
                                                summary.reusedItems.isEmpty &&
                                                summary.breachedItems.isEmpty
                                            ? l10n.healthAllGoodTitle
                                            : l10n.healthCountItems(
                                                summary.weakItems.length +
                                                    summary.reusedItems.length +
                                                    summary.breachedItems.length,
                                              ),
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleLarge,
                                      ),
                                      if (summary.weakItems.isEmpty &&
                                          summary.reusedItems.isEmpty &&
                                          summary.breachedItems.isEmpty) ...[
                                        const SizedBox(height: 4),
                                        Text(
                                          l10n.healthAllGoodBody,
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall,
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: TalachabiSpace.md),
                        // Opt-in HIBP k-anonymity toggle card (OFF by default)
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(TalachabiSpace.sm),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                SwitchListTile(
                                  key: const Key('hibp_opt_in_switch'),
                                  secondary: Icon(
                                    LucideIcons.radar,
                                    color: settings.breachCheckEnabled
                                        ? c.accent
                                        : c.textMuted,
                                  ),
                                  title: Text(l10n.healthBreachOptInTitle),
                                  subtitle:
                                      Text(l10n.healthBreachOptInSubtitle),
                                  value: settings.breachCheckEnabled,
                                  onChanged: (v) async {
                                    await ref
                                        .read(settingsProvider.notifier)
                                        .setBreachCheckEnabled(v);
                                    if (!v && mounted) {
                                      setState(() => _breachedCounts = const {});
                                    }
                                  },
                                ),
                                if (settings.breachCheckEnabled) ...[
                                  const SizedBox(height: TalachabiSpace.xs),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: TalachabiSpace.md,
                                    ),
                                    child: OutlinedButton.icon(
                                      key: const Key('hibp_scan_button'),
                                      onPressed: _scanning
                                          ? null
                                          : () => _scanBreaches(items),
                                      icon: _scanning
                                          ? const SizedBox(
                                              width: 16,
                                              height: 16,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                              ),
                                            )
                                          : const Icon(
                                              LucideIcons.shieldAlert,
                                              size: 18,
                                            ),
                                      label: Text(
                                        _scanning
                                            ? l10n.healthScanningBreaches
                                            : l10n.healthScanBreaches,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: TalachabiSpace.sm),
                        if (settings.breachCheckEnabled) ...[
                          _HealthCategoryCard(
                            icon: LucideIcons.flame,
                            color: c.danger,
                            title: l10n.healthBreached,
                            items: summary.breachedItems,
                          ),
                          const SizedBox(height: TalachabiSpace.sm),
                        ],
                        _HealthCategoryCard(
                          icon: LucideIcons.shieldAlert,
                          color: c.danger,
                          title: l10n.healthWeak,
                          items: summary.weakItems,
                        ),
                        const SizedBox(height: TalachabiSpace.sm),
                        _HealthCategoryCard(
                          icon: LucideIcons.copy,
                          color: c.warning,
                          title: l10n.healthReused,
                          items: summary.reusedItems,
                        ),
                        const SizedBox(height: TalachabiSpace.sm),
                        _HealthCategoryCard(
                          icon: LucideIcons.clock,
                          color: c.accent,
                          title: l10n.healthOld,
                          items: summary.oldItems,
                        ),
                        const SizedBox(height: TalachabiSpace.sm),
                        _HealthCategoryCard(
                          icon: LucideIcons.smartphone,
                          color: c.warning,
                          title: l10n.healthMissing2fa,
                          items: summary.missing2faItems,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}

class _HealthCategoryCard extends StatelessWidget {
  const _HealthCategoryCard({
    required this.icon,
    required this.color,
    required this.title,
    required this.items,
  });

  final IconData icon;
  final Color color;
  final String title;
  final List<VaultItem> items;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Card(
      child: ExpansionTile(
        leading: Icon(icon, color: items.isEmpty ? context.tc.success : color),
        title: Text(title, style: Theme.of(context).textTheme.titleMedium),
        subtitle: Text(l10n.healthCountItems(items.length)),
        children: [
          for (final item in items)
            ListTile(
              leading: ItemAvatar(title: item.title, size: 36),
              title: Text(item.title),
              subtitle: Text(item.login?.username ?? ''),
              trailing: const Icon(LucideIcons.chevronRight, size: 18),
              onTap: () => context.push('/vault/item/${item.id}'),
            ),
        ],
      ),
    );
  }
}
