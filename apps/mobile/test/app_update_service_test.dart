import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:talachabi/services/app_update_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel(AppUpdateService.channelName);
  late Directory tempDir;

  String buildManifestJson({
    required int versionCode,
    String versionName = '2026.12.10',
    Map<String, dynamic>? apks,
  }) {
    final validHash = sha256.convert(utf8.encode('valid-apk-bytes')).toString();
    return jsonEncode(<String, dynamic>{
      'latest_version': versionName,
      'latest_version_code': versionCode,
      'min_supported_version_code': 1,
      'mandatory': true,
      'changelog': <String>['✨ Auto-update support', '🔒 Hardened ProGuard'],
      'apks': apks ??
          <String, dynamic>{
            'arm64-v8a': <String, dynamic>{
              'url':
                  'https://github.com/mdalamins20/talachabi/releases/download/v2026.12.10%2B$versionCode/Talachabi-arm64.apk',
              'sha256': validHash,
              'size_mb': 14.2,
            },
            'armeabi-v7a': <String, dynamic>{
              'url':
                  'https://github.com/mdalamins20/talachabi/releases/download/v2026.12.10%2B$versionCode/Talachabi-v7a.apk',
              'sha256': validHash,
              'size_mb': 13.1,
            },
          },
    });
  }

  http.Response utf8JsonResponse(String body, [int statusCode = 200]) {
    return http.Response.bytes(
      utf8.encode(body),
      statusCode,
      headers: const <String, String>{
        'content-type': 'application/json; charset=utf-8',
      },
    );
  }

  void mockInstalledInfo({
    int versionCode = 8,
    List<String> supportedAbis = const ['arm64-v8a', 'armeabi-v7a'],
  }) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'getAppInfo':
          return <String, dynamic>{
            'versionName': '1.0.0',
            'versionCode': versionCode,
            'rawVersionCode': 2000 + versionCode,
            'primaryAbi': supportedAbis.first,
            'supportedAbis': supportedAbis,
          };
        case 'canInstallPackages':
          return true;
        case 'installApk':
          return true;
        default:
          return null;
      }
    });
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tempDir = await Directory.systemTemp.createTemp('talachabi_update_test_');
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('falls back to jsDelivr CDN when raw.githubusercontent.com fails',
      () async {
    mockInstalledInfo(versionCode: 8);
    final visitedHosts = <String>[];

    final client = MockClient((request) async {
      visitedHosts.add(request.url.host);
      if (request.url.host == 'raw.githubusercontent.com') {
        return http.Response('Service Unavailable', 503);
      }
      if (request.url.host == 'cdn.jsdelivr.net') {
        return utf8JsonResponse(buildManifestJson(versionCode: 9));
      }
      return http.Response('Not Found', 404);
    });

    final service = AppUpdateService(
      httpClient: client,
      tempDirProvider: () async => tempDir,
      isAndroidOverride: true,
    );

    final result = await service.checkForUpdate();
    expect(visitedHosts, ['raw.githubusercontent.com', 'cdn.jsdelivr.net']);
    expect(result.status, UpdateCheckStatus.updateAvailable);
    expect(result.hasInstallableUpdate, isTrue);
    expect(result.matchedArtifact?.abi, 'arm64-v8a');
    expect(result.isFromCache, isFalse);
  });

  test('enforces cached mandatory update when launched offline (anti-bypass)',
      () async {
    mockInstalledInfo(versionCode: 8);

    // 1. Online launch detects build 9 and caches it in SharedPreferences.
    final onlineService = AppUpdateService(
      httpClient: MockClient(
        (_) async => utf8JsonResponse(buildManifestJson(versionCode: 9)),
      ),
      tempDirProvider: () async => tempDir,
      isAndroidOverride: true,
    );
    final onlineResult = await onlineService.checkForUpdate();
    expect(onlineResult.hasInstallableUpdate, isTrue);

    // 2. Subsequent offline launch still enforces mandatory update from cache.
    final offlineService = AppUpdateService(
      httpClient: MockClient((_) async => throw const SocketException('Offline')),
      tempDirProvider: () async => tempDir,
      isAndroidOverride: true,
    );
    final offlineResult = await offlineService.checkForUpdate();
    expect(offlineResult.status, UpdateCheckStatus.updateAvailable);
    expect(offlineResult.hasInstallableUpdate, isTrue);
    expect(offlineResult.isFromCache, isTrue);
    expect(offlineResult.manifest?.latestVersionCode, 9);
  });

  test('clears cached manifest and leftover APKs once installed build catches up',
      () async {
    mockInstalledInfo(versionCode: 8);

    // Seed cache with build 9 + leftover APK file.
    final updatesDir = Directory('${tempDir.path}/updates')..createSync();
    final leftoverApk = File('${updatesDir.path}/talachabi_arm64-v8a.apk')
      ..writeAsBytesSync([1, 2, 3, 4]);

    final onlineService = AppUpdateService(
      httpClient: MockClient(
        (_) async => utf8JsonResponse(buildManifestJson(versionCode: 9)),
      ),
      tempDirProvider: () async => tempDir,
      isAndroidOverride: true,
    );
    await onlineService.checkForUpdate();

    // User upgrades app to build 9 -> cache & leftover APK must be deleted.
    mockInstalledInfo(versionCode: 9);
    final upgradedResult = await onlineService.checkForUpdate();
    expect(upgradedResult.status, UpdateCheckStatus.upToDate);
    expect(await leftoverApk.exists(), isFalse);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('talachabi_cached_mandatory_update_json_v1'), isNull);
  });

  test('matches device supportedAbis in priority order', () async {
    mockInstalledInfo(
      versionCode: 8,
      supportedAbis: const ['x86_64', 'armeabi-v7a'],
    );
    final service = AppUpdateService(
      httpClient: MockClient(
        (_) async => utf8JsonResponse(buildManifestJson(versionCode: 10)),
      ),
      tempDirProvider: () async => tempDir,
      isAndroidOverride: true,
    );

    final result = await service.checkForUpdate();
    expect(result.hasInstallableUpdate, isTrue);
    // x86_64 is absent in mock manifest, so second priority armeabi-v7a matches.
    expect(result.matchedArtifact?.abi, 'armeabi-v7a');
  });

  test('deletes APK and throws UpdateIntegrityException on SHA-256 mismatch',
      () async {
    final payload = utf8.encode('tampered-apk-payload');
    final wrongExpectedHash =
        sha256.convert(utf8.encode('expected-genuine-apk')).toString();

    final service = AppUpdateService(
      httpClient: MockClient.streaming((request, bodyStream) async {
        return http.StreamedResponse(
          Stream<List<int>>.value(payload),
          200,
          contentLength: payload.length,
        );
      }),
      tempDirProvider: () async => tempDir,
      isAndroidOverride: true,
    );

    final artifact = UpdateApkArtifact(
      abi: 'arm64-v8a',
      url: 'https://github.com/mdalamins20/talachabi/releases/download/v1/app.apk',
      sha256: wrongExpectedHash,
      sizeMb: 1.0,
    );

    await expectLater(
      () => service.downloadAndVerifyApk(
        artifact: artifact,
        onProgress: (_) {},
      ),
      throwsA(isA<UpdateIntegrityException>()),
    );

    final targetFile = File('${tempDir.path}/updates/talachabi_arm64-v8a.apk');
    expect(await targetFile.exists(), isFalse);
  });

  test('streaming download succeeds when SHA-256 matches exactly', () async {
    final payload = utf8.encode('genuine-talachabi-apk-bytes');
    final expectedHash = sha256.convert(payload).toString();
    final progressEvents = <DownloadProgress>[];

    final service = AppUpdateService(
      httpClient: MockClient.streaming((request, bodyStream) async {
        return http.StreamedResponse(
          Stream<List<int>>.value(payload),
          200,
          contentLength: payload.length,
        );
      }),
      tempDirProvider: () async => tempDir,
      isAndroidOverride: true,
    );

    final artifact = UpdateApkArtifact(
      abi: 'arm64-v8a',
      url: 'https://github.com/mdalamins20/talachabi/releases/download/v1/app.apk',
      sha256: expectedHash.toUpperCase(), // verify case-insensitive match
      sizeMb: 1.0,
    );

    final path = await service.downloadAndVerifyApk(
      artifact: artifact,
      onProgress: progressEvents.add,
    );

    expect(await File(path).exists(), isTrue);
    expect(progressEvents.any((e) => e.isVerifying), isTrue);
  });

  test('matches Windows .exe installer from downloads map on Desktop',
      () async {
    final validHash =
        sha256.convert(utf8.encode('windows-setup-exe-bytes')).toString();
    final manifestJson = jsonEncode(<String, dynamic>{
      'latest_version': '2026.12.11',
      'latest_version_code': AppUpdateService.buildVersionCode + 1,
      'min_supported_version_code': 1,
      'mandatory': true,
      'changelog': <String>['✨ Windows Setup Installer + Sidebar redesign'],
      'apks': <String, dynamic>{},
      'downloads': <String, dynamic>{
        'windows': <String, dynamic>{
          'filename': 'Talachabi-v2026.12.11-b14-windows-x64-setup.exe',
          'url':
              'https://github.com/mdalamins20/talachabi/releases/download/v2026.12.11%2B14/Talachabi-v2026.12.11-b14-windows-x64-setup.exe',
          'sha256': validHash,
          'size_mb': 19.4,
        },
      },
    });

    final service = AppUpdateService(
      httpClient: MockClient((_) async => utf8JsonResponse(manifestJson)),
      tempDirProvider: () async => tempDir,
      platformOverride: TargetPlatform.windows,
    );

    final result = await service.checkForUpdate();
    expect(result.status, UpdateCheckStatus.updateAvailable);
    expect(result.hasInstallableUpdate, isTrue);
    expect(result.matchedArtifact?.abi, 'windows');
    expect(result.matchedArtifact?.filename.endsWith('.exe'), isTrue);
  });
}
