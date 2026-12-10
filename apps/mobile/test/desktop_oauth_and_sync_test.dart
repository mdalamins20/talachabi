import 'dart:convert';

import 'package:core_crypto/core_crypto.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sodium/sodium_sumo.dart';
import 'package:sync_drive/sync_drive.dart';
import 'package:talachabi/data/services/desktop_google_oauth_service.dart';

import 'test_helpers.dart';

class _InMemorySecureStorage extends FlutterSecureStorage {
  final Map<String, String> _store = {};

  @override
  Future<String?> read({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      _store[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      _store.remove(key);
    } else {
      _store[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    _store.remove(key);
  }
}

void main() {
  late SodiumSumo sodium;
  late CoreCrypto crypto;

  setUpAll(() async {
    sodium = await loadFlutterTestSodium();
    crypto = CoreCrypto(sodium);
  });

  group('DesktopGoogleOAuthService (RFC 8252 Loopback + PKCE S256)', () {
    test('generates valid RFC 7636 PKCE verifier and S256 challenge using libsodium CSPRNG', () {
      final pair = DesktopGoogleOAuthService.generatePkcePair(crypto);
      expect(pair.verifier.length, greaterThanOrEqualTo(43));
      expect(pair.verifier, isNot(contains('=')));
      final expectedChallenge = base64UrlEncode(
        sha256.convert(utf8.encode(pair.verifier)).bytes,
      ).replaceAll('=', '');
      expect(pair.challenge, equals(expectedChallenge));
    });

    test('completes loopback OAuth with PKCE, stores refresh token securely, and auto-refreshes expired access token', () async {
      final storage = _InMemorySecureStorage();
      var tokenCalls = 0;

      final mockHttp = MockClient((request) async {
        if (request.url.toString() == 'https://oauth2.googleapis.com/token') {
          tokenCalls++;
          final body = request.bodyFields;
          if (body['grant_type'] == 'authorization_code') {
            expect(body['client_id'], equals('desktop-client.apps.googleusercontent.com'));
            expect(body['code'], equals('mock-auth-code-123'));
            expect(body['code_verifier'], isNotEmpty);
            return http.Response(
              jsonEncode({
                'access_token': 'initial-access-token',
                'refresh_token': 'secure-refresh-token',
                'expires_in': 10, // Already within 60s expiry window -> triggers refresh!
              }),
              200,
            );
          }
          if (body['grant_type'] == 'refresh_token') {
            expect(body['refresh_token'], equals('secure-refresh-token'));
            return http.Response(
              jsonEncode({
                'access_token': 'refreshed-access-token',
                'expires_in': 3600,
              }),
              200,
            );
          }
        }
        if (request.url.toString() ==
            'https://www.googleapis.com/oauth2/v3/userinfo') {
          return http.Response(
            jsonEncode({'email': 'desktop-user@gmail.com'}),
            200,
          );
        }
        return http.Response('not found', 404);
      });

      final service = DesktopGoogleOAuthService(
        crypto: crypto,
        secureStorage: storage,
        httpClient: mockHttp,
        browserLauncher: (authUri) async {
          // Verify strictly limited scope and PKCE S256 parameters!
          expect(
            authUri.queryParameters['scope'],
            equals('${GoogleDriveAppDataClient.driveAppDataScope} email'),
          );
          expect(authUri.queryParameters['code_challenge_method'], equals('S256'));
          final redirect = Uri.parse(authUri.queryParameters['redirect_uri']!);
          final state = authUri.queryParameters['state']!;

          // Simulate Google redirecting browser back to 127.0.0.1:<port>/callback
          final callbackUri = redirect.replace(
            queryParameters: {
              'code': 'mock-auth-code-123',
              'state': state,
            },
          );
          final cbRes = await http.get(callbackUri);
          expect(cbRes.statusCode, equals(200));
        },
      );

      // Throws clear error if Desktop Client ID not configured yet
      expect(
        service.signInInteractive,
        throwsA(
          isA<SyncException>().having(
            (e) => e.code,
            'code',
            equals('desktop_oauth_not_configured'),
          ),
        ),
      );

      await service.saveConfig(
        const DesktopOAuthConfig(
          clientId: 'desktop-client.apps.googleusercontent.com',
        ),
      );

      final session = await service.signInInteractive();
      expect(session, isNotNull);
      expect(session!.email, equals('desktop-user@gmail.com'));
      expect(tokenCalls, equals(1));

      // Because expires_in was 10s (< 60s safety margin), getValidAccessToken auto-refreshes!
      final refreshedToken = await service.getValidAccessToken();
      expect(refreshedToken, equals('refreshed-access-token'));
      expect(tokenCalls, equals(2));

      // Sign-out wipes secure storage cleanly
      await service.signOut();
      expect(await service.restoreSession(), isNull);
    });

    test('rejects callback with mismatched CSRF state token', () async {
      final storage = _InMemorySecureStorage();
      final service = DesktopGoogleOAuthService(
        crypto: crypto,
        secureStorage: storage,
        httpClient: MockClient((_) async => http.Response('{}', 200)),
        browserLauncher: (authUri) async {
          final redirect = Uri.parse(authUri.queryParameters['redirect_uri']!);
          final tampered = redirect.replace(
            queryParameters: {
              'code': 'stolen-code',
              'state': 'WRONG_CSRF_STATE',
            },
          );
          final res = await http.get(tampered);
          expect(res.statusCode, equals(400));
        },
      );

      await service.saveConfig(
        const DesktopOAuthConfig(clientId: 'client-id-1'),
      );
      final session = await service.signInInteractive();
      expect(session, isNull);
    });
  });
}
