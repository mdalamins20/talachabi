import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../../state/app_providers.dart';
import '../../../state/sync_controller.dart';
import '../../core/theme/talachabi_colors.dart';
import '../../core/theme/talachabi_typography.dart';
import '../qr_login/qr_login_panel.dart';

/// Spec Section 7.2: 3 calm slides (Zero-knowledge, Sync via own Drive, Free & open source),
/// Skip button, language switcher, and primary "Get started" button.
class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  final PageController _pageController = PageController();
  int _currentIndex = 0;
  bool _restoring = false;

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _goToCreateVault() {
    ref.read(settingsProvider.notifier).completeOnboarding();
    context.go('/create-vault');
  }

  Future<void> _restoreFromDrive() async {
    if (_restoring) return;
    setState(() => _restoring = true);
    final l10n = AppLocalizations.of(context);
    try {
      final outcome = await ref
          .read(syncStatusProvider.notifier)
          .signInAndRestoreRemoteVault();
      if (!mounted) return;
      switch (outcome) {
        case CloudRestoreOutcome.cancelled:
          break;
        case CloudRestoreOutcome.restoredRemoteVault:
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(l10n.restoreVaultFound)),
          );
          break;
        case CloudRestoreOutcome.noRemoteVaultFound:
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(l10n.restoreNoVaultFound)),
          );
          _goToCreateVault();
          break;
        case CloudRestoreOutcome.offline:
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(l10n.restoreOfflineError)),
          );
          break;
        case CloudRestoreOutcome.error:
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(l10n.restoreFailedError)),
          );
          break;
      }
    } finally {
      if (mounted) setState(() => _restoring = false);
    }
  }

  void _openMobileLoginMenu() {
    final isBn = Localizations.localeOf(context).languageCode == 'bn';
    showModalBottomSheet<void>(
      context: context,
      builder: (sheetCtx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: TalachabiSpace.sm),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                key: const Key('mobile_menu_qr_login_tile'),
                leading: Icon(LucideIcons.qrCode, color: context.tc.primary),
                title: Text(
                  isBn
                      ? 'QR কোড দিয়ে লগইন করুন'
                      : 'Login with QR Code',
                ),
                subtitle: Text(
                  isBn
                      ? 'Gmail ছাড়াই অন্য ডিভাইস থেকে স্ক্যান করে অ্যাকাউন্ট আনুন'
                      : 'Show QR code to link from your existing phone without Gmail',
                ),
                onTap: () {
                  Navigator.of(sheetCtx).pop();
                  context.push('/qr-login');
                },
              ),
              ListTile(
                leading: Icon(LucideIcons.cloudDownload, color: context.tc.accent),
                title: Text(AppLocalizations.of(context).restoreFromDriveButton),
                onTap: () {
                  Navigator.of(sheetCtx).pop();
                  _restoreFromDrive();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.tc;
    final l10n = AppLocalizations.of(context);
    final settings = ref.watch(settingsProvider);
    final isDesktop = ref.watch(isDesktopPlatformProvider);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    // Desktop-first WhatsApp-style QR Login experience: show QR Code FIRST on window open,
    // with Google Sign-In & Local Vault Creation as clean optional buttons below!
    if (isDesktop) {
      return Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  TalachabiSpace.lg,
                  TalachabiSpace.md,
                  TalachabiSpace.lg,
                  0,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () {
                        final next = settings.isBengali ? 'en' : 'bn';
                        ref.read(settingsProvider.notifier).setLocaleCode(next);
                      },
                      icon: const Icon(LucideIcons.languages, size: 18),
                      label: Text(settings.isBengali ? 'English' : 'বাংলা'),
                    ),
                    TextButton(
                      onPressed: _goToCreateVault,
                      child: Text(l10n.createVaultTitle),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(TalachabiSpace.lg),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 460),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const QrLoginPanel(qrSize: 210),
                          const SizedBox(height: TalachabiSpace.md),
                          OutlinedButton.icon(
                            key: const Key('restore_from_drive_button'),
                            onPressed: _restoring ? null : _restoreFromDrive,
                            icon: _restoring
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(LucideIcons.cloudDownload,
                                    size: 18),
                            label: Text(
                              _restoring
                                  ? l10n.restoreCheckingDrive
                                  : l10n.restoreFromDriveButton,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(height: TalachabiSpace.xs),
                          TextButton(
                            onPressed: _restoring ? null : _goToCreateVault,
                            child: Text(l10n.getStarted),
                          ),
                          const SizedBox(height: TalachabiSpace.xs),
                          Text(
                            l10n.zeroKnowledgeFooter,
                            style: Theme.of(context).textTheme.bodySmall,
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final slides = [
      (
        icon: LucideIcons.shieldCheck,
        title: l10n.onboardingTitle1,
        body: l10n.onboardingBody1,
      ),
      (
        icon: LucideIcons.hardDrive,
        title: l10n.onboardingTitle2,
        body: l10n.onboardingBody2,
      ),
      (
        icon: LucideIcons.lockKeyholeOpen,
        title: l10n.onboardingTitle3,
        body: l10n.onboardingBody3,
      ),
    ];

    final isLast = _currentIndex == slides.length - 1;

    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(TalachabiSpace.lg),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        key: const Key('onboarding_menu_button'),
                        tooltip: settings.isBengali
                            ? 'QR লগইন মেনু'
                            : 'QR Login Menu',
                        icon: const Icon(LucideIcons.menu),
                        onPressed: _openMobileLoginMenu,
                      ),
                      const SizedBox(width: 4),
                      OutlinedButton.icon(
                        onPressed: () {
                          final next = settings.isBengali ? 'en' : 'bn';
                          ref.read(settingsProvider.notifier).setLocaleCode(next);
                        },
                        icon: const Icon(LucideIcons.languages, size: 18),
                        label: Text(settings.isBengali ? 'English' : 'বাংলা'),
                      ),
                    ],
                  ),
                  TextButton(
                    onPressed: _goToCreateVault,
                    child: Text(l10n.skip),
                  ),
                ],
              ),
              Expanded(
                child: PageView.builder(
                  controller: _pageController,
                  itemCount: slides.length,
                  onPageChanged: (index) =>
                      setState(() => _currentIndex = index),
                  itemBuilder: (context, index) {
                    final slide = slides[index];
                    return LayoutBuilder(
                      builder: (context, constraints) => SingleChildScrollView(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            minHeight: constraints.maxHeight,
                          ),
                          child: Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 420),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 84,
                                    height: 84,
                                    decoration: BoxDecoration(
                                      color: c.surface,
                                      shape: BoxShape.circle,
                                      border: Border.all(color: c.border),
                                    ),
                                    child: Icon(
                                      slide.icon,
                                      size: 36,
                                      color: c.primary,
                                    ),
                                  ),
                                  const SizedBox(height: TalachabiSpace.lg),
                                  Text(
                                    slide.title,
                                    style: Theme.of(context)
                                        .textTheme
                                        .displaySmall,
                                    textAlign: TextAlign.center,
                                  ),
                                  const SizedBox(height: TalachabiSpace.sm),
                                  Text(
                                    slide.body,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodyLarge
                                        ?.copyWith(color: c.textMuted),
                                    textAlign: TextAlign.center,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 0; i < slides.length; i++)
                    AnimatedContainer(
                      duration: reduceMotion
                          ? Duration.zero
                          : const Duration(milliseconds: 200),
                      margin: const EdgeInsets.symmetric(horizontal: 4),
                      width: i == _currentIndex ? 24 : 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: i == _currentIndex ? c.primary : c.border,
                        borderRadius:
                            BorderRadius.circular(TalachabiSpace.radiusPill),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: TalachabiSpace.lg),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FilledButton(
                      onPressed: _restoring
                          ? null
                          : () {
                              if (isLast) {
                                _goToCreateVault();
                              } else {
                                _pageController.nextPage(
                                  duration: reduceMotion
                                      ? const Duration(milliseconds: 1)
                                      : const Duration(milliseconds: 220),
                                  curve: Curves.easeOutCubic,
                                );
                              }
                            },
                      child: Text(isLast ? l10n.getStarted : l10n.next),
                    ),
                    const SizedBox(height: TalachabiSpace.xs),
                    OutlinedButton.icon(
                      key: const Key('restore_from_drive_button'),
                      onPressed: _restoring ? null : _restoreFromDrive,
                      icon: _restoring
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(LucideIcons.cloudDownload, size: 18),
                      label: Text(
                        _restoring
                            ? l10n.restoreCheckingDrive
                            : l10n.restoreFromDriveButton,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: TalachabiSpace.sm),
              Text(
                l10n.zeroKnowledgeFooter,
                style: Theme.of(context).textTheme.bodySmall,
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
