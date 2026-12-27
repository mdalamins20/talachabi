import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../data/services/qr_pairing_service.dart';
import '../../../state/app_providers.dart';
import '../../core/theme/talachabi_colors.dart';
import '../../core/theme/talachabi_typography.dart';

/// Mobile-only Settings screen for:
/// 1) Scanning a Desktop / Web / Chrome Extension / 2nd Mobile QR code (or pasting its code)
/// 2) Viewing all active linked devices (max 4 simultaneous linked devices)
/// 3) Remotely logging out any linked device (or all devices) directly from this phone.
class QrScannerScreen extends ConsumerStatefulWidget {
  const QrScannerScreen({super.key});

  @override
  ConsumerState<QrScannerScreen> createState() => _QrScannerScreenState();
}

class _QrScannerScreenState extends ConsumerState<QrScannerScreen> {
  final _manualController = TextEditingController();
  List<LinkedDeviceRecord> _linkedDevices = const [];
  bool _loadingDevices = true;
  bool _approving = false;
  bool _dialogOpen = false;
  bool _showOpenSettingsButton = false;
  String? _revokingDeviceId;
  String? _successDevice;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadLinkedDevices();
  }

  @override
  void dispose() {
    _manualController.dispose();
    super.dispose();
  }

  Future<void> _loadLinkedDevices() async {
    final devices =
        await ref.read(qrPairingServiceProvider).loadLinkedDevices();
    if (!mounted) return;
    setState(() {
      _linkedDevices = devices;
      _loadingDevices = false;
    });
  }

  bool get _atDeviceLimit =>
      _linkedDevices.length >= QrPairingService.maxLinkedDevices;

  Future<void> _openCameraScanner() async {
    final isBn = Localizations.localeOf(context).languageCode == 'bn';
    if (_atDeviceLimit) {
      setState(() {
        _showOpenSettingsButton = false;
        _error = isBn
            ? 'সর্বোচ্চ ৪টি ডিভাইস একসাথে যুক্ত রাখা যাবে। নতুন ডিভাইস যুক্ত করতে নিচের তালিকা থেকে একটি ডিভাইস লগআউট করুন।'
            : 'Maximum 4 linked devices reached. Log out a device below before linking a new one.';
      });
      return;
    }

    setState(() {
      _error = null;
      _showOpenSettingsButton = false;
      _successDevice = null;
    });
    final sessionNotifier = ref.read(vaultSessionProvider.notifier);
    sessionNotifier.suspendAutoLock();
    try {
      final raw =
          await ref.read(qrPairingServiceProvider).scanQrWithNativeCamera();
      if (!mounted || raw == null || raw.trim().isEmpty) return;
      await _handleScannedText(raw);
    } on QrScannerException catch (e) {
      if (!mounted) return;
      final bn = Localizations.localeOf(context).languageCode == 'bn';
      setState(() {
        _showOpenSettingsButton = e.isPermissionError;
        _error = e.isPermissionError
            ? (bn
                ? 'QR স্ক্যান করতে ক্যামেরা পারমিশন প্রয়োজন। নিচের বাটনে চাপ দিয়ে App Settings থেকে Camera চালু করুন।'
                : 'Camera permission is required to scan QR codes. Tap Open App Settings below to allow Camera.')
            : (bn
                ? 'ক্যামেরা স্ক্যানার চালু হয়নি (${e.message})। নিচে পেয়ারিং কোড পেস্ট করেও লগইন করতে পারবেন।'
                : 'Camera scanner unavailable (${e.message}). You can paste the pairing code below instead.');
      });
    } catch (e) {
      if (!mounted) return;
      final bn = Localizations.localeOf(context).languageCode == 'bn';
      setState(() {
        _showOpenSettingsButton = false;
        _error = bn
            ? 'ক্যামেরা স্ক্যানার চালু হয়নি ($e)। নিচে পেয়ারিং কোড পেস্ট করেও লগইন করতে পারবেন।'
            : 'Camera scanner unavailable ($e). You can paste the pairing code below instead.';
      });
    } finally {
      sessionNotifier.resumeAutoLock();
    }
  }

  Future<void> _pasteAndParse() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    final raw = data?.text?.trim();
    final isBn = Localizations.localeOf(context).languageCode == 'bn';
    if (raw == null || raw.isEmpty) {
      setState(() {
        _showOpenSettingsButton = false;
        _error = isBn
            ? 'ক্লিপবোর্ডে কোনো কোড নেই। অন্য ডিভাইস থেকে "Copy Code" চাপুন।'
            : 'Clipboard is empty. Tap "Copy Code" on the other device first.';
      });
      return;
    }
    _manualController.text = raw;
    await _handleScannedText(raw);
  }

  Future<void> _handleScannedText(String raw) async {
    if (_dialogOpen || _approving) return;
    final isBn = Localizations.localeOf(context).languageCode == 'bn';

    if (_atDeviceLimit) {
      setState(() {
        _showOpenSettingsButton = false;
        _error = isBn
            ? 'সর্বোচ্চ ৪টি ডিভাইস একসাথে লগইন রাখা যাবে। নিচের তালিকা থেকে একটি ডিভাইস লগআউট করুন।'
            : 'Maximum 4 linked devices reached. Log out one device below first.';
      });
      return;
    }

    final parsed = QrPairingRequest.tryParse(raw);
    if (parsed == null) {
      setState(() {
        _showOpenSettingsButton = false;
        _error = isBn
            ? 'সঠিক Talachabi QR কোড পাওয়া যায়নি। আবার স্ক্যান বা কপি করে পেস্ট করুন।'
            : 'Invalid Talachabi QR code. Scan or copy the exact code from the other device.';
      });
      return;
    }

    FocusScope.of(context).unfocus();
    HapticFeedback.mediumImpact();
    setState(() {
      _error = null;
      _showOpenSettingsButton = false;
      _successDevice = null;
      _dialogOpen = true;
    });

    final approved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) {
        final c = dialogCtx.tc;
        return AlertDialog(
          title: Row(
            children: [
              Icon(LucideIcons.monitorSmartphone, color: c.accent, size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  isBn ? 'নতুন ডিভাইস লগইন অনুমোদন' : 'Approve Device Login',
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.all(TalachabiSpace.sm),
                decoration: BoxDecoration(
                  color: c.surface2,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: c.border),
                ),
                child: Text(
                  parsed.deviceLabel,
                  style: Theme.of(dialogCtx).textTheme.titleMedium?.copyWith(
                        color: c.primary,
                        fontWeight: FontWeight.w700,
                      ),
                  textAlign: TextAlign.center,
                ),
              ),
              const SizedBox(height: TalachabiSpace.sm),
              Text(
                isBn
                    ? 'অনুমোদন দিলে আপনার এনক্রিপ্টেড ভল্টটি এই ডিভাইসে চলে যাবে (${_linkedDevices.length + 1}/৪ ডিভাইস)। এরপর সেখানে মাস্টার পাসওয়ার্ড দিলেই সব পাসওয়ার্ড খুলে যাবে।'
                    : 'Approving sends your encrypted vault to this device (${_linkedDevices.length + 1}/4). Enter your Master Password there to unlock.',
                style: Theme.of(dialogCtx).textTheme.bodySmall,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(false),
              child: Text(isBn ? 'বাতিল' : 'Cancel'),
            ),
            FilledButton.icon(
              key: const Key('qr_approve_device_button'),
              onPressed: () => Navigator.of(dialogCtx).pop(true),
              icon: const Icon(LucideIcons.shieldCheck, size: 18),
              label: Text(isBn ? 'অনুমোদন ও লগইন' : 'Approve & Log In'),
            ),
          ],
        );
      },
    );

    if (!mounted) return;
    setState(() => _dialogOpen = false);
    if (approved == true) {
      await _approveDevice(parsed);
    }
  }

  Future<void> _approveDevice(QrPairingRequest req) async {
    setState(() {
      _approving = true;
      _error = null;
      _showOpenSettingsButton = false;
    });
    final isBn = Localizations.localeOf(context).languageCode == 'bn';
    try {
      final updatedDevices = await ref
          .read(vaultSessionProvider.notifier)
          .approveQrPairing(req);
      if (!mounted) return;
      HapticFeedback.heavyImpact();
      setState(() {
        _approving = false;
        _linkedDevices = updatedDevices;
        _successDevice = req.deviceLabel;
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
      final isLimit = e.toString().contains('device_limit_reached');
      setState(() {
        _approving = false;
        _error = isLimit
            ? (isBn
                ? 'সর্বোচ্চ ৪টি ডিভাইস একসাথে লগইন রাখা যাবে। নিচের তালিকা থেকে একটি ডিভাইস লগআউট করুন।'
                : 'Maximum 4 linked devices reached. Log out a device below first.')
            : (isBn
                ? 'ডিভাইস যুক্ত করতে ব্যর্থ: $e'
                : 'Failed to link device: $e');
      });
    }
  }

  Future<void> _revokeDevice(LinkedDeviceRecord device) async {
    final isBn = Localizations.localeOf(context).languageCode == 'bn';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: Text(isBn ? 'ডিভাইস লগআউট করবেন?' : 'Log out this device?'),
        content: Text(
          isBn
              ? '${device.deviceLabel}-এ থাকা তালাচাবি সেশন সাথে সাথে লগআউট ও লোকাল ভল্ট মুছে ফেলা হবে।'
              : 'This will immediately log out ${device.deviceLabel} and wipe its linked session.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: Text(isBn ? 'বাতিল' : 'Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: dialogCtx.tc.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: Text(isBn ? 'লগআউট করুন' : 'Log Out'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _revokingDeviceId = device.deviceId;
      _error = null;
    });
    try {
      final updated = await ref
          .read(qrPairingServiceProvider)
          .revokeLinkedDevice(device.deviceId);
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      setState(() {
        _linkedDevices = updated;
        _revokingDeviceId = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isBn
                ? '✓ ${device.deviceLabel} লগআউট করা হয়েছে।'
                : '✓ ${device.deviceLabel} logged out remotely.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _revokingDeviceId = null;
        _error = isBn
            ? 'লগআউট করতে সমস্যা হয়েছে: $e'
            : 'Failed to log out device: $e';
      });
    }
  }

  Future<void> _revokeAllDevices() async {
    final isBn = Localizations.localeOf(context).languageCode == 'bn';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: Text(
          isBn ? 'সব ডিভাইস লগআউট করবেন?' : 'Log out all linked devices?',
        ),
        content: Text(
          isBn
              ? 'যুক্ত থাকা সব ${_linkedDevices.length}টি ডিভাইস থেকে তালাচাবি লগআউট হয়ে যাবে।'
              : 'All ${_linkedDevices.length} linked devices will be logged out remotely.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: Text(isBn ? 'বাতিল' : 'Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: dialogCtx.tc.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: Text(isBn ? 'সব লগআউট করুন' : 'Log Out All'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _revokingDeviceId = '__all__';
      _error = null;
    });
    try {
      final service = ref.read(qrPairingServiceProvider);
      var latest = _linkedDevices;
      try {
        for (final d in List<LinkedDeviceRecord>.from(_linkedDevices)) {
          latest = await service.revokeLinkedDevice(d.deviceId);
        }
      } finally {
        if (mounted) {
          setState(() => _linkedDevices = latest);
        }
      }
      if (!mounted) return;
      setState(() {
        _revokingDeviceId = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isBn
                ? '✓ সব লিংক করা ডিভাইস লগআউট হয়েছে।'
                : '✓ All linked devices logged out.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _revokingDeviceId = null;
        _error = isBn
            ? 'সব ডিভাইস লগআউট করতে সমস্যা হয়েছে: $e'
            : 'Failed to log out all devices: $e';
      });
    }
  }

  IconData _deviceIcon(String label) {
    final lower = label.toLowerCase();
    if (lower.contains('chrome') || lower.contains('extension')) {
      return LucideIcons.blocks;
    }
    if (lower.contains('web')) return LucideIcons.globe;
    if (lower.contains('android') ||
        lower.contains('iphone') ||
        lower.contains('phone')) {
      return LucideIcons.smartphone;
    }
    return LucideIcons.monitor;
  }

  String _formatLinkedTime(int epochSec) {
    if (epochSec <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(
      epochSec * 1000,
      isUtc: true,
    ).toLocal();
    final mm = dt.month.toString().padLeft(2, '0');
    final dd = dt.day.toString().padLeft(2, '0');
    final hh = dt.hour.toString().padLeft(2, '0');
    final min = dt.minute.toString().padLeft(2, '0');
    return '${dt.year}-$mm-$dd $hh:$min';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.tc;
    final isBn = Localizations.localeOf(context).languageCode == 'bn';
    final count = _linkedDevices.length;

    return Scaffold(
      appBar: AppBar(
        title: Text(isBn ? 'ডিভাইস যুক্ত করুন (QR)' : 'Linked Devices'),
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
                  if (_approving) ...[
                    Container(
                      padding: const EdgeInsets.all(TalachabiSpace.md),
                      margin: const EdgeInsets.only(bottom: TalachabiSpace.md),
                      decoration: BoxDecoration(
                        color: c.primary.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: c.primary.withValues(alpha: 0.45),
                        ),
                      ),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: c.primary,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              isBn
                                  ? 'এনক্রিপ্টেড ভল্ট পাঠানো হচ্ছে...'
                                  : 'Sending X25519 encrypted vault...',
                              style: Theme.of(context)
                                  .textTheme
                                  .bodyMedium
                                  ?.copyWith(color: c.primary),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (_successDevice != null) ...[
                    Container(
                      padding: const EdgeInsets.all(TalachabiSpace.md),
                      margin: const EdgeInsets.only(bottom: TalachabiSpace.md),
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
                                  ? '✓ $_successDevice যুক্ত হয়েছে! এবার ওই ডিভাইসে মাস্টার পাসওয়ার্ড দিন, সব ডেটা চলে আসবে।'
                                  : '✓ $_successDevice linked! Enter your Master Password on that device to unlock your vault.',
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
                    Container(
                      padding: const EdgeInsets.all(TalachabiSpace.sm),
                      margin: const EdgeInsets.only(bottom: TalachabiSpace.md),
                      decoration: BoxDecoration(
                        color: c.danger.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: c.danger.withValues(alpha: 0.45),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            _error!,
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(color: c.danger),
                          ),
                          if (_showOpenSettingsButton) ...[
                            const SizedBox(height: TalachabiSpace.xs),
                            OutlinedButton.icon(
                              onPressed: () => ref
                                  .read(qrPairingServiceProvider)
                                  .openAppSettings(),
                              icon: const Icon(LucideIcons.settings, size: 16),
                              label: Text(
                                isBn
                                    ? 'App Settings খুলুন (Camera অন করুন)'
                                    : 'Open App Settings (Allow Camera)',
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                  Container(
                    padding: const EdgeInsets.all(TalachabiSpace.lg),
                    decoration: BoxDecoration(
                      color: c.surface,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: (_atDeviceLimit ? c.warning : c.primary)
                            .withValues(alpha: 0.35),
                      ),
                    ),
                    child: Column(
                      children: [
                        Container(
                          width: 64,
                          height: 64,
                          decoration: BoxDecoration(
                            color: c.primary.withValues(alpha: 0.14),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: c.primary.withValues(alpha: 0.45),
                            ),
                          ),
                          child: Icon(
                            LucideIcons.scanLine,
                            size: 30,
                            color: c.primary,
                          ),
                        ),
                        const SizedBox(height: TalachabiSpace.md),
                        Text(
                          isBn
                              ? 'অন্য ডিভাইসের QR কোড স্ক্যান করুন'
                              : 'Link a New Device',
                          style: Theme.of(context).textTheme.titleLarge,
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: TalachabiSpace.xs),
                        Text(
                          isBn
                              ? 'একসাথে সর্বোচ্চ ৪টি ডিভাইস (Desktop, Web, Chrome Extension) লগইন রাখা যাবে ($count/৪ যুক্ত)।'
                              : 'Link up to 4 devices simultaneously across Desktop, Web, and Chrome Extension ($count/4 active).',
                          style: Theme.of(context).textTheme.bodyMedium,
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: TalachabiSpace.lg),
                        FilledButton.icon(
                          key: const Key('qr_open_camera_button'),
                          onPressed: (_approving || _atDeviceLimit)
                              ? null
                              : _openCameraScanner,
                          icon: const Icon(LucideIcons.camera, size: 20),
                          label: Text(
                            _atDeviceLimit
                                ? (isBn
                                    ? 'সর্বোচ্চ ৪/৪ ডিভাইস পূর্ণ'
                                    : 'Limit Reached (4/4 Devices)')
                                : (isBn
                                    ? 'ক্যামেরা দিয়ে QR স্ক্যান করুন'
                                    : 'Scan QR with Camera'),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: TalachabiSpace.lg),
                  // Active Linked Devices Section (Max 4 + Remote Logout)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(TalachabiSpace.md),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Icon(
                                LucideIcons.monitorSmartphone,
                                size: 18,
                                color: c.accent,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  isBn
                                      ? 'লগইন করা ডিভাইস ($count / ${QrPairingService.maxLinkedDevices})'
                                      : 'Linked Devices ($count / ${QrPairingService.maxLinkedDevices})',
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium
                                      ?.copyWith(fontWeight: FontWeight.w700),
                                ),
                              ),
                              if (count >= 2)
                                TextButton(
                                  onPressed: _revokingDeviceId != null
                                      ? null
                                      : _revokeAllDevices,
                                  child: Text(
                                    isBn ? 'সব লগআউট' : 'Log out all',
                                    style: TextStyle(color: c.danger),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: TalachabiSpace.xs),
                          if (_loadingDevices)
                            const Padding(
                              padding: EdgeInsets.all(TalachabiSpace.md),
                              child: Center(
                                child: CircularProgressIndicator(strokeWidth: 2),
                              ),
                            )
                          else if (_linkedDevices.isEmpty)
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                vertical: TalachabiSpace.sm,
                              ),
                              child: Text(
                                isBn
                                    ? 'এখনো কোনো ডিভাইস QR দিয়ে যুক্ত করা হয়নি।'
                                    : 'No devices linked via QR yet.',
                                style: Theme.of(context)
                                    .textTheme
                                    .bodySmall
                                    ?.copyWith(color: c.textMuted),
                              ),
                            )
                          else
                            for (var i = 0; i < _linkedDevices.length; i++) ...[
                              if (i > 0) const Divider(),
                              Builder(
                                builder: (ctx) {
                                  final dev = _linkedDevices[i];
                                  final busyThis =
                                      _revokingDeviceId == dev.deviceId ||
                                          _revokingDeviceId == '__all__';
                                  return ListTile(
                                    contentPadding: EdgeInsets.zero,
                                    leading: CircleAvatar(
                                      backgroundColor:
                                          c.accent.withValues(alpha: 0.14),
                                      child: Icon(
                                        _deviceIcon(dev.deviceLabel),
                                        size: 18,
                                        color: c.accent,
                                      ),
                                    ),
                                    title: Text(
                                      dev.deviceLabel,
                                      style: Theme.of(ctx)
                                          .textTheme
                                          .bodyMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                    subtitle: Text(
                                      _formatLinkedTime(dev.linkedAtEpochSec),
                                      style: Theme.of(ctx)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(color: c.textMuted),
                                    ),
                                    trailing: busyThis
                                        ? const SizedBox(
                                            width: 18,
                                            height: 18,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          )
                                        : TextButton.icon(
                                            onPressed: _revokingDeviceId != null
                                                ? null
                                                : () => _revokeDevice(dev),
                                            icon: Icon(
                                              LucideIcons.logOut,
                                              size: 15,
                                              color: c.danger,
                                            ),
                                            label: Text(
                                              isBn ? 'লগআউট' : 'Log out',
                                              style: TextStyle(color: c.danger),
                                            ),
                                          ),
                                  );
                                },
                              ),
                            ],
                        ],
                      ),
                    ),
                  ),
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
                                onPressed: (_approving || _atDeviceLimit)
                                    ? null
                                    : _pasteAndParse,
                                icon: const Icon(
                                  LucideIcons.clipboardPaste,
                                  size: 16,
                                ),
                                label:
                                    Text(isBn ? 'পেস্ট ও লিংক' : 'Paste & Link'),
                              ),
                            ],
                          ),
                          const SizedBox(height: TalachabiSpace.xs),
                          TextField(
                            key: const Key('qr_manual_code_field'),
                            controller: _manualController,
                            enabled: !_atDeviceLimit,
                            style: TalachabiTypography.passwordMono(
                              c,
                              fontSize: 12,
                            ),
                            onChanged: (v) {
                              if (v.trim().startsWith('talachabi://pair?') &&
                                  QrPairingRequest.tryParse(v) != null) {
                                _handleScannedText(v);
                              }
                            },
                            decoration: InputDecoration(
                              hintText: 'talachabi://pair?v=1&s=...',
                              suffixIcon: IconButton(
                                icon: const Icon(
                                  LucideIcons.arrowRight,
                                  size: 18,
                                ),
                                onPressed: _atDeviceLimit
                                    ? null
                                    : () => _handleScannedText(
                                          _manualController.text,
                                        ),
                              ),
                            ),
                            onSubmitted: _handleScannedText,
                          ),
                          const SizedBox(height: TalachabiSpace.sm),
                          OutlinedButton.icon(
                            onPressed: (_approving || _atDeviceLimit)
                                ? null
                                : () =>
                                    _handleScannedText(_manualController.text),
                            icon: const Icon(LucideIcons.link, size: 17),
                            label: Text(
                              isBn
                                  ? 'কোড দিয়ে ডিভাইস যুক্ত করুন'
                                  : 'Link with Code',
                            ),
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
