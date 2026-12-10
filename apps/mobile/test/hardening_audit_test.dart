import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sodium/sodium_sumo.dart';
import 'package:talachabi/l10n/generated/app_localizations.dart';
import 'package:talachabi/state/app_providers.dart';
import 'package:talachabi/ui/core/theme/talachabi_theme.dart';
import 'package:talachabi/ui/features/settings/settings_screen.dart';

import 'test_helpers.dart';

/// Resolves the monorepo root from `apps/mobile` regardless of runner working dir.
Directory _monorepoRoot() {
  final cwd = Directory.current;
  if (File('${cwd.path}${Platform.pathSeparator}LICENSE').existsSync()) {
    return cwd;
  }
  final parent2 = cwd.parent.parent;
  if (File('${parent2.path}${Platform.pathSeparator}LICENSE').existsSync()) {
    return parent2;
  }
  throw StateError('Could not locate Talachabi monorepo root from ${cwd.path}');
}

void main() {
  late SodiumSumo sodium;

  setUpAll(() async {
    sodium = await loadFlutterTestSodium();
  });

  group('Phase 7 Hardening & Release Compliance Audit', () {
    test('AndroidManifest enforces no-backup, no-cleartext, and zero AccessibilityService', () {
      final root = _monorepoRoot();
      final manifest = File(
        '${root.path}/apps/mobile/android/app/src/main/AndroidManifest.xml',
      ).readAsStringSync();

      expect(manifest, contains('android:allowBackup="false"'));
      expect(manifest, contains('android:fullBackupContent="false"'));
      expect(manifest, contains('android:usesCleartextTraffic="false"'));
      expect(manifest, contains('android:networkSecurityConfig="@xml/network_security_config"'));
      expect(manifest, contains('android:dataExtractionRules="@xml/data_extraction_rules"'));
      expect(manifest, contains('android.permission.BIND_AUTOFILL_SERVICE'));
      // Spec Section 6 Phase 3 & 9: strictly accessibility-free!
      expect(manifest, isNot(contains('BIND_ACCESSIBILITY_SERVICE')));
      expect(manifest, isNot(contains('AccessibilityService')));
    });

    test('Android release Gradle config enables R8 shrinking and F-Droid reproducible builds', () {
      final root = _monorepoRoot();
      final gradle = File(
        '${root.path}/apps/mobile/android/app/build.gradle.kts',
      ).readAsStringSync();
      final proguard = File(
        '${root.path}/apps/mobile/android/app/proguard-rules.pro',
      ).readAsStringSync();

      expect(gradle, contains('isMinifyEnabled = true'));
      expect(gradle, contains('isShrinkResources = true'));
      expect(gradle, contains('includeInApk = false'));
      expect(gradle, contains('includeInBundle = false'));
      expect(proguard, contains('assumenosideeffects class android.util.Log'));
    });

    test('pubspec.yaml contains zero telemetry, analytics, crashlytics, or ad SDKs', () {
      final root = _monorepoRoot();
      final pubspec = File(
        '${root.path}/apps/mobile/pubspec.yaml',
      ).readAsStringSync();

      for (final forbidden in const [
        'firebase_analytics',
        'firebase_crashlytics',
        'sentry',
        'mixpanel',
        'amplitude',
        'google_mobile_ads',
        'facebook_app_events',
      ]) {
        expect(
          pubspec,
          isNot(contains(forbidden)),
          reason: 'Forbidden telemetry/ad package "$forbidden" found in pubspec.yaml',
        );
      }
    });

    test('all Phase 7 security governance, reproducible build, and F-Droid artifacts exist', () {
      final root = _monorepoRoot();
      final requiredFiles = [
        'LICENSE',
        'SECURITY.md',
        'PRIVACY.md',
        'docs/SECURITY.md',
        'docs/THREAT_MODEL.md',
        'docs/SECURITY_AUDIT_SCOPE.md',
        'docs/BUG_BOUNTY.md',
        'docs/REPRODUCIBLE_BUILDS.md',
        'docs/TEST_VECTORS.json',
        'scripts/reproducible_build.sh',
        'scripts/reproducible_build.ps1',
        'metadata/com.talachabi.talachabi.yml',
        'fastlane/metadata/android/en-US/short_description.txt',
        'fastlane/metadata/android/bn-BD/short_description.txt',
      ];

      for (final rel in requiredFiles) {
        final f = File('${root.path}/$rel');
        expect(f.existsSync(), isTrue, reason: 'Missing required Phase 7 file: $rel');
        expect(f.lengthSync(), greaterThan(10), reason: 'Empty Phase 7 file: $rel');
      }
    });

    testWidgets('Settings About section renders v1.0.0, AGPL-3.0, audit status, and bug bounty', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sodiumProvider.overrideWithValue(sodium),
          ],
          child: MaterialApp(
            theme: TalachabiTheme.dark(isBengali: false),
            locale: const Locale('en'),
            supportedLocales: const [Locale('en'), Locale('bn')],
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: const SettingsScreen(),
          ),
        ),
      );

      final auditTile = find.byKey(const Key('about_audit_status_tile'));
      await tester.scrollUntilVisible(
        auditTile,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(auditTile);
      await tester.pumpAndSettle();

      expect(find.text('1.0.0'), findsOneWidget);
      expect(find.text('GNU AGPL-3.0'), findsOneWidget);
      expect(auditTile, findsOneWidget);
      expect(find.byKey(const Key('about_bug_bounty_tile')), findsOneWidget);
    });
  });
}
