import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:vault_model/vault_model.dart';

import '../../../domain/models/password_strength.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../../state/app_providers.dart';
import '../../core/theme/talachabi_colors.dart';
import '../../core/theme/talachabi_typography.dart';
import '../../core/widgets/item_avatar.dart';
import '../../core/widgets/strength_meter_bar.dart';
import '../../core/widgets/totp_code_card.dart';

/// Spec Section 7.7: Supports all 6 item types, masked secrets with 15s auto-hide,
/// live TOTP code with countdown ring in `accent`, strength badge, passkey badge,
/// password history, edit, and delete confirm dialog.
class ItemDetailScreen extends ConsumerStatefulWidget {
  const ItemDetailScreen({super.key, required this.itemId});

  final String itemId;

  @override
  ConsumerState<ItemDetailScreen> createState() => _ItemDetailScreenState();
}

class _ItemDetailScreenState extends ConsumerState<ItemDetailScreen> {
  bool _secretRevealed = false;
  Timer? _autoHideTimer;

  @override
  void dispose() {
    _autoHideTimer?.cancel();
    super.dispose();
  }

  void _toggleReveal() {
    _autoHideTimer?.cancel();
    final next = !_secretRevealed;
    setState(() => _secretRevealed = next);
    if (next) {
      _autoHideTimer = Timer(const Duration(seconds: 15), () {
        if (mounted) {
          setState(() => _secretRevealed = false);
        }
      });
    }
  }

  Future<void> _copyField(String value, {required bool sensitive}) async {
    if (value.isEmpty) return;
    final l10n = AppLocalizations.of(context);
    final timeout = sensitive
        ? ref.read(settingsProvider).clipboardTimeoutSeconds
        : 0;
    await ref.read(platformSecurityProvider).copySensitive(
          value,
          clearAfterSeconds: timeout,
        );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          sensitive ? l10n.copiedSensitiveNotice(timeout) : l10n.copied,
        ),
      ),
    );
  }

  Future<void> _confirmDelete(VaultItem item) async {
    final l10n = AppLocalizations.of(context);
    final c = context.tc;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: Text(l10n.deleteItemTitle),
        content: Text(l10n.deleteItemMessage(item.title)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: c.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: Text(l10n.delete),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      await ref.read(vaultSessionProvider.notifier).deleteItem(item.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.itemDeleted)),
      );
      context.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.tc;
    final l10n = AppLocalizations.of(context);
    final session = ref.watch(vaultSessionProvider);
    final item = session.items.cast<VaultItem?>().firstWhere(
          (i) => i?.id == widget.itemId,
          orElse: () => null,
        );

    if (item == null) {
      return Scaffold(
        appBar: AppBar(title: Text(l10n.itemDetailTitle)),
        body: Center(child: Text(l10n.emptySearchTitle)),
      );
    }

    final folderName = item.folderId == null
        ? null
        : session.folders
            .cast<VaultItem?>()
            .firstWhere((f) => f?.id == item.folderId, orElse: () => null)
            ?.title;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.itemDetailTitle),
        actions: [
          IconButton(
            tooltip: l10n.favoriteLabel,
            icon: Icon(
              LucideIcons.star,
              color: item.favorite ? c.primary : c.textMuted,
            ),
            onPressed: () =>
                ref.read(vaultSessionProvider.notifier).toggleFavorite(item),
          ),
          IconButton(
            key: const Key('detail_edit_button'),
            tooltip: l10n.edit,
            icon: const Icon(LucideIcons.pencil),
            onPressed: () => context.push('/vault/edit/${item.id}'),
          ),
          IconButton(
            key: const Key('detail_delete_button'),
            tooltip: l10n.delete,
            icon: Icon(LucideIcons.trash2, color: c.danger),
            onPressed: () => _confirmDelete(item),
          ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(TalachabiSpace.md),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 540),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Hero(
                        tag: 'vault_avatar_${item.id}',
                        child: ItemAvatar(title: item.title, size: 54),
                      ),
                      const SizedBox(width: TalachabiSpace.md),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.title,
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            if (folderName != null)
                              Text(
                                folderName,
                                style: Theme.of(context).textTheme.bodyMedium,
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: TalachabiSpace.lg),
                  ..._buildTypeBody(context, c, l10n, item),
                  if (item.customFields.isNotEmpty) ...[
                    for (var idx = 0; idx < item.customFields.length; idx++) ...[
                      if (item.customFields[idx].hidden)
                        _buildSecretCard(
                          context,
                          c,
                          l10n,
                          label: item.customFields[idx].label.isEmpty
                              ? l10n.customFieldsLabel
                              : item.customFields[idx].label,
                          secret: item.customFields[idx].value,
                          isPrimarySecret: false,
                          keyPrefix: 'detail_custom_secret_$idx',
                        )
                      else
                        _FieldCard(
                          label: item.customFields[idx].label.isEmpty
                              ? l10n.customFieldsLabel
                              : item.customFields[idx].label,
                          value: item.customFields[idx].value,
                          trailing: IconButton(
                            tooltip: l10n.copy,
                            icon: const Icon(LucideIcons.copy, size: 20),
                            onPressed: () => _copyField(
                              item.customFields[idx].value,
                              sensitive: false,
                            ),
                          ),
                        ),
                      const SizedBox(height: TalachabiSpace.sm),
                    ],
                  ],
                  if (item.tags.isNotEmpty) ...[
                    Wrap(
                      spacing: TalachabiSpace.xs,
                      runSpacing: TalachabiSpace.xs,
                      children: [
                        for (final tag in item.tags)
                          Chip(
                            avatar: const Icon(LucideIcons.tag, size: 14),
                            label: Text(tag),
                          ),
                      ],
                    ),
                    const SizedBox(height: TalachabiSpace.sm),
                  ],
                  if (item.notes.isNotEmpty) ...[
                    _FieldCard(
                      label: l10n.notesLabel,
                      value: item.notes,
                      trailing: IconButton(
                        tooltip: l10n.copy,
                        icon: const Icon(LucideIcons.copy, size: 20),
                        onPressed: () =>
                            _copyField(item.notes, sensitive: true),
                      ),
                    ),
                    const SizedBox(height: TalachabiSpace.sm),
                  ],
                  if (item.passwordHistory.isNotEmpty) ...[
                    Card(
                      child: ExpansionTile(
                        title: Text(
                          '${l10n.passwordHistoryTitle} (${item.passwordHistory.length})',
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                        children: [
                          for (final entry in item.passwordHistory.reversed)
                            ListTile(
                              title: Text(
                                '••••••••••••',
                                style: TalachabiTypography.passwordMono(
                                  c,
                                  fontSize: 15,
                                ),
                              ),
                              subtitle: Text(
                                DateTime.fromMillisecondsSinceEpoch(
                                  entry.changedAt * 1000,
                                  isUtc: true,
                                ).toLocal().toString().substring(0, 16),
                              ),
                              trailing: IconButton(
                                tooltip: l10n.copyPassword,
                                icon: const Icon(LucideIcons.copy, size: 18),
                                onPressed: () => _copyField(
                                  entry.password,
                                  sensitive: true,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildTypeBody(
    BuildContext context,
    TalachabiColors c,
    AppLocalizations l10n,
    VaultItem item,
  ) {
    switch (item.type) {
      case VaultItemType.login:
        final login = item.login;
        final password = login?.password ?? '';
        final totp = login?.totpSecret ?? '';
        final strength = PasswordStrengthEvaluator.evaluate(
          password,
          userInputs: [item.title, login?.username ?? ''],
        );
        return [
          if ((login?.username ?? '').isNotEmpty) ...[
            _FieldCard(
              label: l10n.usernameLabel,
              value: login!.username,
              trailing: IconButton(
                tooltip: l10n.copyUsername,
                icon: const Icon(LucideIcons.copy, size: 20),
                onPressed: () => _copyField(login.username, sensitive: false),
              ),
            ),
            const SizedBox(height: TalachabiSpace.sm),
          ],
          if (password.isNotEmpty) ...[
            _buildSecretCard(
              context,
              c,
              l10n,
              label: l10n.passwordLabel,
              secret: password,
              strength: strength,
            ),
            const SizedBox(height: TalachabiSpace.sm),
          ],
          if (totp.isNotEmpty) ...[
            TotpCodeCard(
              secretOrUri: totp,
              onCopyCode: (code) => _copyField(code, sensitive: true),
            ),
            const SizedBox(height: TalachabiSpace.sm),
          ],
          if (login?.passkey != null) ...[
            Card(
              child: ListTile(
                leading: Icon(LucideIcons.keyRound, color: c.accent),
                title: Text(l10n.passkeySavedLabel(login!.passkey!.rpId)),
                subtitle: Text(login.passkey!.userName),
              ),
            ),
            const SizedBox(height: TalachabiSpace.sm),
          ],
          for (final url in login?.urls ?? const <String>[]) ...[
            _FieldCard(
              label: l10n.websiteLabel,
              value: url,
              trailing: IconButton(
                tooltip: l10n.copyUrl,
                icon: const Icon(LucideIcons.copy, size: 20),
                onPressed: () => _copyField(url, sensitive: false),
              ),
            ),
            const SizedBox(height: TalachabiSpace.sm),
          ],
        ];

      case VaultItemType.card:
        final card = item.card;
        if (card == null) return const [];
        return [
          if (card.brand.isNotEmpty) ...[
            _FieldCard(label: l10n.cardBrandLabel, value: card.brand),
            const SizedBox(height: TalachabiSpace.sm),
          ],
          if (card.holder.isNotEmpty) ...[
            _FieldCard(label: l10n.cardHolderLabel, value: card.holder),
            const SizedBox(height: TalachabiSpace.sm),
          ],
          if (card.number.isNotEmpty) ...[
            _buildSecretCard(
              context,
              c,
              l10n,
              label: l10n.cardNumberLabel,
              secret: card.number,
            ),
            const SizedBox(height: TalachabiSpace.sm),
          ],
          if (card.expiry.isNotEmpty) ...[
            _FieldCard(label: l10n.cardExpiryLabel, value: card.expiry),
            const SizedBox(height: TalachabiSpace.sm),
          ],
          if (card.cvv.isNotEmpty) ...[
            _FieldCard(
              label: l10n.cardCvvLabel,
              value: _secretRevealed ? card.cvv : '•••',
              trailing: IconButton(
                tooltip: l10n.copy,
                icon: const Icon(LucideIcons.copy, size: 20),
                onPressed: () => _copyField(card.cvv, sensitive: true),
              ),
            ),
            const SizedBox(height: TalachabiSpace.sm),
          ],
        ];

      case VaultItemType.identity:
        final ident = item.identity;
        if (ident == null) return const [];
        return [
          if (ident.name.isNotEmpty) ...[
            _FieldCard(
              label: l10n.identityNameLabel,
              value: ident.name,
              trailing: IconButton(
                icon: const Icon(LucideIcons.copy, size: 20),
                onPressed: () => _copyField(ident.name, sensitive: false),
              ),
            ),
            const SizedBox(height: TalachabiSpace.sm),
          ],
          if (ident.phone.isNotEmpty) ...[
            _FieldCard(
              label: l10n.identityPhoneLabel,
              value: ident.phone,
              trailing: IconButton(
                icon: const Icon(LucideIcons.copy, size: 20),
                onPressed: () => _copyField(ident.phone, sensitive: false),
              ),
            ),
            const SizedBox(height: TalachabiSpace.sm),
          ],
          if (ident.address.isNotEmpty) ...[
            _FieldCard(label: l10n.identityAddressLabel, value: ident.address),
            const SizedBox(height: TalachabiSpace.sm),
          ],
          if ((ident.nid ?? '').isNotEmpty) ...[
            _buildSecretCard(
              context,
              c,
              l10n,
              label: l10n.identityNidLabel,
              secret: ident.nid!,
            ),
            const SizedBox(height: TalachabiSpace.sm),
          ],
        ];

      case VaultItemType.wifi:
        final wifi = item.wifi;
        if (wifi == null) return const [];
        return [
          if (wifi.ssid.isNotEmpty) ...[
            _FieldCard(
              label: l10n.wifiSsidLabel,
              value: wifi.ssid,
              trailing: IconButton(
                icon: const Icon(LucideIcons.copy, size: 20),
                onPressed: () => _copyField(wifi.ssid, sensitive: false),
              ),
            ),
            const SizedBox(height: TalachabiSpace.sm),
          ],
          if (wifi.password.isNotEmpty) ...[
            _buildSecretCard(
              context,
              c,
              l10n,
              label: l10n.passwordLabel,
              secret: wifi.password,
            ),
            const SizedBox(height: TalachabiSpace.sm),
          ],
          _FieldCard(label: l10n.wifiSecurityLabel, value: wifi.security),
          const SizedBox(height: TalachabiSpace.sm),
        ];

      case VaultItemType.apiKey:
        final api = item.apiKey;
        if (api == null) return const [];
        return [
          if (api.service.isNotEmpty) ...[
            _FieldCard(label: l10n.apiKeyServiceLabel, value: api.service),
            const SizedBox(height: TalachabiSpace.sm),
          ],
          if (api.name.isNotEmpty) ...[
            _FieldCard(label: l10n.apiKeyNameLabel, value: api.name),
            const SizedBox(height: TalachabiSpace.sm),
          ],
          if (api.key.isNotEmpty) ...[
            _buildSecretCard(
              context,
              c,
              l10n,
              label: l10n.apiKeySecretLabel,
              secret: api.key,
            ),
            const SizedBox(height: TalachabiSpace.sm),
          ],
        ];

      case VaultItemType.note:
      case VaultItemType.folder:
        return const [];
    }
  }

  Widget _buildSecretCard(
    BuildContext context,
    TalachabiColors c,
    AppLocalizations l10n, {
    required String label,
    required String secret,
    PasswordStrengthResult? strength,
    bool isPrimarySecret = true,
    String keyPrefix = 'detail',
  }) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(TalachabiSpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(label, style: Theme.of(context).textTheme.bodySmall),
                if (_secretRevealed)
                  Text(
                    l10n.passwordAutoHideHint,
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: c.accent),
                  ),
              ],
            ),
            const SizedBox(height: TalachabiSpace.xxs),
            Row(
              children: [
                Expanded(
                  child: Text(
                    _secretRevealed
                        ? secret
                        : '•' * secret.length.clamp(8, 20),
                    key: isPrimarySecret
                        ? const Key('detail_password_text')
                        : Key('${keyPrefix}_text'),
                    style: TalachabiTypography.passwordMono(c),
                  ),
                ),
                IconButton(
                  key: isPrimarySecret
                      ? const Key('detail_reveal_button')
                      : Key('${keyPrefix}_reveal'),
                  tooltip: _secretRevealed
                      ? l10n.hidePassword
                      : l10n.revealPassword,
                  icon: Icon(
                    _secretRevealed ? LucideIcons.eyeOff : LucideIcons.eye,
                    size: 20,
                  ),
                  onPressed: _toggleReveal,
                ),
                IconButton(
                  key: isPrimarySecret
                      ? const Key('detail_copy_password_button')
                      : Key('${keyPrefix}_copy'),
                  tooltip: l10n.copyPassword,
                  icon: const Icon(LucideIcons.copy, size: 20),
                  onPressed: () => _copyField(secret, sensitive: true),
                ),
              ],
            ),
            if (strength != null) ...[
              const SizedBox(height: TalachabiSpace.sm),
              StrengthMeterBar(result: strength, showDetails: false),
            ],
          ],
        ),
      ),
    );
  }
}

class _FieldCard extends StatelessWidget {
  const _FieldCard({
    required this.label,
    required this.value,
    this.trailing,
  });

  final String label;
  final String value;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(TalachabiSpace.md),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: Theme.of(context).textTheme.bodySmall),
                  const SizedBox(height: TalachabiSpace.xxs),
                  SelectableText(
                    value,
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                ],
              ),
            ),
            if (trailing != null) trailing!,
          ],
        ),
      ),
    );
  }
}
