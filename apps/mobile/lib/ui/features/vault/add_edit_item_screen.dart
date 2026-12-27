import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:vault_model/vault_model.dart';

import '../../../data/services/autofill_bridge_service.dart';
import '../../../domain/models/password_strength.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../../state/app_providers.dart';
import '../../../state/autofill_controller.dart';
import '../../core/theme/talachabi_colors.dart';
import '../../core/theme/talachabi_typography.dart';
import '../../core/widgets/strength_meter_bar.dart';
import '../generator/generator_screen.dart';

/// Spec Section 7.8: Add/Edit item supporting all 6 item types (Login with TOTP,
/// Card, Secure Note, Identity, Wi-Fi, API Key), inline generator sheet, live strength
/// badge, and folder picker.
class AddEditItemScreen extends ConsumerStatefulWidget {
  const AddEditItemScreen({
    super.key,
    this.editItemId,
    this.prefill,
  });

  final String? editItemId;
  final Map<String, String>? prefill;

  @override
  ConsumerState<AddEditItemScreen> createState() => _AddEditItemScreenState();
}

class _AddEditItemScreenState extends ConsumerState<AddEditItemScreen> {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _notesController = TextEditingController();
  final _tagsController = TextEditingController();
  final List<_EditableCustomField> _customFields = [];

  // Login fields
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  final _urlController = TextEditingController();
  final _totpController = TextEditingController();

  // Card fields
  final _cardHolderController = TextEditingController();
  final _cardNumberController = TextEditingController();
  final _cardExpiryController = TextEditingController();
  final _cardCvvController = TextEditingController();
  final _cardBrandController = TextEditingController();

  // Identity fields
  final _identNameController = TextEditingController();
  final _identPhoneController = TextEditingController();
  final _identAddressController = TextEditingController();
  final _identNidController = TextEditingController();

  // Wi-Fi fields
  final _wifiSsidController = TextEditingController();
  final _wifiPasswordController = TextEditingController();
  final _wifiSecurityController = TextEditingController(text: 'WPA2/WPA3');

  // API Key fields
  final _apiNameController = TextEditingController();
  final _apiServiceController = TextEditingController();
  final _apiKeyController = TextEditingController();

  VaultItemType _itemType = VaultItemType.login;
  bool _obscurePassword = true;
  bool _favorite = false;
  bool _saving = false;
  String? _selectedFolderId;
  VaultItem? _existing;
  bool _fromAutofillSave = false;
  PasswordStrengthResult _strength = PasswordStrengthResult.empty;

  static const List<VaultItemType> _editableTypes = [
    VaultItemType.login,
    VaultItemType.card,
    VaultItemType.note,
    VaultItemType.identity,
    VaultItemType.wifi,
    VaultItemType.apiKey,
  ];

  @override
  void initState() {
    super.initState();
    if (widget.editItemId != null) {
      final session = ref.read(vaultSessionProvider);
      final match = session.items.cast<VaultItem?>().firstWhere(
            (i) => i?.id == widget.editItemId,
            orElse: () => null,
          );
      if (match != null) {
        _existing = match;
        _itemType = match.type;
        _titleController.text = match.title;
        _notesController.text = match.notes;
        _tagsController.text = match.tags.join(', ');
        for (final cf in match.customFields) {
          _customFields.add(
            _EditableCustomField(
              label: cf.label,
              value: cf.value,
              hidden: cf.hidden,
            ),
          );
        }
        _favorite = match.favorite;
        _selectedFolderId = match.folderId;

        if (match.login != null) {
          _usernameController.text = match.login!.username;
          _passwordController.text = match.login!.password;
          _urlController.text = match.login!.urls.isNotEmpty
              ? match.login!.urls.first
              : '';
          _totpController.text = match.login!.totpSecret ?? '';
          _strength =
              PasswordStrengthEvaluator.evaluate(_passwordController.text);
        }
        if (match.card != null) {
          _cardHolderController.text = match.card!.holder;
          _cardNumberController.text = match.card!.number;
          _cardExpiryController.text = match.card!.expiry;
          _cardCvvController.text = match.card!.cvv;
          _cardBrandController.text = match.card!.brand;
        }
        if (match.identity != null) {
          _identNameController.text = match.identity!.name;
          _identPhoneController.text = match.identity!.phone;
          _identAddressController.text = match.identity!.address;
          _identNidController.text = match.identity!.nid ?? '';
        }
        if (match.wifi != null) {
          _wifiSsidController.text = match.wifi!.ssid;
          _wifiPasswordController.text = match.wifi!.password;
          _wifiSecurityController.text = match.wifi!.security;
        }
        if (match.apiKey != null) {
          _apiNameController.text = match.apiKey!.name;
          _apiServiceController.text = match.apiKey!.service;
          _apiKeyController.text = match.apiKey!.key;
        }
      }
    } else {
      final pending = ref.read(autofillProvider).pendingRequest;
      if (pending is AutofillSaveRequest) {
        _fromAutofillSave = true;
        _itemType = VaultItemType.login;
        _titleController.text = pending.target.displayTarget;
        _usernameController.text = pending.username;
        _passwordController.text = pending.password;
        _urlController.text = pending.target.canonicalUrl;
        _strength = PasswordStrengthEvaluator.evaluate(pending.password);
      } else if (widget.prefill != null) {
        _titleController.text = widget.prefill!['title'] ?? '';
        _urlController.text = widget.prefill!['url'] ?? '';
      }
    }
  }

  @override
  void dispose() {
    for (final ctrl in [
      _titleController,
      _notesController,
      _tagsController,
      _usernameController,
      _passwordController,
      _urlController,
      _totpController,
      _cardHolderController,
      _cardNumberController,
      _cardExpiryController,
      _cardCvvController,
      _cardBrandController,
      _identNameController,
      _identPhoneController,
      _identAddressController,
      _identNidController,
      _wifiSsidController,
      _wifiPasswordController,
      _wifiSecurityController,
      _apiNameController,
      _apiServiceController,
      _apiKeyController,
    ]) {
      ctrl.clear();
      ctrl.dispose();
    }
    for (final cf in _customFields) {
      cf.dispose();
    }
    super.dispose();
  }

  Future<void> _openInlineGenerator(TextEditingController target) async {
    final generated = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetCtx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.82,
        maxChildSize: 0.94,
        builder: (context, scrollController) => SingleChildScrollView(
          controller: scrollController,
          padding: const EdgeInsets.all(TalachabiSpace.md),
          child: Column(
            children: [
              Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: TalachabiSpace.md),
                decoration: BoxDecoration(
                  color: context.tc.border,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              GeneratorPanel(
                onUsePassword: (pw) => Navigator.of(sheetCtx).pop(pw),
              ),
            ],
          ),
        ),
      ),
    );

    if (generated != null && generated.isNotEmpty && mounted) {
      setState(() {
        target.text = generated;
        _obscurePassword = false;
        if (target == _passwordController) {
          _strength = PasswordStrengthEvaluator.evaluate(generated);
        }
      });
    }
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() => _saving = true);

    try {
      final nowSec = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;

      LoginData? loginData;
      CardData? cardData;
      IdentityData? identityData;
      WifiData? wifiData;
      ApiKeyData? apiKeyData;

      final history = List<PasswordHistoryEntry>.from(
        _existing?.passwordHistory ?? const <PasswordHistoryEntry>[],
      );

      switch (_itemType) {
        case VaultItemType.login:
          final urlText = _urlController.text.trim();
          final existingExtraUrls = (_existing?.login?.urls ?? const <String>[])
              .skip(1)
              .where((u) => u.trim().isNotEmpty && u.trim() != urlText);
          final urls = <String>[
            if (urlText.isNotEmpty) urlText,
            ...existingExtraUrls,
          ];
          final newPassword = _passwordController.text;
          final oldPassword = _existing?.login?.password ?? '';
          if (_existing != null &&
              oldPassword.isNotEmpty &&
              oldPassword != newPassword) {
            history.add(
              PasswordHistoryEntry(password: oldPassword, changedAt: nowSec),
            );
          }
          final totpTrimmed = _totpController.text.trim();
          loginData = (_existing?.login ?? const LoginData()).copyWith(
            username: _usernameController.text.trim(),
            password: newPassword,
            urls: urls,
            totpSecret: totpTrimmed.isEmpty ? null : totpTrimmed,
          );
          break;
        case VaultItemType.card:
          cardData = CardData(
            holder: _cardHolderController.text.trim(),
            number: _cardNumberController.text.trim(),
            expiry: _cardExpiryController.text.trim(),
            cvv: _cardCvvController.text.trim(),
            brand: _cardBrandController.text.trim(),
          );
          break;
        case VaultItemType.identity:
          final nid = _identNidController.text.trim();
          identityData = IdentityData(
            name: _identNameController.text.trim(),
            phone: _identPhoneController.text.trim(),
            address: _identAddressController.text.trim(),
            nid: nid.isEmpty ? null : nid,
          );
          break;
        case VaultItemType.wifi:
          wifiData = WifiData(
            ssid: _wifiSsidController.text.trim(),
            password: _wifiPasswordController.text,
            security: _wifiSecurityController.text.trim().isEmpty
                ? 'WPA2/WPA3'
                : _wifiSecurityController.text.trim(),
          );
          break;
        case VaultItemType.apiKey:
          apiKeyData = ApiKeyData(
            name: _apiNameController.text.trim(),
            service: _apiServiceController.text.trim(),
            key: _apiKeyController.text.trim(),
          );
          break;
        case VaultItemType.note:
        case VaultItemType.folder:
          break;
      }

      final parsedTags = _tagsController.text
          .split(',')
          .map((t) => t.trim())
          .where((t) => t.isNotEmpty)
          .toSet()
          .toList(growable: false);

      final parsedCustomFields = _customFields
          .where(
            (f) =>
                f.labelController.text.trim().isNotEmpty ||
                f.valueController.text.trim().isNotEmpty,
          )
          .map(
            (f) => CustomField(
              label: f.labelController.text.trim(),
              value: f.valueController.text.trim(),
              hidden: f.hidden,
            ),
          )
          .toList(growable: false);

      final item = _existing != null
          ? _existing!.copyWith(
              title: _titleController.text.trim(),
              folderId: _selectedFolderId,
              favorite: _favorite,
              notes: _notesController.text.trim(),
              tags: parsedTags,
              customFields: parsedCustomFields,
              passwordHistory: history,
              login: loginData,
              card: cardData,
              identity: identityData,
              wifi: wifiData,
              apiKey: apiKeyData,
            )
          : VaultItem(
              id: VaultItem.generateId(),
              type: _itemType,
              title: _titleController.text.trim(),
              folderId: _selectedFolderId,
              favorite: _favorite,
              createdAt: nowSec,
              updatedAt: nowSec,
              notes: _notesController.text.trim(),
              tags: parsedTags,
              customFields: parsedCustomFields,
              login: loginData,
              card: cardData,
              identity: identityData,
              wifi: wifiData,
              apiKey: apiKeyData,
            );

      await ref.read(vaultSessionProvider.notifier).saveItem(item);
      if (_fromAutofillSave) {
        ref.read(autofillProvider.notifier).clearPendingRequest();
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppLocalizations.of(context).itemSaved)),
      );
      if (context.canPop()) {
        context.pop();
      } else {
        context.go('/vault');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _typeLabel(AppLocalizations l10n, VaultItemType t) {
    return switch (t) {
      VaultItemType.login => l10n.typeLogin,
      VaultItemType.card => l10n.typeCard,
      VaultItemType.note => l10n.typeNote,
      VaultItemType.identity => l10n.typeIdentity,
      VaultItemType.wifi => l10n.typeWifi,
      VaultItemType.apiKey => l10n.typeApiKey,
      VaultItemType.folder => l10n.folderLabel,
    };
  }

  @override
  Widget build(BuildContext context) {
    final c = context.tc;
    final l10n = AppLocalizations.of(context);
    final folders = ref.watch(vaultSessionProvider).folders;
    final isEdit = _existing != null;

    return Scaffold(
      appBar: AppBar(
        title: Text(isEdit ? l10n.editItemTitle : l10n.addItemTitle),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(TalachabiSpace.md),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_fromAutofillSave) ...[
                      Container(
                        padding: const EdgeInsets.all(TalachabiSpace.sm),
                        margin: const EdgeInsets.only(bottom: TalachabiSpace.md),
                        decoration: BoxDecoration(
                          color: c.accent.withValues(alpha: 0.14),
                          borderRadius:
                              BorderRadius.circular(TalachabiSpace.radiusCard),
                          border: Border.all(
                            color: c.accent.withValues(alpha: 0.4),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(LucideIcons.shieldCheck,
                                color: c.accent, size: 18),
                            const SizedBox(width: TalachabiSpace.xs),
                            Expanded(
                              child: Text(
                                l10n.autofillSaveBanner,
                                style: Theme.of(context)
                                    .textTheme
                                    .bodySmall
                                    ?.copyWith(color: c.text),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (!isEdit) ...[
                      DropdownButtonFormField<VaultItemType>(
                        key: const Key('item_type_selector'),
                        initialValue: _itemType,
                        decoration:
                            InputDecoration(labelText: l10n.itemTypeLabel),
                        items: [
                          for (final t in _editableTypes)
                            DropdownMenuItem(
                              value: t,
                              child: Text(_typeLabel(l10n, t)),
                            ),
                        ],
                        onChanged: (v) {
                          if (v != null) setState(() => _itemType = v);
                        },
                      ),
                      const SizedBox(height: TalachabiSpace.md),
                    ],
                    TextFormField(
                      key: const Key('item_title_field'),
                      controller: _titleController,
                      textInputAction: TextInputAction.next,
                      decoration: InputDecoration(
                        labelText: l10n.titleLabel,
                        hintText: l10n.titleHint,
                      ),
                      validator: (v) => (v == null || v.trim().isEmpty)
                          ? l10n.titleRequiredError
                          : null,
                    ),
                    const SizedBox(height: TalachabiSpace.md),
                    ..._buildTypeSpecificFields(c, l10n),
                    DropdownButtonFormField<String?>(
                      initialValue: folders.any((f) => f.id == _selectedFolderId)
                          ? _selectedFolderId
                          : null,
                      decoration: InputDecoration(labelText: l10n.folderLabel),
                      items: [
                        DropdownMenuItem<String?>(
                          value: null,
                          child: Text(l10n.noFolder),
                        ),
                        for (final folder in folders)
                          DropdownMenuItem<String?>(
                            value: folder.id,
                            child: Text(folder.title),
                          ),
                      ],
                      onChanged: (v) => setState(() => _selectedFolderId = v),
                    ),
                    const SizedBox(height: TalachabiSpace.md),
                    TextFormField(
                      key: const Key('item_tags_field'),
                      controller: _tagsController,
                      decoration: InputDecoration(
                        labelText: l10n.tagsLabel,
                        hintText: l10n.tagsHint,
                        prefixIcon: const Icon(LucideIcons.tag, size: 18),
                      ),
                    ),
                    const SizedBox(height: TalachabiSpace.md),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          l10n.customFieldsLabel,
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                        TextButton.icon(
                          key: const Key('add_custom_field_button'),
                          onPressed: () => setState(
                            () => _customFields.add(_EditableCustomField()),
                          ),
                          icon: const Icon(LucideIcons.plus, size: 16),
                          label: Text(l10n.addCustomField),
                        ),
                      ],
                    ),
                    for (var i = 0; i < _customFields.length; i++) ...[
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(TalachabiSpace.sm),
                          child: Column(
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      controller:
                                          _customFields[i].labelController,
                                      decoration: InputDecoration(
                                        hintText: l10n.customFieldNameHint,
                                        isDense: true,
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: l10n.delete,
                                    icon: Icon(
                                      LucideIcons.trash2,
                                      size: 18,
                                      color: c.danger,
                                    ),
                                    onPressed: () {
                                      setState(() {
                                        final removed =
                                            _customFields.removeAt(i);
                                        removed.dispose();
                                      });
                                    },
                                  ),
                                ],
                              ),
                              const SizedBox(height: TalachabiSpace.xs),
                              TextField(
                                controller: _customFields[i].valueController,
                                obscureText: _customFields[i].hidden,
                                decoration: InputDecoration(
                                  hintText: l10n.customFieldValueHint,
                                  isDense: true,
                                ),
                              ),
                              CheckboxListTile(
                                contentPadding: EdgeInsets.zero,
                                dense: true,
                                value: _customFields[i].hidden,
                                onChanged: (v) => setState(
                                  () => _customFields[i].hidden = v ?? false,
                                ),
                                title: Text(l10n.customFieldHidden),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: TalachabiSpace.xs),
                    ],
                    const SizedBox(height: TalachabiSpace.md),
                    TextFormField(
                      key: const Key('item_notes_field'),
                      controller: _notesController,
                      maxLines: _itemType == VaultItemType.note ? 7 : 3,
                      decoration: InputDecoration(
                        labelText: l10n.notesLabel,
                        hintText: l10n.notesHint,
                      ),
                    ),
                    const SizedBox(height: TalachabiSpace.sm),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(l10n.favoriteLabel),
                      value: _favorite,
                      onChanged: (v) => setState(() => _favorite = v),
                    ),
                    const SizedBox(height: TalachabiSpace.lg),
                    FilledButton(
                      key: const Key('item_save_button'),
                      onPressed: _saving ? null : _save,
                      child: Text(l10n.save),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildTypeSpecificFields(
    TalachabiColors c,
    AppLocalizations l10n,
  ) {
    switch (_itemType) {
      case VaultItemType.login:
        return [
          TextFormField(
            key: const Key('item_username_field'),
            controller: _usernameController,
            textInputAction: TextInputAction.next,
            autocorrect: false,
            decoration: InputDecoration(labelText: l10n.usernameLabel),
          ),
          const SizedBox(height: TalachabiSpace.md),
          TextFormField(
            key: const Key('item_password_field'),
            controller: _passwordController,
            obscureText: _obscurePassword,
            enableSuggestions: false,
            autocorrect: false,
            style: TalachabiTypography.passwordMono(c, fontSize: 16),
            onChanged: (v) => setState(
              () => _strength = PasswordStrengthEvaluator.evaluate(v),
            ),
            decoration: InputDecoration(
              labelText: l10n.passwordLabel,
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    key: const Key('inline_generate_button'),
                    tooltip: l10n.generateInlineButton,
                    icon: Icon(LucideIcons.wandSparkles, color: c.primary),
                    onPressed: () => _openInlineGenerator(_passwordController),
                  ),
                  IconButton(
                    tooltip: l10n.showHidePasswordSemantics,
                    icon: Icon(
                      _obscurePassword ? LucideIcons.eye : LucideIcons.eyeOff,
                    ),
                    onPressed: () =>
                        setState(() => _obscurePassword = !_obscurePassword),
                  ),
                ],
              ),
            ),
          ),
          if (_passwordController.text.isNotEmpty) ...[
            const SizedBox(height: TalachabiSpace.xs),
            StrengthMeterBar(result: _strength, showDetails: false),
          ],
          const SizedBox(height: TalachabiSpace.md),
          TextFormField(
            key: const Key('item_url_field'),
            controller: _urlController,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: l10n.websiteLabel,
              hintText: l10n.urlHint,
            ),
          ),
          const SizedBox(height: TalachabiSpace.md),
          TextFormField(
            key: const Key('item_totp_field'),
            controller: _totpController,
            autocorrect: false,
            enableSuggestions: false,
            style: TalachabiTypography.passwordMono(c, fontSize: 15),
            decoration: InputDecoration(
              labelText: l10n.totpSecretLabel,
              hintText: l10n.totpSecretHint,
            ),
          ),
          const SizedBox(height: TalachabiSpace.md),
        ];

      case VaultItemType.card:
        return [
          TextFormField(
            key: const Key('card_holder_field'),
            controller: _cardHolderController,
            decoration: InputDecoration(labelText: l10n.cardHolderLabel),
          ),
          const SizedBox(height: TalachabiSpace.md),
          TextFormField(
            key: const Key('card_number_field'),
            controller: _cardNumberController,
            keyboardType: TextInputType.number,
            style: TalachabiTypography.passwordMono(c, fontSize: 16),
            decoration: InputDecoration(labelText: l10n.cardNumberLabel),
          ),
          const SizedBox(height: TalachabiSpace.md),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  controller: _cardExpiryController,
                  decoration: InputDecoration(labelText: l10n.cardExpiryLabel),
                ),
              ),
              const SizedBox(width: TalachabiSpace.sm),
              Expanded(
                child: TextFormField(
                  controller: _cardCvvController,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  style: TalachabiTypography.passwordMono(c, fontSize: 16),
                  decoration: InputDecoration(labelText: l10n.cardCvvLabel),
                ),
              ),
            ],
          ),
          const SizedBox(height: TalachabiSpace.md),
          TextFormField(
            controller: _cardBrandController,
            decoration: InputDecoration(labelText: l10n.cardBrandLabel),
          ),
          const SizedBox(height: TalachabiSpace.md),
        ];

      case VaultItemType.identity:
        return [
          TextFormField(
            controller: _identNameController,
            decoration: InputDecoration(labelText: l10n.identityNameLabel),
          ),
          const SizedBox(height: TalachabiSpace.md),
          TextFormField(
            controller: _identPhoneController,
            keyboardType: TextInputType.phone,
            decoration: InputDecoration(labelText: l10n.identityPhoneLabel),
          ),
          const SizedBox(height: TalachabiSpace.md),
          TextFormField(
            controller: _identAddressController,
            maxLines: 2,
            decoration: InputDecoration(labelText: l10n.identityAddressLabel),
          ),
          const SizedBox(height: TalachabiSpace.md),
          TextFormField(
            controller: _identNidController,
            style: TalachabiTypography.passwordMono(c, fontSize: 15),
            decoration: InputDecoration(labelText: l10n.identityNidLabel),
          ),
          const SizedBox(height: TalachabiSpace.md),
        ];

      case VaultItemType.wifi:
        return [
          TextFormField(
            controller: _wifiSsidController,
            decoration: InputDecoration(labelText: l10n.wifiSsidLabel),
          ),
          const SizedBox(height: TalachabiSpace.md),
          TextFormField(
            controller: _wifiPasswordController,
            obscureText: _obscurePassword,
            style: TalachabiTypography.passwordMono(c, fontSize: 16),
            decoration: InputDecoration(
              labelText: l10n.passwordLabel,
              suffixIcon: IconButton(
                tooltip: l10n.generateInlineButton,
                icon: Icon(LucideIcons.wandSparkles, color: c.primary),
                onPressed: () => _openInlineGenerator(_wifiPasswordController),
              ),
            ),
          ),
          const SizedBox(height: TalachabiSpace.md),
          TextFormField(
            controller: _wifiSecurityController,
            decoration: InputDecoration(labelText: l10n.wifiSecurityLabel),
          ),
          const SizedBox(height: TalachabiSpace.md),
        ];

      case VaultItemType.apiKey:
        return [
          TextFormField(
            controller: _apiNameController,
            decoration: InputDecoration(labelText: l10n.apiKeyNameLabel),
          ),
          const SizedBox(height: TalachabiSpace.md),
          TextFormField(
            controller: _apiServiceController,
            decoration: InputDecoration(labelText: l10n.apiKeyServiceLabel),
          ),
          const SizedBox(height: TalachabiSpace.md),
          TextFormField(
            controller: _apiKeyController,
            obscureText: _obscurePassword,
            style: TalachabiTypography.passwordMono(c, fontSize: 15),
            decoration: InputDecoration(
              labelText: l10n.apiKeySecretLabel,
              suffixIcon: IconButton(
                tooltip: l10n.showHidePasswordSemantics,
                icon: Icon(
                  _obscurePassword ? LucideIcons.eye : LucideIcons.eyeOff,
                ),
                onPressed: () =>
                    setState(() => _obscurePassword = !_obscurePassword),
              ),
            ),
          ),
          const SizedBox(height: TalachabiSpace.md),
        ];

      case VaultItemType.note:
      case VaultItemType.folder:
        return const [];
    }
  }
}

class _EditableCustomField {
  _EditableCustomField({
    String label = '',
    String value = '',
    this.hidden = false,
  })  : labelController = TextEditingController(text: label),
        valueController = TextEditingController(text: value);

  final TextEditingController labelController;
  final TextEditingController valueController;
  bool hidden;

  void dispose() {
    labelController.clear();
    valueController.clear();
    labelController.dispose();
    valueController.dispose();
  }
}
