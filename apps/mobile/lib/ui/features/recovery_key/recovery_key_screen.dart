import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../../state/app_providers.dart';
import '../../core/theme/talachabi_colors.dart';
import '../../core/theme/talachabi_typography.dart';
import '../../core/widgets/warning_card.dart';

/// Spec Section 7.4: Recovery Key shown once in monospace groups of 4,
/// Copy (sensitive), Save PDF, Print buttons, and mandatory checkbox gating Continue.
class RecoveryKeyScreen extends ConsumerStatefulWidget {
  const RecoveryKeyScreen({
    super.key,
    this.standaloneKey,
    this.onStandaloneDone,
  });

  /// Non-null when invoked from Settings -> Rotate Recovery Key.
  final String? standaloneKey;
  final VoidCallback? onStandaloneDone;

  @override
  ConsumerState<RecoveryKeyScreen> createState() => _RecoveryKeyScreenState();
}

class _RecoveryKeyScreenState extends ConsumerState<RecoveryKeyScreen> {
  bool _confirmedSaved = false;
  bool _exportBusy = false;

  String get _activeKey =>
      widget.standaloneKey ??
      ref.watch(vaultSessionProvider).pendingRecoveryKey ??
      '';

  Future<void> _copyKey() async {
    final l10n = AppLocalizations.of(context);
    final timeout = ref.read(settingsProvider).clipboardTimeoutSeconds;
    await ref.read(platformSecurityProvider).copySensitive(
          _activeKey,
          clearAfterSeconds: timeout,
        );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(l10n.copiedSensitiveNotice(timeout))),
    );
  }

  Future<void> _savePdf() async {
    setState(() => _exportBusy = true);
    try {
      await ref.read(recoveryPdfServiceProvider).shareOrSavePdf(
            formattedRecoveryKey: _activeKey,
            createdAtUtc: DateTime.now().toUtc(),
          );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppLocalizations.of(context).recoveryKeyPdfSaved)),
      );
    } finally {
      if (mounted) setState(() => _exportBusy = false);
    }
  }

  Future<void> _printPdf() async {
    setState(() => _exportBusy = true);
    try {
      await ref.read(recoveryPdfServiceProvider).printRecoverySheet(
            formattedRecoveryKey: _activeKey,
            createdAtUtc: DateTime.now().toUtc(),
          );
    } finally {
      if (mounted) setState(() => _exportBusy = false);
    }
  }

  void _continue() {
    if (widget.onStandaloneDone != null) {
      widget.onStandaloneDone!();
    } else {
      ref.read(vaultSessionProvider.notifier).confirmRecoveryKeySaved();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.tc;
    final l10n = AppLocalizations.of(context);
    final groups = _activeKey.isEmpty ? const <String>[] : _activeKey.split('-');

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.recoveryKeyTitle),
        automaticallyImplyLeading: widget.standaloneKey != null,
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(TalachabiSpace.lg),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 500),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    l10n.recoveryKeySubtitle,
                    style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                          color: c.textMuted,
                        ),
                  ),
                  const SizedBox(height: TalachabiSpace.lg),
                  Container(
                    padding: const EdgeInsets.all(TalachabiSpace.md),
                    decoration: BoxDecoration(
                      color: c.surface,
                      borderRadius:
                          BorderRadius.circular(TalachabiSpace.radiusCard),
                      border: Border.all(color: c.border),
                    ),
                    child: Wrap(
                      spacing: TalachabiSpace.xs,
                      runSpacing: TalachabiSpace.xs,
                      children: [
                        for (var i = 0; i < groups.length; i++)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: c.surface2,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: c.border),
                            ),
                            child: Text(
                              groups[i],
                              style: TalachabiTypography.passwordMono(
                                c,
                                fontSize: 15,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: TalachabiSpace.md),
                  Wrap(
                    spacing: TalachabiSpace.xs,
                    runSpacing: TalachabiSpace.xs,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _activeKey.isEmpty ? null : _copyKey,
                        icon: const Icon(LucideIcons.copy, size: 18),
                        label: Text(l10n.copyRecoveryKey),
                      ),
                      OutlinedButton.icon(
                        onPressed:
                            _activeKey.isEmpty || _exportBusy ? null : _savePdf,
                        icon: const Icon(LucideIcons.fileDown, size: 18),
                        label: Text(l10n.saveRecoveryPdf),
                      ),
                      OutlinedButton.icon(
                        onPressed:
                            _activeKey.isEmpty || _exportBusy ? null : _printPdf,
                        icon: const Icon(LucideIcons.printer, size: 18),
                        label: Text(l10n.printRecoveryKey),
                      ),
                    ],
                  ),
                  const SizedBox(height: TalachabiSpace.lg),
                  WarningCard(
                    title: l10n.masterPasswordWarningTitle,
                    body: l10n.masterPasswordWarningBody,
                  ),
                  const SizedBox(height: TalachabiSpace.md),
                  CheckboxListTile(
                    key: const Key('recovery_saved_checkbox'),
                    value: _confirmedSaved,
                    onChanged: (v) =>
                        setState(() => _confirmedSaved = v ?? false),
                    controlAffinity: ListTileControlAffinity.leading,
                    contentPadding: EdgeInsets.zero,
                    activeColor: c.primary,
                    checkColor: c.onPrimary,
                    title: Text(
                      l10n.recoveryKeySavedCheckbox,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: c.text,
                          ),
                    ),
                  ),
                  const SizedBox(height: TalachabiSpace.lg),
                  FilledButton(
                    key: const Key('recovery_continue_button'),
                    onPressed: _confirmedSaved ? _continue : null,
                    child: Text(l10n.continueLabel),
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
