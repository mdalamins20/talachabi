import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:vault_model/vault_model.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../theme/talachabi_colors.dart';
import '../theme/talachabi_typography.dart';

/// Live RFC 6238 TOTP code card with circular countdown ring in `accent` (#2DD4BF)
/// (Spec Section 7.7). Ticks cleanly every second and disposes timer safely.
class TotpCodeCard extends StatefulWidget {
  const TotpCodeCard({
    super.key,
    required this.secretOrUri,
    required this.onCopyCode,
  });

  final String secretOrUri;
  final ValueChanged<String> onCopyCode;

  @override
  State<TotpCodeCard> createState() => _TotpCodeCardState();
}

class _TotpCodeCardState extends State<TotpCodeCard> {
  Timer? _timer;
  TotpCode? _current;

  @override
  void initState() {
    super.initState();
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _refresh());
  }

  @override
  void didUpdateWidget(covariant TotpCodeCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.secretOrUri != widget.secretOrUri) {
      _refresh();
    }
  }

  void _refresh() {
    final code = TotpGenerator.generateFromInput(widget.secretOrUri);
    if (mounted) {
      setState(() => _current = code);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final code = _current;
    if (code == null) return const SizedBox.shrink();

    final c = context.tc;
    final l10n = AppLocalizations.of(context);
    final ringColor = code.remainingSeconds <= 5 ? c.warning : c.accent;

    return RepaintBoundary(
      child: Card(
        key: const Key('totp_code_card'),
      child: Padding(
        padding: const EdgeInsets.all(TalachabiSpace.md),
        child: Row(
          children: [
            SizedBox(
              width: 40,
              height: 40,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  CircularProgressIndicator(
                    value: code.progress,
                    strokeWidth: 3.5,
                    backgroundColor: c.surface2,
                    color: ringColor,
                    strokeCap: StrokeCap.round,
                  ),
                  Text(
                    '${code.remainingSeconds}',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: ringColor,
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: TalachabiSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.totpCodeLabel,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    code.formatted,
                    key: const Key('totp_code_text'),
                    style: TalachabiTypography.passwordMono(c, fontSize: 22)
                        .copyWith(color: c.accent, fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            ),
            IconButton(
              key: const Key('totp_copy_button'),
              tooltip: l10n.copyTotp,
              icon: const Icon(LucideIcons.copy, size: 20),
              onPressed: () => widget.onCopyCode(code.code),
            ),
          ],
        ),
      ),
    ),
    );
  }
}
