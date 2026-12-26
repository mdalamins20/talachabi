import 'dart:async';

import 'package:core_crypto/core_crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../domain/models/password_strength.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../../state/app_providers.dart';
import '../../core/theme/talachabi_colors.dart';
import '../../core/theme/talachabi_typography.dart';
import '../../core/widgets/strength_meter_bar.dart';
import '../../core/widgets/warning_card.dart';

/// Spec Section 7.3: Master password with live zxcvbn strength meter,
/// "Use a passphrase" helper, confirm field, and unrecoverable warning card.
class CreateVaultScreen extends ConsumerStatefulWidget {
  const CreateVaultScreen({super.key});

  @override
  ConsumerState<CreateVaultScreen> createState() => _CreateVaultScreenState();
}

class _CreateVaultScreenState extends ConsumerState<CreateVaultScreen> {
  final _formKey = GlobalKey<FormState>();
  final _passwordController = TextEditingController();
  final _confirmController = TextEditingController();

  bool _obscurePassword = true;
  bool _obscureConfirm = true;
  PasswordStrengthResult _strength = PasswordStrengthResult.empty;
  Timer? _strengthDebounce;

  @override
  void dispose() {
    _strengthDebounce?.cancel();
    _passwordController.clear();
    _confirmController.clear();
    _passwordController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  void _onPasswordChanged(String value) {
    _strengthDebounce?.cancel();
    if (value.isEmpty) {
      setState(() => _strength = PasswordStrengthResult.empty);
      return;
    }
    _strengthDebounce = Timer(const Duration(milliseconds: 120), () {
      if (!mounted) return;
      setState(() {
        _strength = PasswordStrengthEvaluator.evaluate(value);
      });
    });
  }

  void _fillPassphrase() {
    final generator = ref.read(coreCryptoProvider).passwordGenerator;
    final phrase = generator.generatePassphrase(
      const PassphraseGenOptions(
        wordCount: 5,
        separator: '-',
        capitalize: true,
        includeNumber: true,
      ),
    );
    setState(() {
      _passwordController.text = phrase;
      _confirmController.text = phrase;
      _obscurePassword = false;
      _strength = PasswordStrengthEvaluator.evaluate(phrase);
    });
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final password = _passwordController.text;
    await ref.read(vaultSessionProvider.notifier).createVault(password);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.tc;
    final l10n = AppLocalizations.of(context);
    final session = ref.watch(vaultSessionProvider);

    final isBn = Localizations.localeOf(context).languageCode == 'bn';
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.createVaultTitle),
        actions: [
          IconButton(
            key: const Key('create_vault_qr_menu_button'),
            tooltip: isBn ? 'QR কোড দিয়ে লগইন' : 'Login with QR Code',
            icon: const Icon(LucideIcons.menu),
            onPressed: () {
              showModalBottomSheet<void>(
                context: context,
                builder: (sheetCtx) => SafeArea(
                  child: ListTile(
                    leading: Icon(LucideIcons.qrCode, color: c.primary),
                    title: Text(
                      isBn ? 'QR কোড দিয়ে লগইন করুন' : 'Login with QR Code',
                    ),
                    subtitle: Text(
                      isBn
                          ? 'অন্য ডিভাইস থেকে স্ক্যান করে ভল্ট লগইন করুন'
                          : 'Show QR code to link from your existing phone',
                    ),
                    onTap: () {
                      Navigator.of(sheetCtx).pop();
                      context.push('/qr-login');
                    },
                  ),
                ),
              );
            },
          ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(TalachabiSpace.lg),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      l10n.createVaultSubtitle,
                      style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                            color: c.textMuted,
                          ),
                    ),
                    const SizedBox(height: TalachabiSpace.lg),
                    TextFormField(
                      key: const Key('create_master_password_field'),
                      controller: _passwordController,
                      obscureText: _obscurePassword,
                      enableSuggestions: false,
                      autocorrect: false,
                      style: TalachabiTypography.passwordMono(c, fontSize: 16),
                      onChanged: _onPasswordChanged,
                      decoration: InputDecoration(
                        labelText: l10n.masterPasswordLabel,
                        hintText: l10n.masterPasswordHint,
                        suffixIcon: IconButton(
                          tooltip: l10n.showHidePasswordSemantics,
                          icon: Icon(
                            _obscurePassword
                                ? LucideIcons.eye
                                : LucideIcons.eyeOff,
                          ),
                          onPressed: () => setState(
                            () => _obscurePassword = !_obscurePassword,
                          ),
                        ),
                      ),
                      validator: (value) {
                        if (value == null || value.length < 10) {
                          return l10n.passwordTooShortError;
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: TalachabiSpace.sm),
                    StrengthMeterBar(result: _strength),
                    const SizedBox(height: TalachabiSpace.sm),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton.icon(
                        key: const Key('use_passphrase_button'),
                        onPressed: session.isBusy ? null : _fillPassphrase,
                        icon: const Icon(LucideIcons.sparkles, size: 18),
                        label: Text(l10n.usePassphraseHelper),
                      ),
                    ),
                    const SizedBox(height: TalachabiSpace.md),
                    TextFormField(
                      key: const Key('confirm_master_password_field'),
                      controller: _confirmController,
                      obscureText: _obscureConfirm,
                      enableSuggestions: false,
                      autocorrect: false,
                      style: TalachabiTypography.passwordMono(c, fontSize: 16),
                      decoration: InputDecoration(
                        labelText: l10n.confirmPasswordLabel,
                        hintText: l10n.confirmPasswordHint,
                        suffixIcon: IconButton(
                          tooltip: l10n.showHidePasswordSemantics,
                          icon: Icon(
                            _obscureConfirm
                                ? LucideIcons.eye
                                : LucideIcons.eyeOff,
                          ),
                          onPressed: () => setState(
                            () => _obscureConfirm = !_obscureConfirm,
                          ),
                        ),
                      ),
                      validator: (value) {
                        if (value != _passwordController.text) {
                          return l10n.passwordMismatchError;
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: TalachabiSpace.lg),
                    WarningCard(
                      title: l10n.masterPasswordWarningTitle,
                      body: l10n.masterPasswordWarningBody,
                    ),
                    const SizedBox(height: TalachabiSpace.lg),
                    FilledButton(
                      key: const Key('create_vault_submit_button'),
                      onPressed: session.isBusy ? null : _submit,
                      child: session.isBusy
                          ? Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: c.onPrimary,
                                  ),
                                ),
                                const SizedBox(width: TalachabiSpace.sm),
                                Flexible(
                                  child: Text(
                                    l10n.creatingVaultStatus,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            )
                          : Text(l10n.createVaultAction),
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
}
