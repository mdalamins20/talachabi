import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:vault_model/vault_model.dart';

import '../../../data/services/autofill_bridge_service.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../../state/app_providers.dart';
import '../../../state/autofill_controller.dart';
import '../../core/theme/talachabi_colors.dart';
import '../../core/theme/talachabi_typography.dart';
import '../../core/widgets/empty_state_view.dart';
import '../../core/widgets/item_avatar.dart';

/// Biometric-gated Android Autofill picker screen (Spec Phase 3).
/// Displays ONLY logins strictly matching the target web domain or Android app package.
class AutofillPickerScreen extends ConsumerStatefulWidget {
  const AutofillPickerScreen({super.key});

  @override
  ConsumerState<AutofillPickerScreen> createState() =>
      _AutofillPickerScreenState();
}

class _AutofillPickerScreenState extends ConsumerState<AutofillPickerScreen> {
  bool _filling = false;
  bool _autoFillAttempted = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _autoFillAttempted) return;
      _autoFillAttempted = true;
      final req = ref.read(autofillProvider).pendingRequest;
      if (req is! AutofillFillRequest) return;
      final recentlyAuthed = ref
          .read(vaultSessionProvider.notifier)
          .recentlyAuthenticatedForAutofill;
      if (!recentlyAuthed) return;
      final items = ref.read(vaultSessionProvider).credentialItems;
      final matches = AutofillMatcher.findMatches(items, req.target);
      // Google Password Manager experience: when user JUST unlocked specifically
      // for this fill request and there is 1 exact match, fill it immediately!
      if (matches.length == 1) {
        _onSelectItem(matches.first);
      }
    });
  }

  Future<void> _onSelectItem(VaultItem item) async {
    if (_filling) return;
    setState(() => _filling = true);
    final l10n = AppLocalizations.of(context);
    final recentlyAuthed = ref
        .read(vaultSessionProvider.notifier)
        .recentlyAuthenticatedForAutofill;
    try {
      final outcome = await ref
          .read(autofillProvider.notifier)
          .authenticateAndFill(
            item: item,
            biometricReason: l10n.autofillBiometricPrompt(item.title),
            skipRedundantBiometric: recentlyAuthed,
          );
      if (!mounted) return;
      switch (outcome) {
        case AutofillFillOutcome.filled:
          break;
        case AutofillFillOutcome.domainMismatchBlocked:
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(l10n.autofillMismatchBlocked)),
          );
          break;
        case AutofillFillOutcome.biometricRejected:
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(l10n.autofillBiometricFailed)),
          );
          break;
        case AutofillFillOutcome.cancelled:
          break;
      }
    } finally {
      if (mounted) setState(() => _filling = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.tc;
    final l10n = AppLocalizations.of(context);
    final autofillState = ref.watch(autofillProvider);
    final request = autofillState.pendingRequest;

    if (request is! AutofillFillRequest) {
      return Scaffold(
        appBar: AppBar(title: Text(l10n.autofillTitle)),
        body: EmptyStateView(
          icon: LucideIcons.shieldCheck,
          title: l10n.autofillTitle,
          body: l10n.autofillNoRequestBody,
          actionLabel: l10n.close,
          onAction: () => context.go('/vault'),
        ),
      );
    }

    final allItems = ref.watch(vaultSessionProvider).credentialItems;
    final matches = AutofillMatcher.findMatches(allItems, request.target);
    final targetDisplay = request.target.displayTarget;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.autofillTitle),
        leading: IconButton(
          key: const Key('autofill_cancel_button'),
          tooltip: l10n.cancel,
          icon: const Icon(LucideIcons.x),
          onPressed: () => ref.read(autofillProvider.notifier).cancelFill(),
        ),
      ),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                TalachabiSpace.md,
                TalachabiSpace.xs,
                TalachabiSpace.md,
                TalachabiSpace.sm,
              ),
              child: Container(
                padding: const EdgeInsets.all(TalachabiSpace.md),
                decoration: BoxDecoration(
                  color: c.surface,
                  borderRadius:
                      BorderRadius.circular(TalachabiSpace.radiusCard),
                  border: Border.all(color: c.border),
                ),
                child: Row(
                  children: [
                    Icon(
                      request.target.isBrowser
                          ? LucideIcons.globe
                          : LucideIcons.smartphone,
                      color: c.accent,
                      size: 20,
                    ),
                    const SizedBox(width: TalachabiSpace.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l10n.autofillTargetLabel,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          Text(
                            targetDisplay,
                            key: const Key('autofill_target_text'),
                            style: Theme.of(context).textTheme.titleMedium,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: matches.isEmpty
                  ? EmptyStateView(
                      icon: LucideIcons.shieldAlert,
                      title: l10n.autofillNoMatchTitle,
                      body: l10n.autofillNoMatchBody(targetDisplay),
                      actionLabel: l10n.autofillAddForTarget,
                      onAction: () {
                        ref
                            .read(autofillProvider.notifier)
                            .clearPendingRequest();
                        context.go(
                          '/vault/add',
                          extra: <String, String>{
                            'title': targetDisplay,
                            'url': request.target.canonicalUrl,
                          },
                        );
                      },
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.all(TalachabiSpace.md),
                      itemCount: matches.length,
                      separatorBuilder: (_, __) =>
                          const SizedBox(height: TalachabiSpace.xs),
                      itemBuilder: (context, index) {
                        final item = matches[index];
                        return Card(
                          child: InkWell(
                            key: Key('autofill_match_${item.id}'),
                            borderRadius: BorderRadius.circular(
                              TalachabiSpace.radiusCard,
                            ),
                            onTap: _filling ? null : () => _onSelectItem(item),
                            child: Padding(
                              padding: const EdgeInsets.all(TalachabiSpace.md),
                              child: Row(
                                children: [
                                  ItemAvatar(title: item.title),
                                  const SizedBox(width: TalachabiSpace.sm),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          item.title,
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleMedium,
                                        ),
                                        if ((item.login?.username ?? '')
                                            .isNotEmpty)
                                          Text(
                                            item.login!.username,
                                            style: Theme.of(context)
                                                .textTheme
                                                .bodyMedium,
                                          ),
                                      ],
                                    ),
                                  ),
                                  Icon(
                                    LucideIcons.fingerprint,
                                    color: c.primary,
                                    size: 20,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
