import 'dart:io';

import 'package:core_crypto/core_crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:sync_drive/sync_drive.dart';
import 'package:vault_model/vault_model.dart';

import '../../../data/services/desktop_google_oauth_service.dart';
import '../../../domain/models/app_settings.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../../services/app_update_service.dart';
import '../../../state/app_providers.dart';
import '../../../state/autofill_controller.dart';
import '../../../state/sync_controller.dart';
import '../../../widgets/app_update_dialog.dart';
import '../../core/shortcuts/desktop_shortcuts.dart';
import '../../core/theme/talachabi_colors.dart';
import '../../core/theme/talachabi_typography.dart';
import '../../core/widgets/sync_status_badge.dart';
import '../../core/widgets/talachabi_lock_icon.dart';
import '../../core/widgets/warning_card.dart';
import '../recovery_key/recovery_key_screen.dart';

/// Spec Section 7.11: Security (auto-lock, clipboard, biometrics, FLAG_SECURE,
/// change master password, rotate recovery key), Sync, Appearance, Language, About.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  String _autoLockLabel(AppLocalizations l10n, AutoLockDuration d) {
    return switch (d) {
      AutoLockDuration.immediate => l10n.autoLockImmediate,
      AutoLockDuration.seconds30 => l10n.autoLock30s,
      AutoLockDuration.minute1 => l10n.autoLock1m,
      AutoLockDuration.minutes5 => l10n.autoLock5m,
      AutoLockDuration.never => l10n.autoLockNeverDesktop,
    };
  }

  String _themeLabel(AppLocalizations l10n, ThemeMode mode) {
    return switch (mode) {
      ThemeMode.dark => l10n.themeDark,
      ThemeMode.light => l10n.themeLight,
      ThemeMode.system => l10n.themeSystem,
    };
  }

  Future<void> _pickAutoLock(
    BuildContext context,
    WidgetRef ref,
    AutoLockDuration current,
  ) async {
    final l10n = AppLocalizations.of(context);
    final isDesktop = ref.read(isDesktopPlatformProvider);
    final options = AutoLockDuration.allowedFor(isDesktop: isDesktop);
    final selected = await showModalBottomSheet<AutoLockDuration>(
      context: context,
      builder: (sheetCtx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                l10n.autoLockLabel,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            for (final option in options)
              ListTile(
                key: Key('autolock_option_${option.name}'),
                title: Text(_autoLockLabel(l10n, option)),
                trailing: option == current
                    ? Icon(LucideIcons.check, color: context.tc.primary)
                    : null,
                onTap: () => Navigator.of(sheetCtx).pop(option),
              ),
            const SizedBox(height: TalachabiSpace.sm),
          ],
        ),
      ),
    );
    if (selected != null) {
      await ref.read(settingsProvider.notifier).setAutoLock(selected);
    }
  }

  Future<void> _pickClipboardTimeout(
    BuildContext context,
    WidgetRef ref,
    int current,
  ) async {
    final l10n = AppLocalizations.of(context);
    final options = [
      (15, l10n.clipboard15s),
      (30, l10n.clipboard30s),
      (60, l10n.clipboard60s),
    ];
    final selected = await showModalBottomSheet<int>(
      context: context,
      builder: (sheetCtx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                l10n.clipboardTimeoutLabel,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            for (final (sec, label) in options)
              ListTile(
                title: Text(label),
                trailing: sec == current
                    ? Icon(LucideIcons.check, color: context.tc.primary)
                    : null,
                onTap: () => Navigator.of(sheetCtx).pop(sec),
              ),
            const SizedBox(height: TalachabiSpace.sm),
          ],
        ),
      ),
    );
    if (selected != null) {
      await ref.read(settingsProvider.notifier).setClipboardTimeout(selected);
    }
  }

  Future<void> _pickTheme(
    BuildContext context,
    WidgetRef ref,
    ThemeMode current,
  ) async {
    final l10n = AppLocalizations.of(context);
    final selected = await showModalBottomSheet<ThemeMode>(
      context: context,
      builder: (sheetCtx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                l10n.themeLabel,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            for (final mode in const [
              ThemeMode.dark,
              ThemeMode.light,
              ThemeMode.system,
            ])
              ListTile(
                title: Text(_themeLabel(l10n, mode)),
                trailing: mode == current
                    ? Icon(LucideIcons.check, color: context.tc.primary)
                    : null,
                onTap: () => Navigator.of(sheetCtx).pop(mode),
              ),
            const SizedBox(height: TalachabiSpace.sm),
          ],
        ),
      ),
    );
    if (selected != null) {
      await ref.read(settingsProvider.notifier).setThemeMode(selected);
    }
  }

  Future<void> _pickLanguage(
    BuildContext context,
    WidgetRef ref,
    String current,
  ) async {
    final l10n = AppLocalizations.of(context);
    final selected = await showModalBottomSheet<String>(
      context: context,
      builder: (sheetCtx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                l10n.languageLabel,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            ListTile(
              key: const Key('lang_option_en'),
              title: Text(l10n.languageEnglish),
              trailing: current == 'en'
                  ? Icon(LucideIcons.check, color: context.tc.primary)
                  : null,
              onTap: () => Navigator.of(sheetCtx).pop('en'),
            ),
            ListTile(
              key: const Key('lang_option_bn'),
              title: Text(l10n.languageBengali),
              trailing: current == 'bn'
                  ? Icon(LucideIcons.check, color: context.tc.primary)
                  : null,
              onTap: () => Navigator.of(sheetCtx).pop('bn'),
            ),
            const SizedBox(height: TalachabiSpace.sm),
          ],
        ),
      ),
    );
    if (selected != null) {
      await ref.read(settingsProvider.notifier).setLocaleCode(selected);
    }
  }

  Future<void> _showChangeMasterPasswordDialog(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final l10n = AppLocalizations.of(context);
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) => const _ChangeMasterPasswordDialog(),
    );
    if (changed == true && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.masterPasswordChanged)),
      );
    }
  }

  Future<void> _rotateRecoveryKey(BuildContext context, WidgetRef ref) async {
    final newKey =
        await ref.read(vaultSessionProvider.notifier).rotateRecoveryKey();
    if (!context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (routeCtx) => RecoveryKeyScreen(
          standaloneKey: newKey,
          onStandaloneDone: () => Navigator.of(routeCtx).pop(),
        ),
      ),
    );
  }

  Future<void> _showDesktopOAuthConfigDialog(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final l10n = AppLocalizations.of(context);
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => const _DesktopOAuthConfigDialog(),
    );
    if (saved == true && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.desktopOAuthSavedNotice)),
      );
    }
  }

  Future<void> _showImportDialog(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final importedCount = await showDialog<int>(
      context: context,
      builder: (_) => const _ImportVaultDialog(),
    );
    if (importedCount != null && importedCount > 0 && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.importSuccessCount(importedCount))),
      );
    }
  }

  Future<void> _exportEncryptedJson(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final json =
        ref.read(vaultSessionProvider.notifier).exportEncryptedVaultJson();
    if (json == null) return;
    await ref
        .read(platformSecurityProvider)
        .copySensitive(json, clearAfterSeconds: 60);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(l10n.exportCopiedNotice)),
    );
  }

  Future<void> _exportPlainCsvWithWarning(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final l10n = AppLocalizations.of(context);
    final c = context.tc;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: Text(l10n.exportCsvWarningTitle),
        content: WarningCard(
          title: l10n.exportCsvWarningTitle,
          body: l10n.exportCsvWarningBody,
          isDanger: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: c.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: Text(l10n.exportCopyAction),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    final csv = ref.read(vaultSessionProvider.notifier).exportPlainCsv();
    final timeout = ref.read(settingsProvider).clipboardTimeoutSeconds;
    await ref
        .read(platformSecurityProvider)
        .copySensitive(csv, clearAfterSeconds: timeout);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(l10n.copiedSensitiveNotice(timeout))),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.tc;
    final l10n = AppLocalizations.of(context);
    final settings = ref.watch(settingsProvider);
    final session = ref.watch(vaultSessionProvider);
    final syncStatus = ref.watch(syncStatusProvider);
    final autofillState = ref.watch(autofillProvider);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.settingsTitle)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            TalachabiSpace.md,
            TalachabiSpace.sm,
            TalachabiSpace.md,
            TalachabiSpace.xl,
          ),
          children: [
            _SettingsHeroCard(
              accountEmail: syncStatus.accountEmail,
              itemCount: session.credentialItems.length,
              syncStatus: syncStatus,
              onSyncTap: syncStatus.isSignedIn
                  ? () => ref.read(syncStatusProvider.notifier).syncNow()
                  : null,
            ),
            const SizedBox(height: TalachabiSpace.lg),
            _SectionHeader(l10n.sectionSecurity),
            Card(
              child: Column(
                children: [
                  ListTile(
                    leading: _SettingsIconBadge(
                      icon: LucideIcons.timer,
                      color: c.primary,
                    ),
                    title: Text(l10n.autoLockLabel),
                    subtitle: Text(_autoLockLabel(l10n, settings.autoLock)),
                    trailing: const Icon(LucideIcons.chevronRight, size: 18),
                    onTap: () =>
                        _pickAutoLock(context, ref, settings.autoLock),
                  ),
                  const Divider(),
                  ListTile(
                    leading: _SettingsIconBadge(
                      icon: LucideIcons.clipboardCheck,
                      color: c.accent,
                    ),
                    title: Text(l10n.clipboardTimeoutLabel),
                    subtitle: Text('${settings.clipboardTimeoutSeconds}s'),
                    trailing: const Icon(LucideIcons.chevronRight, size: 18),
                    onTap: () => _pickClipboardTimeout(
                      context,
                      ref,
                      settings.clipboardTimeoutSeconds,
                    ),
                  ),
                  const Divider(),
                  SwitchListTile(
                    secondary: _SettingsIconBadge(
                      icon: LucideIcons.fingerprint,
                      color: c.primary,
                    ),
                    title: Text(l10n.biometricUnlockLabel),
                    subtitle: Text(
                      session.biometricAvailableOnDevice
                          ? l10n.biometricUnlockSubtitle
                          : l10n.biometricUnavailable,
                    ),
                    value: settings.biometricEnabled,
                    onChanged: session.biometricAvailableOnDevice
                        ? (v) => ref
                            .read(vaultSessionProvider.notifier)
                            .toggleBiometrics(v)
                        : null,
                  ),
                  const Divider(),
                  SwitchListTile(
                    secondary: _SettingsIconBadge(
                      icon: LucideIcons.eyeOff,
                      color: c.accent,
                    ),
                    title: Text(l10n.flagSecureLabel),
                    subtitle: Text(l10n.flagSecureSubtitle),
                    value: settings.flagSecureEnabled,
                    onChanged: (v) =>
                        ref.read(settingsProvider.notifier).setFlagSecure(v),
                  ),
                  if (!ref.watch(isDesktopPlatformProvider)) ...[
                    const Divider(),
                    ListTile(
                      key: const Key('settings_autofill_tile'),
                      leading: _SettingsIconBadge(
                        icon: LucideIcons.keySquare,
                        color: autofillState.serviceEnabled
                            ? c.accent
                            : c.textMuted,
                      ),
                      title: Text(l10n.autofillSettingsLabel),
                      subtitle: Text(
                        autofillState.serviceEnabled
                            ? l10n.autofillSettingsEnabled
                            : l10n.autofillSettingsDisabled,
                      ),
                      trailing: const Icon(LucideIcons.chevronRight, size: 18),
                      onTap: () => ref
                          .read(autofillProvider.notifier)
                          .openAndroidAutofillSettings(),
                    ),
                  ],
                  if (!kIsWeb && Platform.isWindows) ...[
                    const Divider(),
                    const _WindowsAutoStartTile(),
                  ],
                  const Divider(),
                  ListTile(
                    leading: _SettingsIconBadge(
                      icon: LucideIcons.keyRound,
                      color: c.primary,
                    ),
                    title: Text(l10n.changeMasterPassword),
                    subtitle: Text(l10n.changeMasterPasswordSubtitle),
                    trailing: const Icon(LucideIcons.chevronRight, size: 18),
                    onTap: () => _showChangeMasterPasswordDialog(context, ref),
                  ),
                  const Divider(),
                  ListTile(
                    leading: _SettingsIconBadge(
                      icon: LucideIcons.shieldCheck,
                      color: c.success,
                    ),
                    title: Text(l10n.viewRecoveryKeyTitle),
                    subtitle: Text(l10n.viewRecoveryKeySubtitle),
                    trailing: const Icon(LucideIcons.chevronRight, size: 18),
                    onTap: () => _rotateRecoveryKey(context, ref),
                  ),
                ],
              ),
            ),
            const SizedBox(height: TalachabiSpace.lg),
            _SectionHeader(l10n.sectionSync),
            Card(
              child: Column(
                children: [
                  if (!ref.watch(isDesktopPlatformProvider)) ...[
                    ListTile(
                      key: const Key('settings_link_device_qr_tile'),
                      leading: _SettingsIconBadge(
                        icon: LucideIcons.scanLine,
                        color: c.primary,
                      ),
                      title: Text(
                        settings.isBengali
                            ? 'নতুন ডিভাইস যুক্ত করুন (QR স্ক্যান)'
                            : 'Link a Device (Scan QR)',
                      ),
                      subtitle: Text(
                        settings.isBengali
                            ? 'ডেস্কটপ, ওয়েব বা এক্সটেনশনে Gmail ছাড়াই লগইন করুন'
                            : 'Scan QR on Desktop, Web, or Chrome Extension to log in',
                      ),
                      trailing: const Icon(LucideIcons.chevronRight, size: 18),
                      onTap: () => context.push('/qr-scan'),
                    ),
                    const Divider(),
                  ],
                  if (!syncStatus.isSignedIn) ...[
                    ListTile(
                      leading: Icon(LucideIcons.hardDrive, color: c.textMuted),
                      title: Text(l10n.syncStatusLabel),
                      subtitle: Text(l10n.syncLocalOnly),
                    ),
                    if (syncStatus.errorCode == 'desktop_oauth_not_configured') ...[
                      const Divider(),
                      Padding(
                        padding: const EdgeInsets.all(TalachabiSpace.md),
                        child: WarningCard(
                          key: const Key('desktop_oauth_missing_warning'),
                          title: l10n.desktopOAuthConfigTitle,
                          body: l10n.desktopOAuthNotConfiguredNotice,
                        ),
                      ),
                    ] else if (syncStatus.errorCode != null &&
                        syncStatus.errorCode!.isNotEmpty) ...[
                      const Divider(),
                      Padding(
                        padding: const EdgeInsets.all(TalachabiSpace.md),
                        child: WarningCard(
                          key: const Key('settings_signin_error_warning'),
                          title: l10n.syncStateError,
                          body:
                              '${l10n.syncStateError} (${syncStatus.errorCode})',
                        ),
                      ),
                    ],
                    const Divider(),
                    ListTile(
                      key: const Key('settings_google_signin_tile'),
                      leading: syncStatus.state == SyncState.syncing
                          ? SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: c.primary,
                              ),
                            )
                          : Icon(LucideIcons.cloud, color: c.primary),
                      title: Text(l10n.syncSignInGoogle),
                      subtitle: Text(l10n.syncSignInGoogleSubtitle),
                      trailing: const Icon(LucideIcons.chevronRight, size: 18),
                      enabled: syncStatus.state != SyncState.syncing,
                      onTap: () => ref
                          .read(syncStatusProvider.notifier)
                          .signInForSync(),
                    ),
                    if (ref.watch(isDesktopPlatformProvider) &&
                        !DesktopOAuthConfig.hasBuiltInConfig) ...[
                      const Divider(),
                      ListTile(
                        key: const Key('settings_desktop_oauth_tile'),
                        leading: Icon(LucideIcons.keyRound, color: c.accent),
                        title: Text(l10n.desktopOAuthConfigTitle),
                        subtitle: Text(l10n.desktopOAuthConfigSubtitle),
                        trailing:
                            const Icon(LucideIcons.chevronRight, size: 18),
                        onTap: () =>
                            _showDesktopOAuthConfigDialog(context, ref),
                      ),
                    ],
                  ] else ...[
                    ListTile(
                      leading: Icon(LucideIcons.userCheck, color: c.accent),
                      title: Text(l10n.syncAccountLabel),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(syncStatus.accountEmail!),
                          if (syncStatus.identityProvider == 'apple' &&
                              syncStatus.driveAccountEmail != null)
                            Text(
                              l10n.syncDriveStorageAccount(
                                syncStatus.driveAccountEmail!,
                              ),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                        ],
                      ),
                    ),
                    if (syncStatus.isAppleWithoutDrive) ...[
                      const Divider(),
                      Padding(
                        padding: const EdgeInsets.all(TalachabiSpace.md),
                        child: WarningCard(
                          key: const Key('apple_no_drive_warning'),
                          title: l10n.appleSignInButton,
                          body: l10n.appleAccountNoDriveNotice,
                        ),
                      ),
                      const Divider(),
                      ListTile(
                        key: const Key('settings_link_google_drive_tile'),
                        leading: Icon(LucideIcons.cloudUpload, color: c.primary),
                        title: Text(l10n.appleLinkGoogleDriveTitle),
                        subtitle: Text(l10n.appleLinkGoogleDriveSubtitle),
                        trailing:
                            const Icon(LucideIcons.chevronRight, size: 18),
                        onTap: () => ref
                            .read(syncStatusProvider.notifier)
                            .linkGoogleDriveForStorage(),
                      ),
                      const Divider(),
                      ListTile(
                        key: const Key('settings_apple_local_backup_tile'),
                        leading: Icon(LucideIcons.fileLock, color: c.accent),
                        title: Text(l10n.appleLocalBackupOptionTitle),
                        subtitle: Text(l10n.appleLocalBackupOptionSubtitle),
                        trailing:
                            const Icon(LucideIcons.chevronRight, size: 18),
                        onTap: () => _exportEncryptedJson(context, ref),
                      ),
                    ] else ...[
                      const Divider(),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: TalachabiSpace.md,
                          vertical: TalachabiSpace.sm,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  SyncStatusBadge(status: syncStatus),
                                  if (syncStatus.lastSyncedAt != null) ...[
                                    const SizedBox(height: 6),
                                    Text(
                                      l10n.syncLastSynced(
                                        syncStatus.lastSyncedAt!
                                            .toLocal()
                                            .toString()
                                            .substring(0, 16),
                                      ),
                                      style:
                                          Theme.of(context).textTheme.bodySmall,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Divider(),
                      ListTile(
                        key: const Key('settings_sync_now_tile'),
                        leading: const Icon(LucideIcons.refreshCw),
                        title: Text(l10n.syncNowButton),
                        subtitle: Text(l10n.syncAutoPeriodicHint),
                        enabled: syncStatus.state != SyncState.syncing,
                        onTap: () =>
                            ref.read(syncStatusProvider.notifier).syncNow(),
                      ),
                      if (syncStatus.errorCode == 'remote_corrupted') ...[
                        const Divider(),
                        ListTile(
                          key: const Key('settings_restore_cloud_vault_tile'),
                          leading: Icon(LucideIcons.cloudDownload, color: c.primary),
                          title: Text(l10n.restoreFromDriveButton),
                          subtitle: Text(l10n.restoreVaultFound),
                          trailing: const Icon(LucideIcons.chevronRight, size: 18),
                          onTap: () => ref
                              .read(syncStatusProvider.notifier)
                              .restoreCloudVaultReplacingLocal(),
                        ),
                      ],
                      if (syncStatus.errorCode == 'auth_required') ...[
                        const Divider(),
                        ListTile(
                          key: const Key('settings_reconnect_google_tile'),
                          leading: Icon(LucideIcons.cloud, color: c.primary),
                          title: Text(l10n.syncSignInGoogle),
                          subtitle: Text(l10n.syncSignInGoogleSubtitle),
                          trailing: const Icon(LucideIcons.chevronRight, size: 18),
                          onTap: () => ref
                              .read(syncStatusProvider.notifier)
                              .signInForSync(),
                        ),
                      ],
                    ],
                    const Divider(),
                    ListTile(
                      key: const Key('settings_sign_out_tile'),
                      leading: Icon(LucideIcons.logOut, color: c.danger),
                      title: Text(
                        l10n.syncSignOutButton,
                        style: TextStyle(color: c.danger),
                      ),
                      onTap: () async {
                        await ref.read(syncStatusProvider.notifier).signOut();
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(l10n.syncSignedOutNotice)),
                        );
                      },
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: TalachabiSpace.lg),
            _SectionHeader(l10n.sectionAppearance),
            Card(
              child: Column(
                children: [
                  ListTile(
                    key: const Key('settings_theme_tile'),
                    leading: _SettingsIconBadge(
                      icon: LucideIcons.palette,
                      color: c.primary,
                    ),
                    title: Text(l10n.themeLabel),
                    subtitle: Text(_themeLabel(l10n, settings.themeMode)),
                    trailing: const Icon(LucideIcons.chevronRight, size: 18),
                    onTap: () => _pickTheme(context, ref, settings.themeMode),
                  ),
                  const Divider(),
                  ListTile(
                    key: const Key('settings_language_tile'),
                    leading: _SettingsIconBadge(
                      icon: LucideIcons.languages,
                      color: c.accent,
                    ),
                    title: Text(l10n.languageLabel),
                    subtitle: Text(
                      settings.isBengali
                          ? l10n.languageBengali
                          : l10n.languageEnglish,
                    ),
                    trailing: const Icon(LucideIcons.chevronRight, size: 18),
                    onTap: () =>
                        _pickLanguage(context, ref, settings.localeCode),
                  ),
                  const Divider(),
                  ListTile(
                    key: const Key('settings_shortcuts_tile'),
                    leading: _SettingsIconBadge(
                      icon: LucideIcons.keyboard,
                      color: c.textMuted,
                    ),
                    title: Text(l10n.keyboardShortcutsTitle),
                    subtitle: Text(l10n.keyboardShortcutsSubtitle),
                    trailing: const Icon(LucideIcons.chevronRight, size: 18),
                    onTap: () => showDesktopShortcutsDialog(context),
                  ),
                ],
              ),
            ),
            const SizedBox(height: TalachabiSpace.lg),
            _SectionHeader(l10n.sectionImportExport),
            Card(
              child: Column(
                children: [
                  ListTile(
                    key: const Key('settings_import_tile'),
                    leading: _SettingsIconBadge(
                      icon: LucideIcons.download,
                      color: c.primary,
                    ),
                    title: Text(l10n.importVaultTitle),
                    subtitle: Text(l10n.importVaultSubtitle),
                    trailing: const Icon(LucideIcons.chevronRight, size: 18),
                    onTap: () => _showImportDialog(context, ref),
                  ),
                  const Divider(),
                  ListTile(
                    key: const Key('settings_export_json_tile'),
                    leading: _SettingsIconBadge(
                      icon: LucideIcons.fileLock,
                      color: c.accent,
                    ),
                    title: Text(l10n.exportEncryptedTitle),
                    subtitle: Text(l10n.exportEncryptedSubtitle),
                    trailing: const Icon(LucideIcons.chevronRight, size: 18),
                    onTap: () => _exportEncryptedJson(context, ref),
                  ),
                  const Divider(),
                  ListTile(
                    key: const Key('settings_export_csv_tile'),
                    leading: _SettingsIconBadge(
                      icon: LucideIcons.fileWarning,
                      color: c.warning,
                    ),
                    title: Text(l10n.exportPlainCsvTitle),
                    subtitle: Text(l10n.exportPlainCsvSubtitle),
                    trailing: const Icon(LucideIcons.chevronRight, size: 18),
                    onTap: () => _exportPlainCsvWithWarning(context, ref),
                  ),
                ],
              ),
            ),
            const SizedBox(height: TalachabiSpace.lg),
            _SectionHeader(l10n.sectionAbout),
            Card(
              child: Column(
                children: [
                  ListTile(
                    key: const Key('about_version_tile'),
                    leading: _SettingsIconBadge(
                      icon: LucideIcons.info,
                      color: c.textMuted,
                    ),
                    title: Text(l10n.aboutVersion),
                    trailing: const Text('1.0.0'),
                  ),
                  const Divider(),
                  const _AppUpdateSettingsTile(),
                  const Divider(),
                  ListTile(
                    leading: _SettingsIconBadge(
                      icon: LucideIcons.scale,
                      color: c.textMuted,
                    ),
                    title: Text(l10n.aboutLicense),
                    trailing: Text(l10n.aboutLicenseValue),
                  ),
                  const Divider(),
                  ListTile(
                    leading: _SettingsIconBadge(
                      icon: LucideIcons.lock,
                      color: c.primary,
                    ),
                    title: Text(l10n.aboutCrypto),
                    subtitle: Text(l10n.aboutCryptoValue),
                  ),
                  const Divider(),
                  ListTile(
                    key: const Key('about_audit_status_tile'),
                    leading: _SettingsIconBadge(
                      icon: LucideIcons.shieldCheck,
                      color: c.accent,
                    ),
                    title: Text(l10n.aboutAuditStatus),
                    subtitle: Text(l10n.aboutAuditStatusValue),
                  ),
                  const Divider(),
                  ListTile(
                    key: const Key('about_bug_bounty_tile'),
                    leading: _SettingsIconBadge(
                      icon: LucideIcons.bug,
                      color: c.warning,
                    ),
                    title: Text(l10n.aboutBugBounty),
                    subtitle: Text(l10n.aboutBugBountyValue),
                  ),
                  const Divider(),
                  ListTile(
                    leading: _SettingsIconBadge(
                      icon: LucideIcons.codeXml,
                      color: c.accent,
                    ),
                    title: Text(l10n.aboutSource),
                    subtitle: Text(l10n.zeroKnowledgeFooter),
                  ),
                ],
              ),
            ),
            const SizedBox(height: TalachabiSpace.xl),
          ],
        ),
      ),
    );
  }
}

class _ChangeMasterPasswordDialog extends ConsumerStatefulWidget {
  const _ChangeMasterPasswordDialog();

  @override
  ConsumerState<_ChangeMasterPasswordDialog> createState() =>
      _ChangeMasterPasswordDialogState();
}

class _ChangeMasterPasswordDialogState
    extends ConsumerState<_ChangeMasterPasswordDialog> {
  final _currentCtrl = TextEditingController();
  final _newCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _currentCtrl.clear();
    _newCtrl.clear();
    _confirmCtrl.clear();
    _currentCtrl.dispose();
    _newCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final l10n = AppLocalizations.of(context);
    if (_newCtrl.text.length < 10) {
      setState(() => _error = l10n.passwordTooShortError);
      return;
    }
    if (_newCtrl.text != _confirmCtrl.text) {
      setState(() => _error = l10n.passwordMismatchError);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(vaultSessionProvider.notifier).changeMasterPassword(
            currentPassword: _currentCtrl.text,
            newPassword: _newCtrl.text,
          );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on AuthenticationFailedException {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = l10n.unlockWrongPassword;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = l10n.syncStateError;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final unlockedByRecovery =
        ref.watch(vaultSessionProvider).unlockedViaRecoveryKey;
    return AlertDialog(
      title: Text(l10n.changeMasterPassword),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!unlockedByRecovery) ...[
              TextField(
                controller: _currentCtrl,
                obscureText: true,
                decoration: InputDecoration(
                  labelText: l10n.currentPasswordLabel,
                ),
              ),
              const SizedBox(height: TalachabiSpace.sm),
            ],
            TextField(
              controller: _newCtrl,
              obscureText: true,
              decoration: InputDecoration(
                labelText: l10n.newPasswordLabel,
              ),
            ),
            const SizedBox(height: TalachabiSpace.sm),
            TextField(
              controller: _confirmCtrl,
              obscureText: true,
              decoration: InputDecoration(
                labelText: l10n.confirmNewPasswordLabel,
                errorText: _error,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: Text(l10n.save),
        ),
      ],
    );
  }
}

class _ImportVaultDialog extends ConsumerStatefulWidget {
  const _ImportVaultDialog();

  @override
  ConsumerState<_ImportVaultDialog> createState() => _ImportVaultDialogState();
}

class _ImportVaultDialogState extends ConsumerState<_ImportVaultDialog> {
  final _controller = TextEditingController();
  VaultImportFormat _format = VaultImportFormat.autoDetect;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _controller.clear();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final l10n = AppLocalizations.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final items = VaultImportExport.importFromString(
        _controller.text,
        format: _format,
      );
      if (items.isEmpty) {
        if (!mounted) return;
        setState(() {
          _busy = false;
          _error = l10n.importEmptyError;
        });
        return;
      }
      final importedCount =
          await ref.read(vaultSessionProvider.notifier).importItems(items);
      if (!mounted) return;
      Navigator.of(context).pop(importedCount);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = l10n.importEmptyError;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(l10n.importVaultTitle),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DropdownButtonFormField<VaultImportFormat>(
              initialValue: _format,
              decoration: InputDecoration(
                labelText: l10n.importFormatLabel,
              ),
              items: [
                DropdownMenuItem(
                  value: VaultImportFormat.autoDetect,
                  child: Text(l10n.importAutoDetect),
                ),
                const DropdownMenuItem(
                  value: VaultImportFormat.bitwardenJson,
                  child: Text('Bitwarden JSON'),
                ),
                const DropdownMenuItem(
                  value: VaultImportFormat.bitwardenCsv,
                  child: Text('Bitwarden CSV'),
                ),
                const DropdownMenuItem(
                  value: VaultImportFormat.chromeCsv,
                  child: Text('Chrome CSV'),
                ),
                const DropdownMenuItem(
                  value: VaultImportFormat.lastPassCsv,
                  child: Text('LastPass CSV'),
                ),
                const DropdownMenuItem(
                  value: VaultImportFormat.onePasswordCsv,
                  child: Text('1Password CSV'),
                ),
              ],
              onChanged: _busy
                  ? null
                  : (v) {
                      if (v != null) setState(() => _format = v);
                    },
            ),
            const SizedBox(height: TalachabiSpace.sm),
            TextField(
              key: const Key('import_text_field'),
              controller: _controller,
              maxLines: 6,
              decoration: InputDecoration(
                hintText: l10n.importPasteHint,
                errorText: _error,
              ),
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
          key: const Key('import_confirm_button'),
          onPressed: _busy ? null : _submit,
          child: Text(l10n.importAction),
        ),
      ],
    );
  }
}

class _DesktopOAuthConfigDialog extends ConsumerStatefulWidget {
  const _DesktopOAuthConfigDialog();

  @override
  ConsumerState<_DesktopOAuthConfigDialog> createState() =>
      _DesktopOAuthConfigDialogState();
}

class _DesktopOAuthConfigDialogState
    extends ConsumerState<_DesktopOAuthConfigDialog> {
  final _clientIdCtrl = TextEditingController();
  final _clientSecretCtrl = TextEditingController();
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _loadExisting();
  }

  Future<void> _loadExisting() async {
    final cfg = await ref.read(desktopGoogleOAuthProvider).loadConfig();
    if (!mounted) return;
    _clientIdCtrl.text = cfg.clientId;
    _clientSecretCtrl.text = cfg.clientSecret;
    setState(() => _loading = false);
  }

  @override
  void dispose() {
    _clientIdCtrl.clear();
    _clientSecretCtrl.clear();
    _clientIdCtrl.dispose();
    _clientSecretCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    await ref.read(desktopGoogleOAuthProvider).saveConfig(
          DesktopOAuthConfig(
            clientId: _clientIdCtrl.text.trim(),
            clientSecret: _clientSecretCtrl.text.trim(),
          ),
        );
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      key: const Key('desktop_oauth_config_dialog'),
      title: Text(l10n.desktopOAuthConfigTitle),
      content: _loading
          ? const SizedBox(
              height: 64,
              child: Center(child: CircularProgressIndicator()),
            )
          : SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    key: const Key('desktop_oauth_client_id_field'),
                    controller: _clientIdCtrl,
                    autocorrect: false,
                    decoration: InputDecoration(
                      labelText: l10n.desktopOAuthClientIdLabel,
                      hintText: '1234567890-xxxx.apps.googleusercontent.com',
                    ),
                  ),
                  const SizedBox(height: TalachabiSpace.sm),
                  TextField(
                    key: const Key('desktop_oauth_client_secret_field'),
                    controller: _clientSecretCtrl,
                    obscureText: true,
                    autocorrect: false,
                    decoration: InputDecoration(
                      labelText: l10n.desktopOAuthClientSecretLabel,
                    ),
                  ),
                ],
              ),
            ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const Key('desktop_oauth_save_button'),
          onPressed: _saving || _loading ? null : _save,
          child: Text(l10n.save),
        ),
      ],
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(
        left: TalachabiSpace.xs,
        bottom: TalachabiSpace.xs,
      ),
      child: Text(
        title.toUpperCase(),
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
              letterSpacing: 0.9,
              fontWeight: FontWeight.w600,
              color: context.tc.textMuted,
            ),
      ),
    );
  }
}

class _SettingsIconBadge extends StatelessWidget {
  const _SettingsIconBadge({
    required this.icon,
    required this.color,
  });

  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Icon(icon, size: 18, color: color),
    );
  }
}

class _SettingsHeroCard extends StatelessWidget {
  const _SettingsHeroCard({
    required this.accountEmail,
    required this.itemCount,
    required this.syncStatus,
    this.onSyncTap,
  });

  final String? accountEmail;
  final int itemCount;
  final SyncStatus syncStatus;
  final VoidCallback? onSyncTap;

  @override
  Widget build(BuildContext context) {
    final c = context.tc;
    final l10n = AppLocalizations.of(context);
    return Container(
      padding: const EdgeInsets.all(TalachabiSpace.md),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: c.primary.withValues(alpha: 0.32)),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            c.primary.withValues(alpha: 0.12),
            c.surface,
            c.accent.withValues(alpha: 0.06),
          ],
        ),
      ),
      child: Row(
        children: [
          const TalachabiLockIcon(isUnlocked: true, size: 46),
          const SizedBox(width: TalachabiSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.appName,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
                const SizedBox(height: 2),
                Text(
                  accountEmail ?? l10n.unlockLocalVaultLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: c.textMuted,
                      ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: c.surface2,
                        borderRadius: BorderRadius.circular(
                          TalachabiSpace.radiusPill,
                        ),
                        border: Border.all(color: c.border),
                      ),
                      child: Text(
                        '$itemCount ${l10n.navVault}',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: c.text,
                            ),
                      ),
                    ),
                    if (syncStatus.isSignedIn)
                      SyncStatusBadge(
                        status: syncStatus,
                        compact: true,
                        onTap: onSyncTap,
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AppUpdateSettingsTile extends StatefulWidget {
  const _AppUpdateSettingsTile();

  @override
  State<_AppUpdateSettingsTile> createState() => _AppUpdateSettingsTileState();
}

class _AppUpdateSettingsTileState extends State<_AppUpdateSettingsTile> {
  InstalledAppInfo? _appInfo;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    _loadAppInfo();
  }

  Future<void> _loadAppInfo() async {
    final info = await AppUpdateService.instance.getInstalledAppInfo();
    if (!mounted) return;
    if (info != null) {
      setState(() => _appInfo = info);
    }
  }

  Future<void> _checkForUpdates() async {
    if (_checking) return;
    setState(() => _checking = true);
    final isBn = Localizations.localeOf(context).languageCode == 'bn';
    try {
      final result =
          await AppUpdateService.instance.checkForUpdate(isManual: true);
      if (!mounted) return;

      if (result.installed != null && _appInfo == null) {
        setState(() => _appInfo = result.installed);
      }

      if (result.hasInstallableUpdate) {
        setState(() => _checking = false);
        await AppUpdateDialog.show(context, result);
        return;
      }

      final message = switch (result.status) {
        UpdateCheckStatus.upToDate => isBn
            ? 'আপনি তালাচাবির সর্বশেষ সংস্করণ ব্যবহার করছেন।'
            : 'You are already on the latest version of Talachabi.',
        UpdateCheckStatus.offline => isBn
            ? 'ইন্টারনেট সংযোগ নেই। অনলাইনে এসে আবার চেষ্টা করুন।'
            : 'You appear to be offline. Reconnect and try again.',
        UpdateCheckStatus.noMatchingApk => isBn
            ? 'আপনার ডিভাইসের জন্য এখনো কোনো ইনস্টলার রিলিজ প্রকাশ হয়নি।'
            : 'No compatible installer release is published for your platform yet.',
        UpdateCheckStatus.unsupportedPlatform => isBn
            ? 'এই প্ল্যাটফর্মে ইন-অ্যাপ আপডেট সমর্থিত নয়।'
            : 'In-app updates are not supported on this platform.',
        UpdateCheckStatus.updateAvailable =>
          isBn ? 'আপডেট পাওয়া গেছে।' : 'Update available.',
      };

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    } finally {
      if (mounted) {
        setState(() => _checking = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.tc;
    final isBn = Localizations.localeOf(context).languageCode == 'bn';
    final versionLabel = _appInfo?.formattedLabel ??
        'v${AppUpdateService.buildVersionName} (Build ${AppUpdateService.buildVersionCode})';
    final subtitleText = _checking
        ? (isBn ? 'আপডেট খোঁজা হচ্ছে...' : 'Checking for updates...')
        : (isBn
            ? '$versionLabel • আপডেট দেখতে ট্যাপ করুন'
            : '$versionLabel • Tap to check');

    return ListTile(
      key: const Key('settings_app_update_tile'),
      leading: _checking
          ? SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: c.primary,
              ),
            )
          : Icon(LucideIcons.cloudDownload, color: c.primary),
      title: Text(isBn ? 'অ্যাপ আপডেট' : 'App Update'),
      subtitle: Text(subtitleText),
      trailing: const Icon(LucideIcons.chevronRight, size: 18),
      enabled: !_checking,
      onTap: _checkForUpdates,
    );
  }
}

class _WindowsAutoStartTile extends StatefulWidget {
  const _WindowsAutoStartTile();

  @override
  State<_WindowsAutoStartTile> createState() => _WindowsAutoStartTileState();
}

class _WindowsAutoStartTileState extends State<_WindowsAutoStartTile> {
  bool _enabled = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final enabled =
        await AppUpdateService.instance.getWindowsAutoStartEnabled();
    if (!mounted) return;
    setState(() {
      _enabled = enabled;
      _loading = false;
    });
  }

  Future<void> _toggle(bool next) async {
    setState(() => _loading = true);
    final ok =
        await AppUpdateService.instance.setWindowsAutoStartEnabled(next);
    if (!mounted) return;
    setState(() {
      if (ok) _enabled = next;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final isBn = Localizations.localeOf(context).languageCode == 'bn';
    return SwitchListTile(
      key: const Key('settings_windows_autostart_tile'),
      secondary: const Icon(LucideIcons.power),
      title: Text(isBn ? 'উইন্ডোজ চালু হলে অটো রান' : 'Launch on Windows startup'),
      subtitle: Text(
        isBn
            ? 'কম্পিউটার চালু হলে তালাচাবি স্বয়ংক্রিয়ভাবে খুলবে'
            : 'Start Talachabi automatically when you sign in to Windows',
      ),
      value: _enabled,
      onChanged: _loading ? null : _toggle,
    );
  }
}
