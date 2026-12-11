import 'dart:io';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../services/app_update_service.dart';
import '../ui/core/theme/talachabi_colors.dart';
import '../ui/core/theme/talachabi_typography.dart';

/// Mandatory, non-dismissible In-App Update dialog styled to match Talachabi.
///
/// - `barrierDismissible: false` + `PopScope(canPop: false)` (hardware/gesture
///   Back immediately calls `AppUpdateService.exitApp()`).
/// - Mixes in [WidgetsBindingObserver] so returning from Android's
///   "Install unknown apps" settings automatically resumes APK installation.
class AppUpdateDialog extends StatefulWidget {
  const AppUpdateDialog({
    super.key,
    required this.result,
    this.service,
  });

  final UpdateCheckResult result;
  final AppUpdateService? service;

  static bool _startupCheckRan = false;
  static bool _isDialogShowing = false;

  @visibleForTesting
  static void resetGuardsForTest() {
    _startupCheckRan = false;
    _isDialogShowing = false;
  }

  /// Runs the automatic startup update check once per process launch.
  static Future<void> checkOnStartup(
    BuildContext context, {
    AppUpdateService? service,
  }) async {
    if (Platform.environment.containsKey('FLUTTER_TEST') && service == null) {
      return;
    }
    final updater = service ?? AppUpdateService.instance;
    if (!updater.isSupportedPlatform || _startupCheckRan || _isDialogShowing) {
      return;
    }
    _startupCheckRan = true;

    final result = await updater.checkForUpdate(isManual: false);
    if (!context.mounted) return;
    if (result.hasInstallableUpdate) {
      await show(context, result, service: updater);
    }
  }

  /// Displays the mandatory non-dismissible update dialog.
  static Future<void> show(
    BuildContext context,
    UpdateCheckResult result, {
    AppUpdateService? service,
  }) async {
    if (_isDialogShowing || !result.hasInstallableUpdate) return;
    _isDialogShowing = true;
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        useRootNavigator: true,
        builder: (_) => AppUpdateDialog(result: result, service: service),
      );
    } finally {
      _isDialogShowing = false;
    }
  }

  @override
  State<AppUpdateDialog> createState() => _AppUpdateDialogState();
}

enum _UpdatePhase {
  idle,
  downloading,
  verifying,
  awaitingPermission,
  installing,
  error,
}

class _AppUpdateDialogState extends State<AppUpdateDialog>
    with WidgetsBindingObserver {
  AppUpdateService get _service => widget.service ?? AppUpdateService.instance;

  _UpdatePhase _phase = _UpdatePhase.idle;
  DownloadProgress? _progress;
  String? _verifiedApkPath;
  String? _errorMessage;
  bool _awaitingInstallPermission = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _awaitingInstallPermission &&
        _verifiedApkPath != null) {
      _resumeInstallAfterPermission();
    }
  }

  Future<void> _resumeInstallAfterPermission() async {
    final apkPath = _verifiedApkPath;
    if (apkPath == null) return;
    final granted = await _service.canInstallPackages();
    if (!mounted) return;
    if (granted) {
      _awaitingInstallPermission = false;
      setState(() {
        _phase = _UpdatePhase.installing;
        _errorMessage = null;
      });
      await _launchInstaller(apkPath);
    }
  }

  Future<void> _startUpdateFlow() async {
    if (_phase == _UpdatePhase.downloading ||
        _phase == _UpdatePhase.verifying) {
      return;
    }

    final artifact = widget.result.matchedArtifact!;
    final isBn = Localizations.localeOf(context).languageCode == 'bn';

    setState(() {
      _errorMessage = null;
    });

    // If we already downloaded & SHA-256-verified the APK in this session,
    // skip re-downloading and go straight to permission check + install.
    final existingPath = _verifiedApkPath;
    if (existingPath != null && await File(existingPath).exists()) {
      await _checkPermissionAndInstall(existingPath, isBn: isBn);
      return;
    }

    setState(() {
      _phase = _UpdatePhase.downloading;
      _progress = DownloadProgress(
        progress: 0,
        downloadedMb: 0,
        totalMb: artifact.sizeMb,
      );
    });

    try {
      final verifiedPath = await _service.downloadAndVerifyApk(
        artifact: artifact,
        onProgress: (snap) {
          if (!mounted) return;
          setState(() {
            _progress = snap;
            _phase = snap.isVerifying
                ? _UpdatePhase.verifying
                : _UpdatePhase.downloading;
          });
        },
      );
      if (!mounted) return;
      _verifiedApkPath = verifiedPath;
      await _checkPermissionAndInstall(verifiedPath, isBn: isBn);
    } on UpdateIntegrityException catch (e) {
      if (!mounted) return;
      _verifiedApkPath = null;
      setState(() {
        _phase = _UpdatePhase.error;
        _errorMessage = isBn
            ? 'নিরাপত্তা যাচাই (SHA-256) ব্যর্থ হয়েছে। ডাউনলোড করা ফাইলটি মুছে ফেলা হয়েছে। আবার চেষ্টা করুন।'
            : e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _phase = _UpdatePhase.error;
        _errorMessage = isBn
            ? 'ডাউনলোড ব্যর্থ হয়েছে। ইন্টারনেট সংযোগ পরীক্ষা করে আবার চেষ্টা করুন।'
            : 'Download failed. Please check your internet connection and retry.';
      });
    }
  }

  Future<void> _checkPermissionAndInstall(
    String apkPath, {
    required bool isBn,
  }) async {
    final canInstall = await _service.canInstallPackages();
    if (!mounted) return;
    if (!canInstall) {
      _awaitingInstallPermission = true;
      setState(() {
        _phase = _UpdatePhase.awaitingPermission;
      });
      await _service.openInstallPermissionSettings();
      return;
    }

    setState(() {
      _phase = _UpdatePhase.installing;
    });
    await _launchInstaller(apkPath);
  }

  Future<void> _launchInstaller(String apkPath) async {
    final isBn = Localizations.localeOf(context).languageCode == 'bn';
    final launched = await _service.installApk(apkPath);
    if (!mounted) return;
    if (!launched) {
      setState(() {
        _phase = _UpdatePhase.error;
        _errorMessage = isBn
            ? 'ইনস্টলার চালু করা যায়নি। আবার চেষ্টা করুন।'
            : 'Could not launch the system installer. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.tc;
    final theme = Theme.of(context);
    final isBn = Localizations.localeOf(context).languageCode == 'bn';

    final installed = widget.result.installed!;
    final manifest = widget.result.manifest!;
    final artifact = widget.result.matchedArtifact!;

    final isBusy = _phase == _UpdatePhase.downloading ||
        _phase == _UpdatePhase.verifying;

    final changelogItems = manifest.changelog.isNotEmpty
        ? manifest.changelog
        : <String>[
            isBn
                ? '🔒 নিরাপত্তা ও কর্মক্ষমতার গুরুত্বপূর্ণ উন্নতি'
                : '🔒 Important security and stability improvements',
          ];

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _service.exitApp();
        }
      },
      child: Dialog(
        backgroundColor: c.surface,
        surfaceTintColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(
          horizontal: TalachabiSpace.md,
          vertical: TalachabiSpace.lg,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(TalachabiSpace.radiusSheet),
          side: BorderSide(color: c.border),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.all(TalachabiSpace.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: c.primary.withValues(alpha: 0.14),
                        borderRadius:
                            BorderRadius.circular(TalachabiSpace.radiusCard),
                        border: Border.all(
                          color: c.primary.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Icon(
                        LucideIcons.shieldAlert,
                        color: c.primary,
                        size: 24,
                      ),
                    ),
                    const SizedBox(width: TalachabiSpace.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isBn ? 'নতুন আপডেট আবশ্যক' : 'Update Required',
                            style: theme.textTheme.titleLarge,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            isBn
                                ? 'তালাচাবি ব্যবহার চালিয়ে যেতে আপডেট করুন'
                                : 'Update Talachabi to continue securely',
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: TalachabiSpace.md),

                // Version transition badge: Current -> New
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: TalachabiSpace.sm,
                    vertical: TalachabiSpace.sm,
                  ),
                  decoration: BoxDecoration(
                    color: c.surface2,
                    borderRadius:
                        BorderRadius.circular(TalachabiSpace.radiusCard),
                    border: Border.all(color: c.border),
                  ),
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: TalachabiSpace.xs,
                    runSpacing: TalachabiSpace.xxs,
                    children: [
                      Text(
                        'v${installed.versionName} • Build ${installed.versionCode}',
                        style: TalachabiTypography.passwordMono(
                          c,
                          fontSize: 12,
                        ).copyWith(color: c.textMuted),
                      ),
                      Icon(
                        LucideIcons.arrowRight,
                        size: 14,
                        color: c.primary,
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: TalachabiSpace.xs,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: c.primary.withValues(alpha: 0.16),
                          borderRadius:
                              BorderRadius.circular(TalachabiSpace.radiusPill),
                          border: Border.all(
                            color: c.primary.withValues(alpha: 0.4),
                          ),
                        ),
                        child: Text(
                          'v${manifest.latestVersion} • Build ${manifest.latestVersionCode}',
                          style: TalachabiTypography.passwordMono(
                            c,
                            fontSize: 12,
                          ).copyWith(
                            color: c.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: TalachabiSpace.sm),

                // File size, matched ABI & SHA-256 verification metadata
                Row(
                  children: [
                    Icon(LucideIcons.cpu, size: 14, color: c.accent),
                    const SizedBox(width: 6),
                    Text(
                      artifact.abi,
                      style: TalachabiTypography.passwordMono(c, fontSize: 12)
                          .copyWith(color: c.textMuted),
                    ),
                    const SizedBox(width: TalachabiSpace.sm),
                    Icon(LucideIcons.hardDriveDownload,
                        size: 14, color: c.accent),
                    const SizedBox(width: 6),
                    Text(
                      artifact.sizeMb > 0
                          ? '${artifact.sizeMb.toStringAsFixed(1)} MB'
                          : (_service.isDesktop ? 'Installer' : 'APK'),
                      style: theme.textTheme.bodySmall,
                    ),
                    const Spacer(),
                    Icon(LucideIcons.shieldCheck, size: 14, color: c.success),
                    const SizedBox(width: 4),
                    Text(
                      'SHA-256',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: c.success,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),

                if (widget.result.isFromCache) ...[
                  const SizedBox(height: TalachabiSpace.sm),
                  Container(
                    padding: const EdgeInsets.all(TalachabiSpace.sm),
                    decoration: BoxDecoration(
                      color: c.warning.withValues(alpha: 0.12),
                      borderRadius:
                          BorderRadius.circular(TalachabiSpace.radiusCard),
                      border: Border.all(
                        color: c.warning.withValues(alpha: 0.4),
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(LucideIcons.wifiOff, size: 16, color: c.warning),
                        const SizedBox(width: TalachabiSpace.xs),
                        Expanded(
                          child: Text(
                            isBn
                                ? 'আপনি অফলাইনে আছেন। এই বাধ্যতামূলক আপডেটটি ডাউনলোড করতে ইন্টারনেট চালু করুন।'
                                : 'You are offline. Reconnect to Wi-Fi or mobile data to download this mandatory update.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: c.text,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                const SizedBox(height: TalachabiSpace.md),
                Text(
                  isBn ? 'নতুন কী এসেছে' : "What's New",
                  style: theme.textTheme.labelLarge,
                ),
                const SizedBox(height: TalachabiSpace.xs),
                Container(
                  constraints: const BoxConstraints(maxHeight: 168),
                  padding: const EdgeInsets.all(TalachabiSpace.sm),
                  decoration: BoxDecoration(
                    color: c.bg,
                    borderRadius:
                        BorderRadius.circular(TalachabiSpace.radiusCard),
                    border: Border.all(color: c.border),
                  ),
                  child: Scrollbar(
                    thumbVisibility: changelogItems.length > 4,
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: changelogItems.length,
                      separatorBuilder: (_, __) =>
                          const SizedBox(height: TalachabiSpace.xs),
                      itemBuilder: (_, index) => Text(
                        changelogItems[index],
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: c.text,
                        ),
                      ),
                    ),
                  ),
                ),

                if (_phase == _UpdatePhase.downloading ||
                    _phase == _UpdatePhase.verifying) ...[
                  const SizedBox(height: TalachabiSpace.md),
                  _buildProgressSection(c, theme, isBn),
                ],

                if (_phase == _UpdatePhase.awaitingPermission) ...[
                  const SizedBox(height: TalachabiSpace.md),
                  Container(
                    padding: const EdgeInsets.all(TalachabiSpace.sm),
                    decoration: BoxDecoration(
                      color: c.accent.withValues(alpha: 0.12),
                      borderRadius:
                          BorderRadius.circular(TalachabiSpace.radiusCard),
                      border: Border.all(
                        color: c.accent.withValues(alpha: 0.4),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(LucideIcons.settings2, size: 18, color: c.accent),
                        const SizedBox(width: TalachabiSpace.xs),
                        Expanded(
                          child: Text(
                            isBn
                                ? '"Install unknown apps" অনুমতি চালু করে ফিরে আসুন — ইনস্টলার স্বয়ংক্রিয়ভাবে চালু হবে।'
                                : 'Enable "Allow from this source" and return here — installation will resume automatically.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: c.text,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                if (_phase == _UpdatePhase.error && _errorMessage != null) ...[
                  const SizedBox(height: TalachabiSpace.md),
                  Container(
                    padding: const EdgeInsets.all(TalachabiSpace.sm),
                    decoration: BoxDecoration(
                      color: c.danger.withValues(alpha: 0.12),
                      borderRadius:
                          BorderRadius.circular(TalachabiSpace.radiusCard),
                      border: Border.all(
                        color: c.danger.withValues(alpha: 0.45),
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(LucideIcons.triangleAlert,
                            size: 18, color: c.danger),
                        const SizedBox(width: TalachabiSpace.xs),
                        Expanded(
                          child: Text(
                            _errorMessage!,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: c.danger,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                const SizedBox(height: TalachabiSpace.lg),
                SizedBox(
                  height: TalachabiSpace.minTapTarget,
                  child: FilledButton.icon(
                    key: const Key('update_now_button'),
                    onPressed: isBusy ? null : _startUpdateFlow,
                    icon: Icon(
                      _phase == _UpdatePhase.error
                          ? LucideIcons.rotateCw
                          : LucideIcons.download,
                      size: 18,
                    ),
                    label: Text(
                      _primaryButtonLabel(isBn),
                    ),
                  ),
                ),
                const SizedBox(height: TalachabiSpace.xs),
                SizedBox(
                  height: TalachabiSpace.minTapTarget,
                  child: OutlinedButton(
                    key: const Key('update_later_button'),
                    onPressed: () => _service.exitApp(),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: c.textMuted,
                      side: BorderSide(color: c.border),
                    ),
                    child: Text(
                      isBn ? 'পরে আপডেট করব (অ্যাপ বন্ধ)' : 'Update Later',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _primaryButtonLabel(bool isBn) {
    return switch (_phase) {
      _UpdatePhase.downloading => isBn ? 'ডাউনলোড হচ্ছে...' : 'Downloading...',
      _UpdatePhase.verifying => isBn ? 'যাচাই হচ্ছে...' : 'Verifying...',
      _UpdatePhase.awaitingPermission =>
        isBn ? 'অনুমতি দিন ও ইনস্টল করুন' : 'Grant Permission & Install',
      _UpdatePhase.installing =>
        isBn ? 'ইনস্টলার খুলুন' : 'Open Installer Again',
      _UpdatePhase.error => isBn ? 'আবার চেষ্টা করুন' : 'Retry Update',
      _UpdatePhase.idle => isBn ? 'এখনই আপডেট করুন' : 'Update Now',
    };
  }

  Widget _buildProgressSection(
    TalachabiColors c,
    ThemeData theme,
    bool isBn,
  ) {
    final snap = _progress;
    final isVerifying = _phase == _UpdatePhase.verifying;
    final pct = snap?.progress != null ? (snap!.progress! * 100).round() : null;
    final downloadedText = snap != null
        ? '${snap.downloadedMb.toStringAsFixed(1)} MB / ${snap.totalMb.toStringAsFixed(1)} MB'
        : '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                isVerifying
                    ? (isBn
                        ? 'SHA-256 নিরাপত্তা সিগনেচার যাচাই হচ্ছে...'
                        : 'Verifying SHA-256 security signature...')
                    : (isBn ? 'আপডেট ডাউনলোড হচ্ছে...' : 'Downloading update...'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: isVerifying ? c.accent : c.text,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            if (!isVerifying && pct != null)
              Text(
                '$pct%',
                style: TalachabiTypography.passwordMono(c, fontSize: 12)
                    .copyWith(color: c.primary),
              ),
          ],
        ),
        const SizedBox(height: TalachabiSpace.xs),
        ClipRRect(
          borderRadius: BorderRadius.circular(TalachabiSpace.radiusPill),
          child: LinearProgressIndicator(
            minHeight: 8,
            value: isVerifying ? null : snap?.progress,
            backgroundColor: c.surface2,
            valueColor: AlwaysStoppedAnimation<Color>(
              isVerifying ? c.accent : c.primary,
            ),
          ),
        ),
        if (!isVerifying && downloadedText.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            downloadedText,
            textAlign: TextAlign.end,
            style: TalachabiTypography.passwordMono(c, fontSize: 11)
                .copyWith(color: c.textMuted),
          ),
        ],
      ],
    );
  }
}
