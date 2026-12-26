import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../data/services/qr_pairing_service.dart';
import '../../../state/app_providers.dart';
import '../../core/theme/talachabi_colors.dart';
import '../../core/theme/talachabi_typography.dart';

/// Mobile-only Settings screen for scanning a Desktop / Web / Extension / 2nd Mobile QR
/// code and approving end-to-end encrypted login via X25519 sealed box.
class QrScannerScreen extends ConsumerStatefulWidget {
  const QrScannerScreen({super.key});

  @override
  ConsumerState<QrScannerScreen> createState() => _QrScannerScreenState();
}

class _QrScannerScreenState extends ConsumerState<QrScannerScreen> {
  final _manualController = TextEditingController();
  QrPairingRequest? _pendingRequest;
  bool _approving = false;
  bool _approvedSuccess = false;
  String? _error;

  @override
  void dispose() {
    _manualController.dispose();
    super.dispose();
  }

  Future<void> _openCameraScanner() async {
    setState(() => _error = null);
    final raw =
        await ref.read(qrPairingServiceProvider).scanQrWithNativeCamera();
    if (!mounted || raw == null || raw.trim().isEmpty) return;
    _handleScannedText(raw);
  }

  Future<void> _pasteAndParse() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final raw = data?.text?.trim();
    if (!mounted || raw == null || raw.isEmpty) return;
    _manualController.text = raw;
    _handleScannedText(raw);
  }

  void _handleScannedText(String raw) {
    final parsed = QrPairingRequest.tryParse(raw);
    final isBn = Localizations.localeOf(context).languageCode == 'bn';
    if (parsed == null) {
      setState(() {
        _pendingRequest = null;
        _error = isBn
            ? 'সঠিক Talachabi QR কোড পাওয়া যায়নি। আবার স্ক্যান করুন।'
            : 'Invalid Talachabi QR code. Please scan the QR shown on the other device.';
      });
      return;
    }
    HapticFeedback.mediumImpact();
    setState(() {
      _pendingRequest = parsed;
      _approvedSuccess = false;
      _error = null;
    });
  }

  Future<void> _approveDevice() async {
    final req = _pendingRequest;
    if (req == null || _approving) return;
    setState(() {
      _approving = true;
      _error = null;
    });
    final isBn = Localizations.localeOf(context).languageCode == 'bn';
    try {
      await ref.read(vaultSessionProvider.notifier).approveQrPairing(req);
      if (!mounted) return;
      HapticFeedback.heavyImpact();
      setState(() {
        _approving = false;
        _approvedSuccess = true;
        _pendingRequest = null;
        _manualController.clear();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isBn
                ? '✓ ${req.deviceLabel} সফলভাবে লগইন হয়েছে!'
                : '✓ ${req.deviceLabel} linked & logged in!',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _approving = false;
        _error = isBn
            ? 'ডিভাইস যুক্ত করতে সমস্যা হয়েছে। ইন্টারনেট চেক করে আবার চেষ্টা করুন।'
            : 'Could not link device. Check your internet connection and retry.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.tc;
    final isBn = Localizations.localeOf(context).languageCode == 'bn';
    final req = _pendingRequest;

    return Scaffold(
      appBar: AppBar(
        title: Text(isBn ? 'ডিভাইস যুক্ত করুন (QR স্ক্যান)' : 'Link a Device'),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(TalachabiSpace.lg),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.all(TalachabiSpace.lg),
                    decoration: BoxDecoration(
                      color: c.surface,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: c.primary.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Column(
                      children: [
                        Container(
                          width: 68,
                          height: 68,
                          decoration: BoxDecoration(
                            color: c.primary.withValues(alpha: 0.14),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: c.primary.withValues(alpha: 0.45),
                            ),
                          ),
                          child: Icon(
                            LucideIcons.scanLine,
                            size: 32,
                            color: c.primary,
                          ),
                        ),
                        const SizedBox(height: TalachabiSpace.md),
                        Text(
                          isBn
                              ? 'অন্য ডিভাইসের QR কোড স্ক্যান করুন'
                              : 'Scan QR Code on Your Other Device',
                          style: Theme.of(context).textTheme.titleLarge,
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: TalachabiSpace.xs),
                        Text(
                          isBn
                              ? 'ডেস্কটপ, ওয়েব অ্যাপ, ক্রোম এক্সটেনশন বা অন্য মোবাইলে Gmail ছাড়াই নিরাপদে লগইন করতে QR স্ক্যান করুন। X25519 এন্ড-টু-এন্ড এনক্রিপ্টেড।'
                              : 'Log into Desktop, Web Vault, Chrome Extension, or another phone without Gmail. End-to-end encrypted with libsodium X25519.',
                          style: Theme.of(context).textTheme.bodyMedium,
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: TalachabiSpace.lg),
                        FilledButton.icon(
                          key: const Key('qr_open_camera_button'),
                          onPressed: _approving ? null : _openCameraScanner,
                          icon: const Icon(LucideIcons.camera, size: 20),
                          label: Text(
                            isBn ? 'ক্যামেরা দিয়ে QR স্ক্যান করুন' : 'Scan QR with Camera',
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (req != null) ...[
                    const SizedBox(height: TalachabiSpace.lg),
                    Container(
                      padding: const EdgeInsets.all(TalachabiSpace.md),
                      decoration: BoxDecoration(
                        color: c.surface,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: c.accent, width: 1.5),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Icon(LucideIcons.monitorSmartphone,
                                  color: c.accent, size: 22),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      isBn
                                          ? 'নতুন ডিভাইস নিশ্চিত করুন'
                                          : 'Confirm Device Login',
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium
                                          ?.copyWith(color: c.accent),
                                    ),
                                    Text(
                                      req.deviceLabel,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodyMedium,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: TalachabiSpace.sm),
                          Text(
                            isBn
                                ? 'অনুমোদন দিলে আপনার এনক্রিপ্টেড ভল্টটি X25519 দিয়ে সিল করে এই ডিভাইসে আনলক হয়ে যাবে।'
                                : 'Approving will send your vault sealed with X25519 and unlock Talachabi on this device.',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          const SizedBox(height: TalachabiSpace.md),
                          Row(
                            children: [
                              Expanded(
                                child: FilledButton.icon(
                                  key: const Key('qr_approve_device_button'),
                                  onPressed: _approving ? null : _approveDevice,
                                  icon: _approving
                                      ? SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: c.onPrimary,
                                          ),
                                        )
                                      : const Icon(LucideIcons.shieldCheck,
                                          size: 18),
                                  label: Text(
                                    isBn
                                        ? 'অনুমোদন ও লগইন করুন'
                                        : 'Approve & Log In',
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              OutlinedButton(
                                onPressed: _approving
                                    ? null
                                    : () =>
                                        setState(() => _pendingRequest = null),
                                child: Text(isBn ? 'বাতিল' : 'Cancel'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (_approvedSuccess) ...[
                    const SizedBox(height: TalachabiSpace.md),
                    Container(
                      padding: const EdgeInsets.all(TalachabiSpace.md),
                      decoration: BoxDecoration(
                        color: c.success.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: c.success.withValues(alpha: 0.45),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(LucideIcons.circleCheck, color: c.success),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              isBn
                                  ? 'ডিভাইসটি সফলভাবে যুক্ত হয়েছে! কয়েক সেকেন্ডের মধ্যে ওখানে ভল্ট খুলে যাবে।'
                                  : 'Device linked! Your vault will open automatically on the other screen.',
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(color: c.success),
                            ),
                          ),
                          TextButton(
                            onPressed: () => context.pop(),
                            child: Text(isBn ? 'সম্পন্ন' : 'Done'),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: TalachabiSpace.md),
                    Text(
                      _error!,
                      style: Theme.of(context)
                          .textTheme
                          .bodySmall
                          ?.copyWith(color: c.danger),
                      textAlign: TextAlign.center,
                    ),
                  ],
                  const SizedBox(height: TalachabiSpace.lg),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(TalachabiSpace.md),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  isBn
                                      ? 'অথবা পেয়ারিং কোড পেস্ট করুন'
                                      : 'Or paste pairing code',
                                  style: Theme.of(context).textTheme.labelLarge,
                                ),
                              ),
                              TextButton.icon(
                                onPressed: _approving ? null : _pasteAndParse,
                                icon: const Icon(LucideIcons.clipboardPaste,
                                    size: 16),
                                label: Text(isBn ? 'পেস্ট' : 'Paste'),
                              ),
                            ],
                          ),
                          const SizedBox(height: TalachabiSpace.xs),
                          TextField(
                            key: const Key('qr_manual_code_field'),
                            controller: _manualController,
                            style: TalachabiTypography.passwordMono(c,
                                fontSize: 12),
                            decoration: InputDecoration(
                              hintText: 'talachabi://pair?v=1&s=...',
                              suffixIcon: IconButton(
                                icon: const Icon(LucideIcons.arrowRight,
                                    size: 18),
                                onPressed: () =>
                                    _handleScannedText(_manualController.text),
                              ),
                            ),
                            onSubmitted: _handleScannedText,
                          ),
                        ],
                      ),
                    ),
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
