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
  List<VaultItem>? _lastAnalyzedItems;
  Map<String, int>? _lastBreachMap;
  VaultHealthSummary? _cachedSummary;

  VaultHealthSummary _getSummary(
    List<VaultItem> items,
    Map<String, int> activeBreaches,
  ) {
    if (_cachedSummary != null &&
        identical(_lastAnalyzedItems, items) &&
        identical(_lastBreachMap, activeBreaches)) {
      return _cachedSummary!;
    }
    final computed = VaultHealthSummary.analyze(
      items,
      breachedCountsById: activeBreaches,
    );
    _lastAnalyzedItems = items;
    _lastBreachMap = activeBreaches;
    _cachedSummary = computed;
    return computed;
  }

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
    final activeBreaches =
        settings.breachCheckEnabled ? _breachedCounts : const <String, int>{};
    final summary = _getSummary(items, activeBreaches);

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
                icon: LucideIcons.shieldCheck,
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
                        Container(
                          padding: const EdgeInsets.all(TalachabiSpace.lg),
                          decoration: BoxDecoration(
                            color: c.surface,
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(
                              color: scoreColor.withValues(alpha: 0.35),
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: scoreColor.withValues(alpha: 0.12),
                                blurRadius: 24,
                                offset: const Offset(0, 6),
                              ),
                            ],
                          ),
                          child: Row(
                            children: [
                              RepaintBoundary(
                                child: SizedBox(
                                  width: 88,
                                  height: 88,
                                  child: TweenAnimationBuilder<double>(
                                    tween: Tween<double>(
                                      begin: 0,
                                      end: summary.score / 100.0,
                                    ),
                                    duration: MediaQuery.disableAnimationsOf(
                                      context,
                                    )
                                        ? Duration.zero
                                        : const Duration(milliseconds: 520),
                                    curve: Curves.easeOutCubic,
                                    builder: (context, animatedValue, _) {
                                      return Stack(
                                        alignment: Alignment.center,
                                        children: [
                                          SizedBox.expand(
                                            child: CircularProgressIndicator(
                                              value: animatedValue,
                                              strokeWidth: 8.5,
                                              backgroundColor: c.surface2,
                                              color: scoreColor,
                                              strokeCap: StrokeCap.round,
                                            ),
                                          ),
                                          Column(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Text(
                                                '${(animatedValue * 100).round()}',
                                                style: Theme.of(context)
                                                    .textTheme
                                                    .titleLarge
                                                    ?.copyWith(
                                                      color: scoreColor,
                                                      fontWeight:
                                                          FontWeight.w800,
                                                    ),
                                              ),
                                              Text(
                                                '/100',
                                                style: Theme.of(context)
                                                    .textTheme
                                                    .bodySmall
                                                    ?.copyWith(
                                                      fontSize: 10.5,
                                                      color: c.textMuted,
                                                    ),
                                              ),
                                            ],
                                          ),
                                        ],
                                      );
                                    },
                                  ),
                                ),
                              ),
                              const SizedBox(width: TalachabiSpace.lg),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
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
                        const SizedBox(height: TalachabiSpace.sm),
                        Row(
                          children: [
                            Expanded(
                              child: _HealthStatTile(
                                icon: LucideIcons.shieldAlert,
                                label: l10n.healthWeak,
                                count: summary.weakItems.length,
                                accent: summary.weakItems.isEmpty
                                    ? c.success
                                    : c.danger,
                              ),
                            ),
                            const SizedBox(width: TalachabiSpace.xs),
                            Expanded(
                              child: _HealthStatTile(
                                icon: LucideIcons.copy,
                                label: l10n.healthReused,
                                count: summary.reusedItems.length,
                                accent: summary.reusedItems.isEmpty
                                    ? c.success
                                    : c.warning,
                              ),
                            ),
                            const SizedBox(width: TalachabiSpace.xs),
                            Expanded(
                              child: _HealthStatTile(
                                icon: LucideIcons.clock,
                                label: l10n.healthOld,
                                count: summary.oldItems.length,
                                accent: summary.oldItems.isEmpty
                                    ? c.success
                                    : c.warning,
                              ),
                            ),
                            const SizedBox(width: TalachabiSpace.xs),
                            Expanded(
                              child: _HealthStatTile(
                                icon: LucideIcons.smartphone,
                                label: l10n.healthMissing2fa,
                                count: summary.missing2faItems.length,
                                accent: summary.missing2faItems.isEmpty
                                    ? c.success
                                    : c.accent,
                              ),
                            ),
                          ],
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

class _HealthStatTile extends StatelessWidget {
  const _HealthStatTile({
    required this.icon,
    required this.label,
    required this.count,
    required this.accent,
  });

  final IconData icon;
  final String label;
  final int count;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final c = context.tc;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: 6,
        vertical: TalachabiSpace.xs,
      ),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: count > 0 ? accent.withValues(alpha: 0.35) : c.border,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 15, color: accent),
              const SizedBox(width: 4),
              Text(
                '$count',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: count > 0 ? accent : c.text,
                    ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontSize: 10.5,
                  color: c.textMuted,
                ),
          ),
        ],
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
