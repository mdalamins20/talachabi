import 'dart:async';

import 'package:core_crypto/core_crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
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
import '../qr_login/qr_login_panel.dart';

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
  bool _autoHandledAutofill = false;
  bool _desktopQrMode = false;
  String? _errorMessage;
  Timer? _countdownTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        ref.read(vaultSessionProvider.notifier).checkRemoteRevocationNow(),
      );
      final autofill = ref.read(autofillProvider);
      if (autofill.hasPendingSave || autofill.hasPendingFill) {
        _handleIncomingAutofillOnce(autofill);
        return;
      }
      AppUpdateDialog.checkOnStartup(context);
    });
  }

  Future<void> _handleIncomingAutofillOnce(AutofillState autofill) async {
    if (_autoHandledAutofill || !mounted) return;
    _autoHandledAutofill = true;

    // 1) Android native "Save to Talachabi" was already confirmed by the user:
    // auto-seal immediately with X25519 without asking for the master password!
    final req = autofill.pendingRequest;
    if (req is AutofillSaveRequest) {
      final sealed = await ref
          .read(vaultSessionProvider.notifier)
          .sealPendingAutofillSave(req);
      if (!mounted) return;
      if (sealed) {
        ref.read(autofillProvider.notifier).clearPendingRequest();
        final isBn = Localizations.localeOf(context).languageCode == 'bn';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isBn
                  ? '🔒 পাসওয়ার্ড ছাড়াই নিরাপদে সেভ হয়েছে!'
                  : '🔒 Saved securely to Talachabi!',
            ),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 650));
        if (mounted) await SystemNavigator.pop();
      }
      return;
    }

    // 2) Autofill Fill request: auto-trigger biometric prompt immediately like
    // Google Password Manager so filling takes 1 fingerprint instead of 3 taps!
    if (req is AutofillFillRequest && ref.read(vaultSessionProvider).biometricReady) {
      await _unlockWithBiometrics();
    }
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
    bool ok = false;
    try {
      ok = await ref
          .read(vaultSessionProvider.notifier)
          .unlockWithPassword(pw);
    } catch (_) {
      ok = false;
    }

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
    final pendingFill = autofill.pendingRequest is AutofillFillRequest
        ? autofill.pendingRequest! as AutofillFillRequest
        : null;
    final isBn = Localizations.localeOf(context).languageCode == 'bn';
    final isDesktop = ref.watch(isDesktopPlatformProvider);
    final lockoutSec = session.remainingLockoutSeconds;

    return Scaffold(
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: const Alignment(0, -0.75),
            radius: 1.05,
            colors: [
              c.primary.withValues(alpha: 0.14),
              c.bg,
            ],
          ),
        ),
        child: SafeArea(
          child: Stack(
            children: [
              if (!isDesktop)
                Positioned(
                  top: 8,
                  left: 8,
                  child: IconButton(
                    key: const Key('unlock_qr_menu_button'),
                    tooltip: isBn ? 'QR কোড দিয়ে লগইন' : 'Login with QR Code',
                    icon: const Icon(LucideIcons.menu),
                    onPressed: () {
                      showModalBottomSheet<void>(
                        context: context,
                        builder: (sheetCtx) => SafeArea(
                          child: ListTile(
                            leading: Icon(LucideIcons.qrCode, color: c.primary),
                            title: Text(
                              isBn
                                  ? 'QR কোড দিয়ে অন্য অ্যাকাউন্ট লগইন'
                                  : 'Login with QR Code',
                            ),
                            subtitle: Text(
                              isBn
                                  ? 'অন্য মোবাইল থেকে স্ক্যান করে ভল্ট যুক্ত করুন'
                                  : 'Show QR to link from another Talachabi phone',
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
                ),
              Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(TalachabiSpace.lg),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final wideDesktop = isDesktop &&
                          constraints.maxWidth >= 760 &&
                          pendingSave == null &&
                          pendingFill == null;
                      final passwordColumn = Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (pendingFill != null) ...[
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: TalachabiSpace.md,
                                vertical: TalachabiSpace.sm,
                              ),
                              decoration: BoxDecoration(
                                color: c.primary.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: c.primary.withValues(alpha: 0.45),
                                ),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    pendingFill.target.isBrowser
                                        ? LucideIcons.globe
                                        : LucideIcons.smartphone,
                                    color: c.primary,
                                    size: 18,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      isBn
                                          ? 'অটোফিলের জন্য আনলক করুন: ${pendingFill.target.displayTarget}'
                                          : 'Unlock to autofill: ${pendingFill.target.displayTarget}',
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelMedium
                                          ?.copyWith(
                                            color: c.primary,
                                            fontWeight: FontWeight.w700,
                                          ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: TalachabiSpace.md),
                          ],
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
                                      Icon(
                                        LucideIcons.keyRound,
                                        color: c.primary,
                                        size: 20,
                                      ),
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
                                    style:
                                        Theme.of(context).textTheme.bodySmall,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  const SizedBox(height: 12),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: FilledButton.icon(
                                          onPressed: () =>
                                              _quickSaveWithoutPassword(
                                            pendingSave,
                                          ),
                                          icon: const Icon(
                                            LucideIcons.shieldCheck,
                                            size: 18,
                                          ),
                                          label: Text(
                                            isBn
                                                ? 'এখনই সেভ করুন'
                                                : 'Save Now',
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
                          if (session.justLinkedViaQr) ...[
                            Container(
                              padding: const EdgeInsets.all(TalachabiSpace.md),
                              margin: const EdgeInsets.only(
                                bottom: TalachabiSpace.md,
                              ),
                              decoration: BoxDecoration(
                                color: c.success.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: c.success.withValues(alpha: 0.45),
                                ),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    LucideIcons.circleCheck,
                                    color: c.success,
                                    size: 20,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      isBn
                                          ? 'QR দিয়ে ডিভাইস যুক্ত হয়েছে! সব পাসওয়ার্ড পেতে আপনার মাস্টার পাসওয়ার্ড দিন।'
                                          : 'Device linked via QR! Enter your Master Password to unlock all items.',
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(
                                            color: c.success,
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                          if (session.isDeviceCompromised) ...[
                            WarningCard(
                              title: l10n.rootWarningTitle,
                              body: l10n.rootWarningBody,
                              isDanger: true,
                            ),
                            const SizedBox(height: TalachabiSpace.lg),
                          ],
                          if (isDesktop && !wideDesktop) ...[
                            SegmentedButton<bool>(
                              key: const Key('desktop_unlock_mode_switch'),
                              segments: [
                                ButtonSegment<bool>(
                                  value: true,
                                  icon: const Icon(LucideIcons.qrCode, size: 16),
                                  label: Text(isBn ? 'QR লগইন' : 'QR Login'),
                                ),
                                ButtonSegment<bool>(
                                  value: false,
                                  icon:
                                      const Icon(LucideIcons.keyRound, size: 16),
                                  label:
                                      Text(isBn ? 'পাসওয়ার্ড' : 'Password'),
                                ),
                              ],
                              selected: {_desktopQrMode},
                              onSelectionChanged: (v) =>
                                  setState(() => _desktopQrMode = v.first),
                            ),
                            const SizedBox(height: TalachabiSpace.md),
                          ],
                          if (isDesktop &&
                              !wideDesktop &&
                              _desktopQrMode &&
                              !session.justLinkedViaQr) ...[
                            const QrLoginPanel(qrSize: 205),
                            const SizedBox(height: TalachabiSpace.sm),
                          ] else ...[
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
                              style: TalachabiTypography.passwordMono(
                                c,
                                fontSize: 16,
                              ),
                              onSubmitted: (_) => _unlock(),
                              decoration: InputDecoration(
                                labelText: l10n.masterPasswordLabel,
                                errorText: lockoutSec > 0
                                    ? l10n.unlockRateLimited(lockoutSec)
                                    : _errorMessage,
                                suffixIcon: IconButton(
                                  tooltip: l10n.showHidePasswordSemantics,
                                  icon: Icon(
                                    _obscure
                                        ? LucideIcons.eye
                                        : LucideIcons.eyeOff,
                                  ),
                                  onPressed: () =>
                                      setState(() => _obscure = !_obscure),
                                ),
                              ),
                            ),
                            const SizedBox(height: TalachabiSpace.md),
                            FilledButton(
                              key: const Key('unlock_submit_button'),
                              onPressed: session.isBusy || lockoutSec > 0
                                  ? null
                                  : _unlock,
                              child: session.isBusy
                                  ? Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        SizedBox(
                                          width: 18,
                                          height: 18,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: c.onPrimary,
                                          ),
                                        ),
                                        const SizedBox(
                                          width: TalachabiSpace.sm,
                                        ),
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
                                onPressed: session.isBusy
                                    ? null
                                    : _unlockWithBiometrics,
                                icon: const Icon(
                                  LucideIcons.fingerprint,
                                  size: 20,
                                ),
                                label: Text(l10n.unlockWithBiometrics),
                              ),
                            ] else if (ref
                                .watch(settingsProvider)
                                .biometricEnabled) ...[
                              const SizedBox(height: TalachabiSpace.sm),
                              Text(
                                l10n.biometricMasterRequired,
                                style: Theme.of(context).textTheme.bodySmall,
                                textAlign: TextAlign.center,
                              ),
                            ],
                            const SizedBox(height: TalachabiSpace.md),
                            TextButton(
                              onPressed: session.isBusy
                                  ? null
                                  : _showRecoveryUnlockDialog,
                              child: Text(l10n.useRecoveryKey),
                            ),
                          ],
                        ],
                      );

                      if (wideDesktop) {
                        return ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 860),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              const Expanded(
                                child: QrLoginPanel(qrSize: 205),
                              ),
                              const SizedBox(width: TalachabiSpace.xl),
                              Expanded(child: passwordColumn),
                            ],
                          ),
                        );
                      }

                      return ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 420),
                        child: passwordColumn,
                      );
                    },
                  ),
                ),
              ),
            ],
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

  void _applyFormattedText(String raw) {
    final formatted = RecoveryKeyCodec.formatInput(raw);
    _keyController.value = TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
    setState(() => _error = null);
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final raw = data?.text;
    if (raw == null || raw.trim().isEmpty || !mounted) return;
    HapticFeedback.selectionClick();
    _applyFormattedText(raw);
  }

  Future<void> _submit() async {
    final l10n = AppLocalizations.of(context);
    final raw = _keyController.text.trim();
    if (raw.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    var ok = false;
    try {
      ok = await ref
          .read(vaultSessionProvider.notifier)
          .unlockWithRecoveryKey(raw);
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop();
    } else {
      final left = ref.read(vaultSessionProvider).remainingLockoutSeconds;
      setState(() {
        _busy = false;
        _error = left > 0
            ? l10n.unlockRateLimited(left)
            : l10n.recoveryInvalidError;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.tc;
    final isBn = Localizations.localeOf(context).languageCode == 'bn';
    final rawCount = RecoveryKeyCodec.normalizeRaw(_keyController.text).length;
    final completeGroups = rawCount ~/ RecoveryKeyCodec.groupSize;
    final isComplete = rawCount == RecoveryKeyCodec.expectedRawCharLength &&
        RecoveryKeyCodec.isValid(_keyController.text);

    return AlertDialog(
      title: Row(
        children: [
          Icon(LucideIcons.keyRound, color: c.primary, size: 22),
          const SizedBox(width: 10),
          Expanded(child: Text(l10n.recoveryUnlockTitle)),
        ],
      ),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    isBn
                        ? 'কপি বা PDF থেকে নেওয়া কোড সরাসরি পেস্ট করুন (১৩ গ্রুপ)'
                        : 'Paste copied key or PDF code directly (13 groups)',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: c.textMuted,
                        ),
                  ),
                ),
                const SizedBox(width: 8),
                TextButton.icon(
                  onPressed: _busy ? null : _pasteFromClipboard,
                  icon: const Icon(LucideIcons.clipboardPaste, size: 16),
                  label: Text(isBn ? 'পেস্ট' : 'Paste'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: TalachabiSpace.xs),
            TextField(
              key: const Key('recovery_key_input_field'),
              controller: _keyController,
              style: TalachabiTypography.passwordMono(c, fontSize: 13.5)
                  .copyWith(height: 1.55, letterSpacing: 0.6),
              minLines: 3,
              maxLines: 5,
              autocorrect: false,
              enableSuggestions: false,
              textCapitalization: TextCapitalization.characters,
              inputFormatters: const [_RecoveryKeyInputFormatter()],
              onChanged: (_) => setState(() => _error = null),
              decoration: InputDecoration(
                labelText: l10n.recoveryKeyInputLabel,
                hintText: 'XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-...',
                hintStyle: TalachabiTypography.passwordMono(c, fontSize: 13)
                    .copyWith(color: c.textMuted.withValues(alpha: 0.55)),
                errorText: _error,
                alignLabelWithHint: true,
                suffixIcon: _keyController.text.isNotEmpty
                    ? IconButton(
                        tooltip: l10n.cancel,
                        icon: const Icon(LucideIcons.x, size: 18),
                        onPressed: () {
                          _keyController.clear();
                          setState(() => _error = null);
                        },
                      )
                    : null,
              ),
            ),
            const SizedBox(height: TalachabiSpace.xs),
            Row(
              children: [
                Icon(
                  isComplete ? LucideIcons.circleCheck : LucideIcons.hash,
                  size: 14,
                  color: isComplete ? c.success : c.textMuted,
                ),
                const SizedBox(width: 6),
                Text(
                  isComplete
                      ? (isBn
                          ? '১৩/১৩ গ্রুপ সঠিক ফরম্যাটে আছে'
                          : '13/13 groups valid & ready')
                      : (isBn
                          ? '$completeGroups/১৩ গ্রুপ ($rawCount/৫২ অক্ষর)'
                          : '$completeGroups/13 groups ($rawCount/52 chars)'),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: isComplete ? c.success : c.textMuted,
                        fontWeight:
                            isComplete ? FontWeight.w700 : FontWeight.w500,
                      ),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: _busy || rawCount == 0 ? null : _submit,
          child: _busy
              ? SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: c.onPrimary,
                  ),
                )
              : Text(l10n.unlockButton),
        ),
      ],
    );
  }
}

/// Automatically formats pasted/typed Recovery Keys (including PDF `01. XXXX` format)
/// into clean uppercase 4-character hyphenated groups (`XXXX-XXXX-...`).
class _RecoveryKeyInputFormatter extends TextInputFormatter {
  const _RecoveryKeyInputFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final formatted = RecoveryKeyCodec.formatInput(newValue.text);
    return TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
  }
}
