import 'dart:async';

import 'package:core_crypto/core_crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../domain/models/password_strength.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../../state/app_providers.dart';
import '../../core/theme/talachabi_colors.dart';
import '../../core/theme/talachabi_typography.dart';
import '../../core/widgets/strength_meter_bar.dart';

/// Reusable CSPRNG generator panel used on the Generator tab and inside
/// the Add/Edit Login inline bottom sheet (Spec Section 7.8 & 7.9).
class GeneratorPanel extends ConsumerStatefulWidget {
  const GeneratorPanel({
    super.key,
    this.onUsePassword,
  });

  /// When non-null, renders the primary "Use this password" button.
  final ValueChanged<String>? onUsePassword;

  @override
  ConsumerState<GeneratorPanel> createState() => _GeneratorPanelState();
}

class _GeneratorPanelState extends ConsumerState<GeneratorPanel> {
  bool _isPassphrase = false;
  PasswordGenOptions _pwOptions = const PasswordGenOptions(length: 20);
  PassphraseGenOptions _phraseOptions = const PassphraseGenOptions(wordCount: 5);
  String _generated = '';
  PasswordStrengthResult _strength = PasswordStrengthResult.empty;
  double _regenTurns = 0;
  bool _copiedFlash = false;
  Timer? _copiedTimer;

  @override
  void initState() {
    super.initState();
    _generateSync();
  }

  @override
  void dispose() {
    _copiedTimer?.cancel();
    super.dispose();
  }

  /// Generates a fresh CSPRNG secret + O(1) cryptographic strength in < 0.05 ms
  /// without blocking the UI thread or invoking redundant dictionary scans.
  void _generateSync() {
    final gen = ref.read(coreCryptoProvider).passwordGenerator;
    if (_isPassphrase) {
      _generated = gen.generatePassphrase(_phraseOptions);
      _strength = PasswordStrengthEvaluator.evaluateGeneratedPassphrase(
        _phraseOptions,
      );
    } else {
      _generated = gen.generatePassword(_pwOptions);
      _strength = PasswordStrengthEvaluator.evaluateGeneratedPassword(
        _pwOptions,
      );
    }
  }

  void _regenerate() {
    HapticFeedback.lightImpact();
    setState(() {
      _regenTurns += 0.5;
      _copiedFlash = false;
      _generateSync();
    });
  }

  /// Builds syntax-colored spans (letters = text, digits = teal accent, symbols = brass gold).
  List<TextSpan> _buildColoredSecretSpans(String secret, TalachabiColors c) {
    final baseStyle = TalachabiTypography.passwordMono(c, fontSize: 19);
    if (secret.isEmpty) return const [];
    final spans = <TextSpan>[];
    final buf = StringBuffer();
    Color? currentColor;

    Color colorForCodeUnit(int code) {
      if (code >= 48 && code <= 57) return c.accent; // 0-9
      final isUpper = code >= 65 && code <= 90;
      final isLower = code >= 97 && code <= 122;
      if (isUpper || isLower) return c.text;
      return c.primary; // symbols / separators
    }

    for (final code in secret.codeUnits) {
      final col = colorForCodeUnit(code);
      if (currentColor != null && col != currentColor) {
        spans.add(
          TextSpan(
            text: buf.toString(),
            style: baseStyle.copyWith(color: currentColor),
          ),
        );
        buf.clear();
      }
      currentColor = col;
      buf.writeCharCode(code);
    }
    if (buf.isNotEmpty) {
      spans.add(
        TextSpan(
          text: buf.toString(),
          style: baseStyle.copyWith(color: currentColor),
        ),
      );
    }
    return spans;
  }

  void _updatePasswordOptions(PasswordGenOptions nextOptions) {
    setState(() {
      _pwOptions = nextOptions;
      _generateSync();
    });
  }

  void _updatePassphraseOptions(PassphraseGenOptions nextOptions) {
    setState(() {
      _phraseOptions = nextOptions;
      _generateSync();
    });
  }

  Future<void> _copy() async {
    if (_generated.isEmpty) return;
    HapticFeedback.lightImpact();
    final l10n = AppLocalizations.of(context);
    final timeout = ref.read(settingsProvider).clipboardTimeoutSeconds;
    await ref.read(platformSecurityProvider).copySensitive(
          _generated,
          clearAfterSeconds: timeout,
        );
    if (!mounted) return;
    _copiedTimer?.cancel();
    setState(() => _copiedFlash = true);
    _copiedTimer = Timer(const Duration(milliseconds: 1600), () {
      if (mounted) setState(() => _copiedFlash = false);
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(l10n.copiedSensitiveNotice(timeout))),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.tc;
    final l10n = AppLocalizations.of(context);
    final strength = _strength;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Monospaced syntax-colored preview card isolated in RepaintBoundary for 120 FPS slider scrubbing.
        RepaintBoundary(
          child: Container(
            padding: const EdgeInsets.all(TalachabiSpace.md),
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: c.primary.withValues(alpha: 0.28),
              ),
              boxShadow: [
                BoxShadow(
                  color: c.primary.withValues(alpha: 0.07),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: TalachabiSpace.sm,
                    vertical: TalachabiSpace.md,
                  ),
                  decoration: BoxDecoration(
                    color: c.surface2,
                    borderRadius: BorderRadius.circular(
                      TalachabiSpace.radiusCard,
                    ),
                    border: Border.all(color: c.border),
                  ),
                  child: SelectableText.rich(
                    TextSpan(children: _buildColoredSecretSpans(_generated, c)),
                    key: const Key('generator_preview_text'),
                    textAlign: TextAlign.center,
                  ),
                ),
                const SizedBox(height: TalachabiSpace.md),
                StrengthMeterBar(result: strength, showDetails: false),
                const SizedBox(height: TalachabiSpace.md),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const Key('generator_regenerate_button'),
                        onPressed: _regenerate,
                        icon: AnimatedRotation(
                          turns: reduceMotion ? 0 : _regenTurns,
                          duration: const Duration(milliseconds: 260),
                          curve: Curves.easeOutCubic,
                          child: const Icon(LucideIcons.refreshCw, size: 18),
                        ),
                        label: Text(l10n.regenerate),
                      ),
                    ),
                    const SizedBox(width: TalachabiSpace.xs),
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const Key('generator_copy_button'),
                        onPressed: _copy,
                        style: _copiedFlash
                            ? OutlinedButton.styleFrom(
                                foregroundColor: c.success,
                                side: BorderSide(color: c.success),
                              )
                            : null,
                        icon: Icon(
                          _copiedFlash ? LucideIcons.check : LucideIcons.copy,
                          size: 18,
                        ),
                        label: Text(_copiedFlash ? l10n.copied : l10n.copy),
                      ),
                    ),
                  ],
                ),
                if (widget.onUsePassword != null) ...[
                  const SizedBox(height: TalachabiSpace.sm),
                  FilledButton(
                    key: const Key('generator_use_button'),
                    onPressed: _generated.isEmpty
                        ? null
                        : () => widget.onUsePassword!(_generated),
                    child: Text(l10n.useThisPassword),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: TalachabiSpace.md),
        SegmentedButton<bool>(
          segments: [
            ButtonSegment<bool>(
              value: false,
              label: Text(l10n.modePassword),
              icon: const Icon(LucideIcons.keyRound, size: 16),
            ),
            ButtonSegment<bool>(
              value: true,
              label: Text(l10n.modePassphrase),
              icon: const Icon(LucideIcons.wholeWord, size: 16),
            ),
          ],
          selected: {_isPassphrase},
          onSelectionChanged: (sel) {
            final nextMode = sel.first;
            if (nextMode == _isPassphrase) return;
            setState(() {
              _isPassphrase = nextMode;
              _generateSync();
            });
          },
        ),
        const SizedBox(height: TalachabiSpace.md),
        if (!_isPassphrase) ...[
          _buildPasswordControls(context, l10n),
        ] else ...[
          _buildPassphraseControls(context, l10n),
        ],
      ],
    );
  }

  Widget _buildPasswordControls(BuildContext context, AppLocalizations l10n) {
    final c = context.tc;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(TalachabiSpace.md),
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  l10n.lengthLabel,
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                Text(
                  '${_pwOptions.length}',
                  style: TalachabiTypography.passwordMono(c, fontSize: 16)
                      .copyWith(color: c.primary),
                ),
              ],
            ),
            Slider(
              value: _pwOptions.length.toDouble(),
              min: 8,
              max: 128,
              divisions: 120,
              activeColor: c.primary,
              onChanged: (v) {
                final nextLen = v.round();
                if (nextLen == _pwOptions.length) return;
                _updatePasswordOptions(_pwOptions.copyWith(length: nextLen));
              },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.includeUppercase),
              value: _pwOptions.uppercase,
              onChanged: (v) =>
                  _updatePasswordOptions(_pwOptions.copyWith(uppercase: v)),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.includeLowercase),
              value: _pwOptions.lowercase,
              onChanged: (v) =>
                  _updatePasswordOptions(_pwOptions.copyWith(lowercase: v)),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.includeNumbers),
              value: _pwOptions.digits,
              onChanged: (v) =>
                  _updatePasswordOptions(_pwOptions.copyWith(digits: v)),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.includeSymbols),
              value: _pwOptions.symbols,
              onChanged: (v) =>
                  _updatePasswordOptions(_pwOptions.copyWith(symbols: v)),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.avoidAmbiguous),
              value: _pwOptions.avoidAmbiguous,
              onChanged: (v) => _updatePasswordOptions(
                _pwOptions.copyWith(avoidAmbiguous: v),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPassphraseControls(BuildContext context, AppLocalizations l10n) {
    final c = context.tc;
    const separators = ['-', '.', '_', ' '];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(TalachabiSpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  l10n.wordsLabel,
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                Text(
                  '${_phraseOptions.wordCount}',
                  style: TalachabiTypography.passwordMono(c, fontSize: 16)
                      .copyWith(color: c.primary),
                ),
              ],
            ),
            Slider(
              value: _phraseOptions.wordCount.toDouble(),
              min: 3,
              max: 10,
              divisions: 7,
              activeColor: c.primary,
              onChanged: (v) {
                final nextWords = v.round();
                if (nextWords == _phraseOptions.wordCount) return;
                _updatePassphraseOptions(
                  _phraseOptions.copyWith(wordCount: nextWords),
                );
              },
            ),
            Text(
              l10n.separatorLabel,
              style: Theme.of(context).textTheme.labelLarge,
            ),
            const SizedBox(height: TalachabiSpace.xs),
            Wrap(
              spacing: TalachabiSpace.xs,
              children: [
                for (final sep in separators)
                  ChoiceChip(
                    label: Text(sep == ' ' ? 'Space' : sep),
                    selected: _phraseOptions.separator == sep,
                    onSelected: (_) {
                      if (_phraseOptions.separator == sep) return;
                      _updatePassphraseOptions(
                        _phraseOptions.copyWith(separator: sep),
                      );
                    },
                  ),
              ],
            ),
            const SizedBox(height: TalachabiSpace.xs),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.capitalizeWords),
              value: _phraseOptions.capitalize,
              onChanged: (v) => _updatePassphraseOptions(
                _phraseOptions.copyWith(capitalize: v),
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.includeNumberInPassphrase),
              value: _phraseOptions.includeNumber,
              onChanged: (v) => _updatePassphraseOptions(
                _phraseOptions.copyWith(includeNumber: v),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Dedicated Generator tab screen (Spec Section 7.9).
class GeneratorScreen extends StatelessWidget {
  const GeneratorScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.generatorTitle)),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(TalachabiSpace.md),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: const GeneratorPanel(),
            ),
          ),
        ),
      ),
    );
  }
}
