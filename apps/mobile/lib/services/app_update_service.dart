import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Native package & ABI metadata reported by Android `MainActivity`.
@immutable
class InstalledAppInfo {
  const InstalledAppInfo({
    required this.versionName,
    required this.versionCode,
    required this.rawVersionCode,
    required this.primaryAbi,
    required this.supportedAbis,
  });

  final String versionName;

  /// Pure un-multiplied Flutter build number (safe for `--split-per-abi`).
  final int versionCode;

  /// Raw Android PackageManager versionCode (e.g. 2008 for arm64-v8a build 8).
  final int rawVersionCode;
  final String primaryAbi;
  final List<String> supportedAbis;

  String get formattedLabel => 'v$versionName (Build $versionCode)';
}

/// Metadata for a single ABI-specific APK inside `version.json`.
@immutable
class UpdateApkArtifact {
  const UpdateApkArtifact({
    required this.abi,
    required this.url,
    required this.sha256,
    required this.sizeMb,
  });

  final String abi;
  final String url;
  final String sha256;
  final double sizeMb;

  factory UpdateApkArtifact.fromJson(String abi, Map<String, dynamic> json) {
    return UpdateApkArtifact(
      abi: abi,
      url: (json['url'] as String? ?? '').trim(),
      sha256: (json['sha256'] as String? ?? '').trim().toLowerCase(),
      sizeMb: (json['size_mb'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

/// Parsed representation of root `version.json`.
@immutable
class RemoteReleaseManifest {
  const RemoteReleaseManifest({
    required this.latestVersion,
    required this.latestVersionCode,
    required this.minSupportedVersionCode,
    required this.mandatory,
    required this.changelog,
    required this.apks,
    required this.rawJson,
    this.releasedAt,
  });

  final String latestVersion;
  final int latestVersionCode;
  final int minSupportedVersionCode;
  final bool mandatory;
  final List<String> changelog;
  final Map<String, UpdateApkArtifact> apks;
  final String rawJson;
  final String? releasedAt;

  static RemoteReleaseManifest? tryParse(String rawJson) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map<String, dynamic>) return null;

      final latestVersion = (decoded['latest_version'] as String? ?? '').trim();
      final latestCode = (decoded['latest_version_code'] as num?)?.toInt();
      if (latestVersion.isEmpty || latestCode == null || latestCode <= 0) {
        return null;
      }

      final minCode =
          (decoded['min_supported_version_code'] as num?)?.toInt() ?? 1;
      final mandatory = decoded['mandatory'] as bool? ?? true;
      final releasedAt = decoded['released_at'] as String?;

      final rawChangelog = decoded['changelog'];
      final changelog = <String>[];
      if (rawChangelog is List) {
        for (final entry in rawChangelog) {
          final text = entry?.toString().trim() ?? '';
          if (text.isNotEmpty) changelog.add(text);
        }
      }

      final apks = <String, UpdateApkArtifact>{};
      final rawApks = decoded['apks'];
      if (rawApks is Map) {
        for (final entry in rawApks.entries) {
          final abi = entry.key.toString().trim();
          final value = entry.value;
          if (abi.isNotEmpty && value is Map<String, dynamic>) {
            final artifact = UpdateApkArtifact.fromJson(abi, value);
            if (artifact.url.isNotEmpty && artifact.sha256.length == 64) {
              apks[abi] = artifact;
            }
          }
        }
      }

      return RemoteReleaseManifest(
        latestVersion: latestVersion,
        latestVersionCode: latestCode,
        minSupportedVersionCode: minCode,
        mandatory: mandatory,
        changelog: List.unmodifiable(changelog),
        apks: Map.unmodifiable(apks),
        rawJson: rawJson,
        releasedAt: releasedAt,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Outcome of an update check.
enum UpdateCheckStatus {
  updateAvailable,
  upToDate,
  offline,
  noMatchingApk,
  unsupportedPlatform,
}

/// Structured update check result consumed by `AppUpdateDialog` and Settings.
@immutable
class UpdateCheckResult {
  const UpdateCheckResult({
    required this.status,
    this.installed,
    this.manifest,
    this.matchedArtifact,
    this.isFromCache = false,
  });

  final UpdateCheckStatus status;
  final InstalledAppInfo? installed;
  final RemoteReleaseManifest? manifest;
  final UpdateApkArtifact? matchedArtifact;
  final bool isFromCache;

  bool get hasInstallableUpdate =>
      status == UpdateCheckStatus.updateAvailable &&
      installed != null &&
      manifest != null &&
      matchedArtifact != null;
}

/// Streaming download + SHA-256 verification progress snapshot.
@immutable
class DownloadProgress {
  const DownloadProgress({
    required this.progress,
    required this.downloadedMb,
    required this.totalMb,
    this.isVerifying = false,
  });

  /// Normalized 0.0–1.0 progress (or null if total length is unknown).
  final double? progress;
  final double downloadedMb;
  final double totalMb;
  final bool isVerifying;
}

/// Thrown when a downloaded APK fails strict SHA-256 integrity verification.
class UpdateIntegrityException implements Exception {
  const UpdateIntegrityException(this.message);

  final String message;

  @override
  String toString() => 'UpdateIntegrityException: $message';
}

/// Zero-Rate-Limit, Anti-Bypass, SHA-256 Verified In-App Auto-Update Service.
///
/// Fetches `version.json` directly from GitHub Raw with jsDelivr CDN fallback
/// (0 API rate limits, 0 backend cost) and enforces mandatory updates even when
/// launched offline via a persisted `SharedPreferences` cache.
class AppUpdateService {
  AppUpdateService({
    http.Client? httpClient,
    MethodChannel? channel,
    Future<Directory> Function()? tempDirProvider,
    Future<SharedPreferences> Function()? prefsProvider,
    bool? isAndroidOverride,
    DateTime Function()? clock,
  })  : _httpClient = httpClient,
        _channel = channel ?? const MethodChannel(channelName),
        _tempDirProvider = tempDirProvider ?? getTemporaryDirectory,
        _prefsProvider = prefsProvider ?? SharedPreferences.getInstance,
        _isAndroidOverride = isAndroidOverride,
        _clock = clock ?? DateTime.now;

  static final AppUpdateService instance = AppUpdateService();

  static const String channelName = 'com.talachabi.talachabi/updater';
  static const String repoOwner = 'mdalamins20';
  static const String repoName = 'talachabi';
  static const String defaultBranch = 'main';

  static const Duration fetchTimeout = Duration(seconds: 8);
  static const Duration downloadConnectTimeout = Duration(seconds: 15);
  static const String _cachedManifestKey =
      'talachabi_cached_mandatory_update_json_v1';
  static const String _updatesDirName = 'updates';

  final http.Client? _httpClient;
  final MethodChannel _channel;
  final Future<Directory> Function() _tempDirProvider;
  final Future<SharedPreferences> Function() _prefsProvider;
  final bool? _isAndroidOverride;
  final DateTime Function() _clock;

  bool get isSupportedPlatform =>
      _isAndroidOverride ??
      (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);

  Uri _primaryManifestUri(int epochMs) => Uri.parse(
        'https://raw.githubusercontent.com/$repoOwner/$repoName/$defaultBranch/version.json?t=$epochMs',
      );

  Uri _fallbackManifestUri(int epochMs) => Uri.parse(
        'https://cdn.jsdelivr.net/gh/$repoOwner/$repoName@$defaultBranch/version.json?t=$epochMs',
      );

  /// Queries Android native `PackageInfo` + pure `talachabi_build_number` + ABIs.
  Future<InstalledAppInfo?> getInstalledAppInfo() async {
    if (!isSupportedPlatform) return null;
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('getAppInfo');
      if (raw == null) return null;
      final versionName = (raw['versionName'] as String? ?? '1.0.0').trim();
      final versionCode = (raw['versionCode'] as num?)?.toInt() ?? 1;
      final rawVersionCode =
          (raw['rawVersionCode'] as num?)?.toInt() ?? versionCode;
      final primaryAbi = (raw['primaryAbi'] as String? ?? '').trim();
      final rawAbis = raw['supportedAbis'];
      final supportedAbis = <String>[];
      if (rawAbis is List) {
        for (final abi in rawAbis) {
          final value = abi?.toString().trim() ?? '';
          if (value.isNotEmpty) supportedAbis.add(value);
        }
      }
      if (supportedAbis.isEmpty && primaryAbi.isNotEmpty) {
        supportedAbis.add(primaryAbi);
      }
      return InstalledAppInfo(
        versionName: versionName,
        versionCode: versionCode,
        rawVersionCode: rawVersionCode,
        primaryAbi: primaryAbi,
        supportedAbis: List.unmodifiable(supportedAbis),
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// Checks whether an update is available using Dual-Endpoint fetch + Offline Anti-Bypass cache.
  Future<UpdateCheckResult> checkForUpdate({bool isManual = false}) async {
    if (!isSupportedPlatform) {
      return const UpdateCheckResult(
        status: UpdateCheckStatus.unsupportedPlatform,
      );
    }

    final installed = await getInstalledAppInfo();
    if (installed == null) {
      return const UpdateCheckResult(
        status: UpdateCheckStatus.unsupportedPlatform,
      );
    }

    final remote = await _fetchRemoteManifest();
    if (remote != null) {
      return _evaluateManifest(
        installed: installed,
        manifest: remote,
        isFromCache: false,
      );
    }

    // Both endpoints failed (offline or network unreachable).
    // Enforce offline anti-bypass cache if a newer mandatory version was previously seen.
    final cached = await _readCachedManifest();
    if (cached != null) {
      if (installed.versionCode >= cached.latestVersionCode) {
        await _clearCachedManifestAndArtifacts();
        return UpdateCheckResult(
          status: UpdateCheckStatus.offline,
          installed: installed,
        );
      }
      return _evaluateManifest(
        installed: installed,
        manifest: cached,
        isFromCache: true,
      );
    }

    return UpdateCheckResult(
      status: UpdateCheckStatus.offline,
      installed: installed,
    );
  }

  Future<UpdateCheckResult> _evaluateManifest({
    required InstalledAppInfo installed,
    required RemoteReleaseManifest manifest,
    required bool isFromCache,
  }) async {
    if (installed.versionCode >= manifest.latestVersionCode) {
      await _clearCachedManifestAndArtifacts();
      return UpdateCheckResult(
        status: UpdateCheckStatus.upToDate,
        installed: installed,
        manifest: manifest,
      );
    }

    final matched = matchAbiArtifact(installed, manifest);
    if (matched == null) {
      // Do not lock out the user if version.json has no matching APK artifact yet.
      return UpdateCheckResult(
        status: UpdateCheckStatus.noMatchingApk,
        installed: installed,
        manifest: manifest,
        isFromCache: isFromCache,
      );
    }

    if (!isFromCache) {
      await _persistCachedManifest(manifest.rawJson);
    }

    return UpdateCheckResult(
      status: UpdateCheckStatus.updateAvailable,
      installed: installed,
      manifest: manifest,
      matchedArtifact: matched,
      isFromCache: isFromCache,
    );
  }

  /// Selects the highest-priority ABI artifact supported by the current device.
  UpdateApkArtifact? matchAbiArtifact(
    InstalledAppInfo installed,
    RemoteReleaseManifest manifest,
  ) {
    for (final abi in installed.supportedAbis) {
      final artifact = manifest.apks[abi];
      if (artifact != null) return artifact;
    }
    if (installed.primaryAbi.isNotEmpty) {
      final primary = manifest.apks[installed.primaryAbi];
      if (primary != null) return primary;
    }
    return manifest.apks['universal'];
  }

  /// Downloads the matched APK via streaming I/O and strictly verifies SHA-256.
  ///
  /// Throws [UpdateIntegrityException] and deletes the file immediately if the
  /// SHA-256 digest does not match [artifact.sha256].
  Future<String> downloadAndVerifyApk({
    required UpdateApkArtifact artifact,
    required void Function(DownloadProgress progress) onProgress,
  }) async {
    final uri = Uri.tryParse(artifact.url);
    if (uri == null || uri.scheme != 'https') {
      throw const UpdateIntegrityException(
        'Invalid or non-HTTPS APK download URL.',
      );
    }

    final expectedHash = artifact.sha256.trim().toLowerCase();
    if (expectedHash.length != 64) {
      throw const UpdateIntegrityException(
        'Release manifest is missing a valid SHA-256 checksum.',
      );
    }

    final tempDir = await _tempDirProvider();
    final updatesDir = Directory(
      '${tempDir.path}${Platform.pathSeparator}$_updatesDirName',
    );
    if (!await updatesDir.exists()) {
      await updatesDir.create(recursive: true);
    }

    final safeAbi = artifact.abi.replaceAll(RegExp(r'[^a-zA-Z0-9_\-]'), '_');
    final targetFile = File(
      '${updatesDir.path}${Platform.pathSeparator}talachabi_$safeAbi.apk',
    );

    if (await targetFile.exists()) {
      await targetFile.delete();
    }

    final ownsClient = _httpClient == null;
    final client = _httpClient ?? http.Client();
    IOSink? sink;

    try {
      final request = http.Request('GET', uri)
        ..headers['Cache-Control'] = 'no-cache'
        ..headers['Pragma'] = 'no-cache';

      final response = await client.send(request).timeout(downloadConnectTimeout);
      if (response.statusCode != 200) {
        throw HttpException(
          'Download failed with HTTP ${response.statusCode}',
          uri: uri,
        );
      }

      final contentLength = response.contentLength ?? 0;
      final expectedTotalBytes = contentLength > 0
          ? contentLength
          : (artifact.sizeMb > 0 ? (artifact.sizeMb * 1024 * 1024).round() : 0);
      final totalMb = expectedTotalBytes > 0
          ? expectedTotalBytes / (1024 * 1024)
          : artifact.sizeMb;

      sink = targetFile.openWrite();
      var downloadedBytes = 0;

      await for (final chunk in response.stream) {
        sink.add(chunk);
        downloadedBytes += chunk.length;
        final downloadedMb = downloadedBytes / (1024 * 1024);
        final progress = expectedTotalBytes > 0
            ? (downloadedBytes / expectedTotalBytes).clamp(0.0, 1.0)
            : null;
        onProgress(
          DownloadProgress(
            progress: progress,
            downloadedMb: downloadedMb,
            totalMb: totalMb > 0 ? totalMb : downloadedMb,
          ),
        );
      }

      await sink.flush();
      await sink.close();
      sink = null;

      final finalBytes = await targetFile.length();
      final finalMb = finalBytes / (1024 * 1024);
      onProgress(
        DownloadProgress(
          progress: 1.0,
          downloadedMb: finalMb,
          totalMb: totalMb > 0 ? totalMb : finalMb,
          isVerifying: true,
        ),
      );

      final actualDigest = await sha256.bind(targetFile.openRead()).first;
      final actualHash = actualDigest.toString().toLowerCase();

      if (actualHash != expectedHash) {
        await _safeDeleteFile(targetFile);
        throw const UpdateIntegrityException(
          'SHA-256 verification failed. The downloaded APK was deleted for your safety.',
        );
      }

      return targetFile.path;
    } catch (e) {
      if (sink != null) {
        try {
          await sink.close();
        } catch (_) {
          // Ignore close failures on aborted streams.
        }
      }
      await _safeDeleteFile(targetFile);
      rethrow;
    } finally {
      if (ownsClient) {
        client.close();
      }
    }
  }

  Future<bool> canInstallPackages() async {
    if (!isSupportedPlatform) return false;
    try {
      return await _channel.invokeMethod<bool>('canInstallPackages') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> openInstallPermissionSettings() async {
    if (!isSupportedPlatform) return false;
    try {
      return await _channel
              .invokeMethod<bool>('openInstallPermissionSettings') ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> installApk(String filePath) async {
    if (!isSupportedPlatform) return false;
    try {
      return await _channel.invokeMethod<bool>(
            'installApk',
            <String, Object>{'filePath': filePath},
          ) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<void> exitApp() async {
    if (!isSupportedPlatform) return;
    try {
      await _channel.invokeMethod<void>('exitApp');
    } catch (_) {
      // Fallback if native channel is unavailable.
      await SystemNavigator.pop();
    }
  }

  Future<RemoteReleaseManifest?> _fetchRemoteManifest() async {
    final epochMs = _clock().millisecondsSinceEpoch;
    final endpoints = <Uri>[
      _primaryManifestUri(epochMs),
      _fallbackManifestUri(epochMs),
    ];

    final ownsClient = _httpClient == null;
    final client = _httpClient ?? http.Client();
    try {
      for (final uri in endpoints) {
        try {
          final response = await client.get(
            uri,
            headers: const <String, String>{
              'Cache-Control': 'no-cache',
              'Pragma': 'no-cache',
              'Accept': 'application/json',
            },
          ).timeout(fetchTimeout);

          if (response.statusCode == 200) {
            final body = utf8.decode(response.bodyBytes, allowMalformed: true);
            final parsed = RemoteReleaseManifest.tryParse(body);
            if (parsed != null) return parsed;
          }
        } catch (_) {
          // Try next zero-rate-limit endpoint.
        }
      }
      return null;
    } finally {
      if (ownsClient) {
        client.close();
      }
    }
  }

  Future<void> _persistCachedManifest(String rawJson) async {
    try {
      final prefs = await _prefsProvider();
      await prefs.setString(_cachedManifestKey, rawJson);
    } catch (_) {
      // Ignore storage errors; online check already succeeded.
    }
  }

  Future<RemoteReleaseManifest?> _readCachedManifest() async {
    try {
      final prefs = await _prefsProvider();
      final raw = prefs.getString(_cachedManifestKey);
      if (raw == null || raw.isEmpty) return null;
      return RemoteReleaseManifest.tryParse(raw);
    } catch (_) {
      return null;
    }
  }

  Future<void> _clearCachedManifestAndArtifacts() async {
    try {
      final prefs = await _prefsProvider();
      await prefs.remove(_cachedManifestKey);
    } catch (_) {
      // Best-effort cache cleanup.
    }

    try {
      final tempDir = await _tempDirProvider();
      final updatesDir = Directory(
        '${tempDir.path}${Platform.pathSeparator}$_updatesDirName',
      );
      if (await updatesDir.exists()) {
        await for (final entity in updatesDir.list()) {
          if (entity is File && entity.path.toLowerCase().endsWith('.apk')) {
            await _safeDeleteFile(entity);
          }
        }
      }
    } catch (_) {
      // Best-effort temp APK cleanup.
    }
  }

  Future<void> _safeDeleteFile(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {
      // Ignore file deletion races.
    }
  }
}
