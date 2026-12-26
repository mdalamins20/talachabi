import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:vault_model/vault_model.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../../state/app_providers.dart';
import '../../../state/sync_controller.dart';
import '../../core/theme/talachabi_colors.dart';
import '../../core/theme/talachabi_typography.dart';
import '../../core/widgets/empty_state_view.dart';
import '../../core/widgets/item_avatar.dart';
import '../../core/widgets/sync_status_badge.dart';

enum _VaultFilter { all, logins, cards, notes, favorites }

/// Spec Section 7.6: Vault tab with search bar, filter chips, folder picker,
/// grouped rows (avatar, title, muted username, quick copy), and gold FAB.
class VaultListScreen extends ConsumerStatefulWidget {
  const VaultListScreen({super.key});

  @override
  ConsumerState<VaultListScreen> createState() => _VaultListScreenState();
}

class _VaultListScreenState extends ConsumerState<VaultListScreen> {
  final _searchController = TextEditingController();
  final _searchFocusNode = FocusNode();
  String _query = '';
  _VaultFilter _filter = _VaultFilter.all;
  String? _selectedFolderId;
  String? _recentlyCopiedId;
  Timer? _copiedResetTimer;

  @override
  void dispose() {
    _copiedResetTimer?.cancel();
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  String _primarySecretForQuickCopy(VaultItem item) {
    return switch (item.type) {
      VaultItemType.login => item.login?.password ?? '',
      VaultItemType.card => item.card?.number ?? '',
      VaultItemType.wifi => item.wifi?.password ?? '',
      VaultItemType.apiKey => item.apiKey?.key ?? '',
      VaultItemType.note => item.notes,
      VaultItemType.identity => item.identity?.nid?.isNotEmpty == true
          ? item.identity!.nid!
          : (item.identity?.phone ?? ''),
      VaultItemType.folder => '',
    };
  }

  Future<void> _quickCopyPassword(VaultItem item) async {
    final secret = _primarySecretForQuickCopy(item);
    if (secret.isEmpty) return;
    HapticFeedback.lightImpact();
    final l10n = AppLocalizations.of(context);
    final timeout = ref.read(settingsProvider).clipboardTimeoutSeconds;
    await ref.read(platformSecurityProvider).copySensitive(
          secret,
          clearAfterSeconds: timeout,
        );
    if (!mounted) return;
    _copiedResetTimer?.cancel();
    setState(() => _recentlyCopiedId = item.id);
    _copiedResetTimer = Timer(const Duration(milliseconds: 1600), () {
      if (mounted) setState(() => _recentlyCopiedId = null);
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(l10n.copiedSensitiveNotice(timeout))),
    );
  }

  IconData _typeIcon(VaultItemType type) {
    return switch (type) {
      VaultItemType.login => LucideIcons.keyRound,
      VaultItemType.card => LucideIcons.creditCard,
      VaultItemType.note => LucideIcons.fileText,
      VaultItemType.identity => LucideIcons.userCheck,
      VaultItemType.wifi => LucideIcons.wifi,
      VaultItemType.apiKey => LucideIcons.codeXml,
      VaultItemType.folder => LucideIcons.folder,
    };
  }

  int _countForFilter(List<VaultItem> source, _VaultFilter filter) {
    return switch (filter) {
      _VaultFilter.all => source.length,
      _VaultFilter.logins =>
        source.where((i) => i.type == VaultItemType.login).length,
      _VaultFilter.cards =>
        source.where((i) => i.type == VaultItemType.card).length,
      _VaultFilter.notes =>
        source.where((i) => i.type == VaultItemType.note).length,
      _VaultFilter.favorites => source.where((i) => i.favorite).length,
    };
  }

  Future<void> _showCreateFolderDialog() async {
    final created = await showDialog<String>(
      context: context,
      builder: (_) => const _CreateFolderDialog(),
    );

    if (created != null && created.isNotEmpty) {
      await ref.read(vaultSessionProvider.notifier).createFolder(created);
    }
  }

  List<VaultItem> _applyFilters(List<VaultItem> source) {
    final q = _query.trim().toLowerCase();
    return source.where((item) {
      if (_selectedFolderId != null && item.folderId != _selectedFolderId) {
        return false;
      }
      final matchesFilter = switch (_filter) {
        _VaultFilter.all => true,
        _VaultFilter.logins => item.type == VaultItemType.login,
        _VaultFilter.cards => item.type == VaultItemType.card,
        _VaultFilter.notes => item.type == VaultItemType.note,
        _VaultFilter.favorites => item.favorite,
      };
      if (!matchesFilter) return false;
      if (q.isEmpty) return true;

      final inTitle = item.title.toLowerCase().contains(q);
      final inUser =
          (item.login?.username ?? '').toLowerCase().contains(q);
      final inUrl = (item.login?.urls ?? const <String>[])
          .any((u) => u.toLowerCase().contains(q));
      final inTags = item.tags.any((t) => t.toLowerCase().contains(q));
      final inCard = (item.card?.brand ?? '').toLowerCase().contains(q) ||
          (item.card?.holder ?? '').toLowerCase().contains(q);
      final inWifi = (item.wifi?.ssid ?? '').toLowerCase().contains(q);
      final inIdentity =
          (item.identity?.name ?? '').toLowerCase().contains(q);
      final inApi = (item.apiKey?.service ?? '').toLowerCase().contains(q);
      return inTitle ||
          inUser ||
          inUrl ||
          inTags ||
          inCard ||
          inWifi ||
          inIdentity ||
          inApi;
    }).toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(vaultSearchFocusTriggerProvider, (_, __) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchFocusNode.requestFocus();
      });
    });
    final c = context.tc;
    final l10n = AppLocalizations.of(context);
    final session = ref.watch(vaultSessionProvider);
    final syncStatus = ref.watch(syncStatusProvider);
    final allItems = session.credentialItems;
    final folders = session.folders;
    final filtered = _applyFilters(allItems);

    final filterDefs = [
      (_VaultFilter.all, l10n.filterAll),
      (_VaultFilter.logins, l10n.filterLogins),
      (_VaultFilter.cards, l10n.filterCards),
      (_VaultFilter.notes, l10n.filterNotes),
      (_VaultFilter.favorites, l10n.filterFavorites),
    ];

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.navVault),
        actions: [
          if (syncStatus.isSignedIn)
            SyncStatusBadge(
              status: syncStatus,
              compact: true,
              onTap: () => ref.read(syncStatusProvider.notifier).syncNow(),
            ),
          IconButton(
            tooltip: l10n.addFolder,
            icon: const Icon(LucideIcons.folderPlus),
            onPressed: _showCreateFolderDialog,
          ),
          IconButton(
            key: const Key('lock_vault_button'),
            tooltip: l10n.lockNow,
            icon: const Icon(LucideIcons.lock),
            onPressed: () => ref.read(vaultSessionProvider.notifier).lock(),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        key: const Key('add_item_fab'),
        tooltip: l10n.addItem,
        onPressed: () => context.push('/vault/add'),
        child: const Icon(LucideIcons.plus),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                TalachabiSpace.md,
                TalachabiSpace.xs,
                TalachabiSpace.md,
                TalachabiSpace.sm,
              ),
              child: TextField(
                key: const Key('vault_search_field'),
                controller: _searchController,
                focusNode: _searchFocusNode,
                onChanged: (v) => setState(() => _query = v),
                decoration: InputDecoration(
                  hintText: l10n.searchVaultHint,
                  prefixIcon: const Icon(LucideIcons.search, size: 20),
                  suffixIcon: _query.isNotEmpty
                      ? IconButton(
                          icon: const Icon(LucideIcons.x, size: 18),
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _query = '');
                          },
                        )
                      : null,
                ),
              ),
            ),
            SizedBox(
              height: 44,
              child: ListView.separated(
                padding:
                    const EdgeInsets.symmetric(horizontal: TalachabiSpace.md),
                scrollDirection: Axis.horizontal,
                itemCount: filterDefs.length,
                separatorBuilder: (_, __) =>
                    const SizedBox(width: TalachabiSpace.xs),
                itemBuilder: (context, index) {
                  final (value, label) = filterDefs[index];
                  final selected = _filter == value;
                  final count = _countForFilter(allItems, value);
                  return ChoiceChip(
                    showCheckmark: false,
                    label: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(label),
                        if (allItems.isNotEmpty) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: selected
                                  ? c.primary.withValues(alpha: 0.22)
                                  : c.surface,
                              borderRadius: BorderRadius.circular(
                                TalachabiSpace.radiusPill,
                              ),
                            ),
                            child: Text(
                              '$count',
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: selected ? c.primary : c.textMuted,
                                  ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    selected: selected,
                    onSelected: (_) {
                      HapticFeedback.selectionClick();
                      setState(() => _filter = value);
                    },
                  );
                },
              ),
            ),
            if (folders.isNotEmpty) ...[
              const SizedBox(height: TalachabiSpace.xs),
              SizedBox(
                height: 40,
                child: ListView(
                  padding:
                      const EdgeInsets.symmetric(horizontal: TalachabiSpace.md),
                  scrollDirection: Axis.horizontal,
                  children: [
                    FilterChip(
                      label: Text(l10n.allFolders),
                      selected: _selectedFolderId == null,
                      onSelected: (_) =>
                          setState(() => _selectedFolderId = null),
                    ),
                    const SizedBox(width: TalachabiSpace.xs),
                    for (final folder in folders) ...[
                      FilterChip(
                        avatar: const Icon(LucideIcons.folder, size: 15),
                        label: Text(folder.title),
                        selected: _selectedFolderId == folder.id,
                        onSelected: (_) => setState(() {
                          _selectedFolderId =
                              _selectedFolderId == folder.id ? null : folder.id;
                        }),
                      ),
                      const SizedBox(width: TalachabiSpace.xs),
                    ],
                  ],
                ),
              ),
            ],
            const SizedBox(height: TalachabiSpace.xs),
            Expanded(
              child: allItems.isEmpty
                  ? EmptyStateView(
                      icon: LucideIcons.keyRound,
                      title: l10n.emptyVaultTitle,
                      body: l10n.emptyVaultBody,
                      actionLabel: l10n.addItem,
                      onAction: () => context.push('/vault/add'),
                    )
                  : filtered.isEmpty
                      ? EmptyStateView(
                          icon: LucideIcons.searchX,
                          title: l10n.emptySearchTitle,
                          body: l10n.emptySearchBody,
                          actionLabel: l10n.clearFilters,
                          onAction: () {
                            _searchController.clear();
                            setState(() {
                              _query = '';
                              _filter = _VaultFilter.all;
                              _selectedFolderId = null;
                            });
                          },
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(
                            TalachabiSpace.md,
                            TalachabiSpace.xs,
                            TalachabiSpace.md,
                            96,
                          ),
                          itemCount: filtered.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(height: TalachabiSpace.xs),
                          itemBuilder: (context, index) {
                            final item = filtered[index];
                            final subtitle = switch (item.type) {
                              VaultItemType.login => item.login?.username ?? '',
                              VaultItemType.card => item.card?.brand.isNotEmpty == true
                                  ? '${item.card!.brand} • ${item.card!.holder}'
                                  : item.card?.holder ?? '',
                              VaultItemType.identity => item.identity?.name ?? '',
                              VaultItemType.wifi => item.wifi?.ssid ?? '',
                              VaultItemType.apiKey => item.apiKey?.service ?? '',
                              VaultItemType.note => item.notes.split('\n').first,
                              VaultItemType.folder => '',
                            };
                            final isCopied = _recentlyCopiedId == item.id;
                            return Card(
                              child: InkWell(
                                borderRadius: BorderRadius.circular(
                                  TalachabiSpace.radiusCard,
                                ),
                                onTap: () =>
                                    context.push('/vault/item/${item.id}'),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: TalachabiSpace.md,
                                    vertical: TalachabiSpace.sm,
                                  ),
                                  child: Row(
                                    children: [
                                      Stack(
                                        clipBehavior: Clip.none,
                                        children: [
                                          Hero(
                                            tag: 'vault_avatar_${item.id}',
                                            child: ItemAvatar(title: item.title),
                                          ),
                                          Positioned(
                                            right: -3,
                                            bottom: -3,
                                            child: Container(
                                              width: 18,
                                              height: 18,
                                              decoration: BoxDecoration(
                                                color: c.surface,
                                                shape: BoxShape.circle,
                                                border: Border.all(
                                                  color: c.border,
                                                  width: 1,
                                                ),
                                              ),
                                              child: Icon(
                                                _typeIcon(item.type),
                                                size: 10,
                                                color: c.accent,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(width: TalachabiSpace.sm),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Flexible(
                                                  child: Text(
                                                    item.title,
                                                    style: Theme.of(context)
                                                        .textTheme
                                                        .titleMedium,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                ),
                                                if (item.favorite) ...[
                                                  const SizedBox(width: 6),
                                                  Icon(
                                                    LucideIcons.star,
                                                    size: 14,
                                                    color: c.primary,
                                                  ),
                                                ],
                                              ],
                                            ),
                                            if (subtitle.isNotEmpty)
                                              Text(
                                                subtitle,
                                                style: Theme.of(context)
                                                    .textTheme
                                                    .bodyMedium,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                          ],
                                        ),
                                      ),
                                      if (_primarySecretForQuickCopy(item)
                                          .isNotEmpty)
                                        Semantics(
                                          label: l10n
                                              .quickCopySemantics(item.title),
                                          button: true,
                                          child: IconButton(
                                            tooltip: l10n.copy,
                                            icon: AnimatedSwitcher(
                                              duration: const Duration(
                                                milliseconds: 180,
                                              ),
                                              transitionBuilder: (child, anim) =>
                                                  ScaleTransition(
                                                scale: anim,
                                                child: child,
                                              ),
                                              child: isCopied
                                                  ? Icon(
                                                      LucideIcons.check,
                                                      key: const ValueKey(
                                                        'copied',
                                                      ),
                                                      size: 20,
                                                      color: c.success,
                                                    )
                                                  : Icon(
                                                      LucideIcons.copy,
                                                      key: const ValueKey(
                                                        'copy',
                                                      ),
                                                      size: 20,
                                                      color: c.textMuted,
                                                    ),
                                            ),
                                            onPressed: () =>
                                                _quickCopyPassword(item),
                                          ),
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

class _CreateFolderDialog extends StatefulWidget {
  const _CreateFolderDialog();

  @override
  State<_CreateFolderDialog> createState() => _CreateFolderDialogState();
}

class _CreateFolderDialogState extends State<_CreateFolderDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(l10n.addFolder),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(hintText: l10n.folderNameHint),
        onSubmitted: (v) {
          final name = v.trim();
          if (name.isNotEmpty) Navigator.of(context).pop(name);
        },
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: () {
            final name = _controller.text.trim();
            if (name.isNotEmpty) {
              Navigator.of(context).pop(name);
            }
          },
          child: Text(l10n.save),
        ),
      ],
    );
  }
}
