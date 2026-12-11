import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../data/services/autofill_bridge_service.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../../state/app_providers.dart';
import '../../../state/autofill_controller.dart';
import '../../../state/sync_controller.dart';
import '../../../widgets/app_update_dialog.dart';
import '../../core/theme/talachabi_colors.dart';
import '../../core/theme/talachabi_typography.dart';
import '../../core/widgets/talachabi_lock_icon.dart';
import '../../core/widgets/warning_card.dart';

/// Spec Section 7.5: Large animated lock icon, master password field,
/// biometric unlock button, exponential backoff after 5 attempts, and Recovery Key fallback.
class UnlockScreen extends ConsumerStatefulWidget {
  const UnlockScreen({super.key});

  @override
  ConsumerState<UnlockScreen> createState() => _UnlockScreenState();
}

class _UnlockScreenState extends ConsumerState<UnlockScreen> {
  final _passwordController = TextEditingController();
  bool _obscure = true;
  bool _animatingOpen = false;
  String? _errorMessage;
  Timer? _countdownTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      AppUpdateDialog.checkOnStartup(context);
    });
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    _passwordController.clear();
    _passwordController.dispose();
    super.dispose();
  }

  void _startCountdownIfNeeded() {
    _countdownTimer?.cancel();
    final remaining = ref.read(vaultSessionProvider).remainingLockoutSeconds;
    if (remaining <= 0) return;
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      final left = ref.read(vaultSessionProvider).remainingLockoutSeconds;
      if (left <= 0) {
        timer.cancel();
      }
      setState(() {});
    });
  }

  Future<void> _unlock() async {
    final l10n = AppLocalizations.of(context);
    final pw = _passwordController.text;
    if (pw.isEmpty) return;

    setState(() => _errorMessage = null);
    final ok = await ref
        .read(vaultSessionProvider.notifier)
        .unlockWithPassword(pw);

    if (!mounted) return;
    if (ok) {
      _passwordController.clear();
      setState(() => _animatingOpen = true);
    } else {
      _startCountdownIfNeeded();
      final left = ref.read(vaultSessionProvider).remainingLockoutSeconds;
      setState(() {
        _errorMessage = left > 0
            ? l10n.unlockRateLimited(left)
            : l10n.unlockWrongPassword;
      });
    }
  }

  Future<void> _unlockWithBiometrics() async {
    final l10n = AppLocalizations.of(context);
    final ok = await ref
        .read(vaultSessionProvider.notifier)
        .unlockWithBiometrics(l10n.unlockWithBiometrics);
    if (!mounted) return;
    if (ok) {
      setState(() => _animatingOpen = true);
    }
  }

  Future<void> _showRecoveryUnlockDialog() async {
    await showDialog<void>(
      context: context,
      builder: (_) => const _RecoveryUnlockDialog(),
    );
  }

  Future<void> _quickSaveWithoutPassword(AutofillSaveRequest req) async {
    final ok = await ref
        .read(vaultSessionProvider.notifier)
        .sealPendingAutofillSave(req);
    if (!mounted) return;
    if (ok) {
      ref.read(autofillProvider.notifier).clearPendingRequest();
      final isBn = Localizations.localeOf(context).languageCode == 'bn';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isBn
                ? '🔒 পাসওয়ার্ড ছাড়াই নিরাপদে সেভ হয়েছে! পরের আনলকে ভল্টে সিংক হবে।'
                : '🔒 Saved securely without unlocking! Will sync on next unlock.',
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (mounted) {
        await SystemNavigator.pop();
      }
    } else {
      final isBn = Localizations.localeOf(context).languageCode == 'bn';
      setState(() {
        _errorMessage = isBn
            ? 'একবার ভল্ট আনলক করলে পাসওয়ার্ড ছাড়া সেভ চালু হয়ে যাবে।'
            : 'Unlock once to enable passwordless quick-save.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.tc;
    final l10n = AppLocalizations.of(context);
    final session = ref.watch(vaultSessionProvider);
    final autofill = ref.watch(autofillProvider);
    final pendingSave = autofill.pendingRequest is AutofillSaveRequest
        ? autofill.pendingRequest! as AutofillSaveRequest
        : null;
    final isBn = Localizations.localeOf(context).languageCode == 'bn';
    final lockoutSec = session.remainingLockoutSeconds;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(TalachabiSpace.lg),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (pendingSave != null) ...[
                    Container(
                      padding: const EdgeInsets.all(TalachabiSpace.md),
                      decoration: BoxDecoration(
                        color: c.surface,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: c.primary.withValues(alpha: 0.65),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Icon(LucideIcons.keyRound, color: c.primary, size: 20),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  isBn
                                      ? 'নতুন লগইন সেভ করুন (পাসওয়ার্ড লাগবে না)'
                                      : 'Save new login (No password needed)',
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleSmall
                                      ?.copyWith(color: c.primary),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '${pendingSave.target.displayTarget}'
                            '${pendingSave.username.isNotEmpty ? ' • ${pendingSave.username}' : ''}',
                            style: Theme.of(context).textTheme.bodySmall,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: FilledButton.icon(
                                  onPressed: () =>
                                      _quickSaveWithoutPassword(pendingSave),
                                  icon: const Icon(LucideIcons.shieldCheck, size: 18),
                                  label: Text(
                                    isBn ? 'এখনই সেভ করুন' : 'Save Now',
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              OutlinedButton(
                                onPressed: () => ref
                                    .read(autofillProvider.notifier)
                                    .clearPendingRequest(),
                                child: Text(isBn ? 'বাদ দিন' : 'Dismiss'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: TalachabiSpace.lg),
                  ],
                  if (session.isDeviceCompromised) ...[
                    WarningCard(
                      title: l10n.rootWarningTitle,
                      body: l10n.rootWarningBody,
                      isDanger: true,
                    ),
                    const SizedBox(height: TalachabiSpace.lg),
                  ],
                  Center(
                    child: TalachabiLockIcon(
                      size: 84,
                      isUnlocked: _animatingOpen,
                    ),
                  ),
                  const SizedBox(height: TalachabiSpace.md),
                  Text(
                    l10n.unlockTitle,
                    style: Theme.of(context).textTheme.displaySmall,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: TalachabiSpace.xxs),
                  Text(
                    ref.watch(syncStatusProvider).accountEmail ??
                        l10n.unlockLocalVaultLabel,
                    key: const Key('unlock_account_subtitle'),
                    style: Theme.of(context).textTheme.bodyMedium,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: TalachabiSpace.lg),
                  TextField(
                    key: const Key('unlock_password_field'),
                    controller: _passwordController,
                    obscureText: _obscure,
                    enableSuggestions: false,
                    autocorrect: false,
                    style: TalachabiTypography.passwordMono(c, fontSize: 16),
                    onSubmitted: (_) => _unlock(),
                    decoration: InputDecoration(
                      labelText: l10n.masterPasswordLabel,
                      errorText: lockoutSec > 0
                          ? l10n.unlockRateLimited(lockoutSec)
                          : _errorMessage,
                      suffixIcon: IconButton(
                        tooltip: l10n.showHidePasswordSemantics,
                        icon: Icon(
                          _obscure ? LucideIcons.eye : LucideIcons.eyeOff,
                        ),
                        onPressed: () => setState(() => _obscure = !_obscure),
                      ),
                    ),
                  ),
                  const SizedBox(height: TalachabiSpace.md),
                  FilledButton(
                    key: const Key('unlock_submit_button'),
                    onPressed:
                        session.isBusy || lockoutSec > 0 ? null : _unlock,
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
                                  l10n.unlockingStatus,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          )
                        : Text(l10n.unlockButton),
                  ),
                  if (session.biometricReady) ...[
                    const SizedBox(height: TalachabiSpace.sm),
                    OutlinedButton.icon(
                      key: const Key('unlock_biometric_button'),
                      onPressed: session.isBusy ? null : _unlockWithBiometrics,
                      icon: const Icon(LucideIcons.fingerprint, size: 20),
                      label: Text(l10n.unlockWithBiometrics),
                    ),
                  ] else if (ref.watch(settingsProvider).biometricEnabled) ...[
                    const SizedBox(height: TalachabiSpace.sm),
                    Text(
                      l10n.biometricMasterRequired,
                      style: Theme.of(context).textTheme.bodySmall,
                      textAlign: TextAlign.center,
                    ),
                  ],
                  const SizedBox(height: TalachabiSpace.md),
                  TextButton(
                    onPressed:
                        session.isBusy ? null : _showRecoveryUnlockDialog,
                    child: Text(l10n.useRecoveryKey),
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

class _RecoveryUnlockDialog extends ConsumerStatefulWidget {
  const _RecoveryUnlockDialog();

  @override
  ConsumerState<_RecoveryUnlockDialog> createState() =>
      _RecoveryUnlockDialogState();
}

class _RecoveryUnlockDialogState extends ConsumerState<_RecoveryUnlockDialog> {
  final _keyController = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _keyController.clear();
    _keyController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final l10n = AppLocalizations.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await ref
        .read(vaultSessionProvider.notifier)
        .unlockWithRecoveryKey(_keyController.text.trim());
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _busy = false;
        _error = l10n.recoveryInvalidError;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.tc;
    return AlertDialog(
      title: Text(l10n.recoveryUnlockTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _keyController,
            style: TalachabiTypography.passwordMono(c, fontSize: 14),
            maxLines: 3,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: l10n.recoveryKeyInputLabel,
              hintText: l10n.recoveryKeyInputHint,
              errorText: _error,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: Text(l10n.unlockButton),
        ),
      ],
    );
  }
}
