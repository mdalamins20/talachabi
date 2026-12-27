import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../data/services/qr_pairing_service.dart';
import '../../../state/app_providers.dart';
import '../../core/theme/talachabi_colors.dart';
import '../../core/theme/talachabi_typography.dart';
import '../../core/widgets/talachabi_qr_view.dart';

/// WhatsApp-style QR Device Login widget shown on Desktop/Web/Extension onboarding
/// and inside Mobile's 3-line menu QR login screen.
///
/// Generates an ephemeral RAM-only X25519 keypair, displays the QR code, polls
/// the zero-knowledge Firestore relay every 2.5s, unseals the vault in RAM upon
/// mobile approval, and logs directly into the unlocked vault (no Gmail required!).
class QrLoginPanel extends ConsumerStatefulWidget {
  const QrLoginPanel({
    super.key,
    this.qrSize = 216,
    this.compact = false,
  });

  final double qrSize;
  final bool compact;

  @override
  ConsumerState<QrLoginPanel> createState() => _QrLoginPanelState();
}

class _QrLoginPanelState extends ConsumerState<QrLoginPanel> {
  QrPairingSession? _session;
  Timer? _pollTimer;
  Timer? _countdownTimer;
  int _remainingSeconds = QrPairingService.sessionTtl.inSeconds;
  bool _linking = false;
  bool _pollingInFlight = false;
  String? _statusError;

  @override
  void initState() {
    super.initState();
    _startFreshSession();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _countdownTimer?.cancel();
    _session?.dispose();
    super.dispose();
  }

  void _startFreshSession() {
    _pollTimer?.cancel();
    _countdownTimer?.cancel();
    _session?.dispose();

    final service = ref.read(qrPairingServiceProvider);
    final fresh = service.createSession();
    setState(() {
      _session = fresh;
      _remainingSeconds = QrPairingService.sessionTtl.inSeconds;
      _linking = false;
      _statusError = null;
    });

    if (!kIsWeb && Platform.environment.containsKey('FLUTTER_TEST')) {
      return;
    }

    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final s = _session;
      if (s == null) return;
      final left = s.expiresAtUtc.difference(DateTime.now().toUtc()).inSeconds;
      if (left <= 0) {
        _startFreshSession();
      } else {
        setState(() => _remainingSeconds = left);
      }
    });

    _pollTimer = Timer.periodic(const Duration(milliseconds: 2500), (_) {
      unawaited(_pollOnce());
    });
  }

  Future<void> _pollOnce() async {
    final session = _session;
    if (session == null || _linking || _pollingInFlight || !mounted) return;
    if (session.isExpired) {
      _startFreshSession();
      return;
    }
    _pollingInFlight = true;
    try {
      final transfer =
          await ref.read(qrPairingServiceProvider).pollOnce(session);
      if (!mounted) {
        transfer?.vaultKey?.dispose();
        return;
      }
      if (_statusError != null) {
        setState(() => _statusError = null);
      }
      if (transfer == null) return;
      _pollTimer?.cancel();
      _countdownTimer?.cancel();
      setState(() => _linking = true);
      await ref.read(vaultSessionProvider.notifier).completeQrLogin(transfer);
      if (mounted) {
        final router = GoRouter.maybeOf(context);
        if (router != null &&
            router.routerDelegate.currentConfiguration.uri.path == '/qr-login') {
          router.go('/unlock');
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _linking = false;
          _statusError = e is FormatException
              ? 'Invalid paired payload. Tap Refresh QR and scan again.'
              : 'Connection or decryption issue ($e). Retrying...';
        });
      }
    } finally {
      _pollingInFlight = false;
    }
  }

  Future<void> _copyCode() async {
    final uri = _session?.toQrUri();
    if (uri == null) return;
    await Clipboard.setData(ClipboardData(text: uri));
    if (!mounted) return;
    final isBn = Localizations.localeOf(context).languageCode == 'bn';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          isBn
              ? 'পেয়ারিং কোড কপি হয়েছে — মোবাইলের Link a Device-এ পেস্ট করুন'
              : 'Pairing code copied — paste in Mobile Settings → Link a Device',
        ),
      ),
    );
  }

  String _formatCountdown(int sec) {
    final m = (sec ~/ 60).toString();
    final s = (sec % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.tc;
    final isBn = Localizations.localeOf(context).languageCode == 'bn';
    final session = _session;

    return Container(
      padding: EdgeInsets.all(
        widget.compact ? TalachabiSpace.md : TalachabiSpace.lg,
      ),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: c.primary.withValues(alpha: 0.35)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(LucideIcons.qrCode, color: c.primary, size: 20),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  isBn
                      ? 'QR স্ক্যান করে লগইন করুন (Gmail লাগবে না)'
                      : 'Log in with QR Code (No Gmail needed)',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          ),
          const SizedBox(height: TalachabiSpace.xs),
          Text(
            isBn
                ? 'মোবাইলে Talachabi খুলুন → Settings → Link a Device (QR স্ক্যান)'
                : 'Open Talachabi on Mobile → Settings → Link a Device → Scan QR',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: c.textMuted,
                ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: TalachabiSpace.md),
          if (_linking)
            SizedBox(
              height: widget.qrSize,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  CircularProgressIndicator(color: c.primary),
                  const SizedBox(height: TalachabiSpace.md),
                  Text(
                    isBn
                        ? 'ভল্ট এনক্রিপ্টেড অবস্থায় রিসিভ হচ্ছে...'
                        : 'Receiving & unlocking encrypted vault...',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ],
              ),
            )
          else if (session != null)
            TalachabiQrView(
              key: const Key('qr_login_code_view'),
              data: session.toQrUri(),
              size: widget.qrSize,
            ),
          const SizedBox(height: TalachabiSpace.md),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: c.accent,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  isBn
                      ? 'স্ক্যানের অপেক্ষায়... (${_formatCountdown(_remainingSeconds)})'
                      : 'Waiting for mobile scan... (${_formatCountdown(_remainingSeconds)})',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: c.accent,
                        fontWeight: FontWeight.w600,
                      ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          if (_statusError != null) ...[
            const SizedBox(height: TalachabiSpace.xs),
            Text(
              _statusError!,
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: c.danger),
              textAlign: TextAlign.center,
            ),
          ],
          const SizedBox(height: TalachabiSpace.sm),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              OutlinedButton.icon(
                onPressed: _linking ? null : _startFreshSession,
                icon: const Icon(LucideIcons.refreshCw, size: 15),
                label: Text(isBn ? 'নতুন QR' : 'Refresh QR'),
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
              ),
              OutlinedButton.icon(
                onPressed: _linking ? null : _copyCode,
                icon: const Icon(LucideIcons.copy, size: 15),
                label: Text(isBn ? 'কোড কপি' : 'Copy Code'),
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Full-screen QR Login page launched from Mobile's 3-line menu on Login/Onboarding.
class QrLoginScreen extends StatelessWidget {
  const QrLoginScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final isBn = Localizations.localeOf(context).languageCode == 'bn';
    return Scaffold(
      appBar: AppBar(
        title: Text(
          isBn ? 'QR কোড দিয়ে লগইন' : 'Login with QR Code',
        ),
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(TalachabiSpace.lg),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: const QrLoginPanel(qrSize: 230),
            ),
          ),
        ),
      ),
    );
  }
}
