import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:core_crypto/core_crypto.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:sync_drive/sync_drive.dart';

/// User/build-provided Google Desktop OAuth 2.0 configuration (RFC 8252).
/// Zero credentials are hardcoded in source control; values come either from
/// `--dart-define` or user entry stored inside OS Credential Manager / Keychain.
@immutable
class DesktopOAuthConfig {
  const DesktopOAuthConfig({
    required this.clientId,
    this.clientSecret = '',
  });

  final String clientId;
  final String clientSecret;

  bool get isConfigured => clientId.trim().isNotEmpty;

  static const String envClientId =
      String.fromEnvironment('TALACHABI_GOOGLE_DESKTOP_CLIENT_ID');
  static const String envClientSecret =
      String.fromEnvironment('TALACHABI_GOOGLE_DESKTOP_CLIENT_SECRET');

  static DesktopOAuthConfig? _cachedResolved;

  /// Resolves build-time `--dart-define` OAuth credentials, with a debug-only
  /// convenience fallback to local gitignored `dart_defines.json` so running
  /// plain `flutter run -d windows` from an IDE works out of the box.
  static DesktopOAuthConfig resolveDefaultConfig() {
    if (_cachedResolved != null) return _cachedResolved!;
    if (envClientId.isNotEmpty) {
      _cachedResolved = const DesktopOAuthConfig(
        clientId: envClientId,
        clientSecret: envClientSecret,
      );
      return _cachedResolved!;
    }
    if (kDebugMode &&
        !kIsWeb &&
        !Platform.environment.containsKey('FLUTTER_TEST') &&
        (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
      final candidates = <File>[
        File('dart_defines.json'),
      ];
      var dir = File(Platform.resolvedExecutable).parent;
      for (var i = 0; i < 6; i++) {
        candidates.add(File('${dir.path}${Platform.pathSeparator}dart_defines.json'));
        if (dir.parent.path == dir.path) break;
        dir = dir.parent;
      }
      for (final file in candidates) {
        try {
          if (file.existsSync()) {
            final map = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
            final id = (map['TALACHABI_GOOGLE_DESKTOP_CLIENT_ID'] as String? ?? '').trim();
            final secret =
                (map['TALACHABI_GOOGLE_DESKTOP_CLIENT_SECRET'] as String? ?? '').trim();
            if (id.isNotEmpty) {
              _cachedResolved = DesktopOAuthConfig(clientId: id, clientSecret: secret);
              return _cachedResolved!;
            }
          }
        } catch (_) {
          // Try next candidate.
        }
      }
    }
    return const DesktopOAuthConfig(clientId: '', clientSecret: '');
  }

  /// True when the Desktop binary has built-in OAuth credentials so end users
  /// get 1-click Google Sign-In without ever touching Settings.
  static bool get hasBuiltInConfig {
    final cfg = resolveDefaultConfig();
    return cfg.clientId.isNotEmpty && cfg.clientSecret.isNotEmpty;
  }
}

/// Persisted OAuth token bundle stored ONLY in OS secure credential storage
/// (Windows Credential Manager, Linux libsecret, macOS Keychain).
@immutable
class DesktopOAuthSession {
  const DesktopOAuthSession({
    required this.email,
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAtEpochSec,
  });

  final String email;
  final String accessToken;
  final String refreshToken;
  final int expiresAtEpochSec;

  bool isExpired({DateTime? now}) {
    final nowSec = (now ?? DateTime.now().toUtc()).millisecondsSinceEpoch ~/ 1000;
    // Refresh 60s before actual expiry to avoid mid-request 401s.
    return nowSec >= (expiresAtEpochSec - 60);
  }

  Map<String, dynamic> toJson() => {
        'email': email,
        'accessToken': accessToken,
        'refreshToken': refreshToken,
        'expiresAtEpochSec': expiresAtEpochSec,
      };

  factory DesktopOAuthSession.fromJson(Map<String, dynamic> json) {
    return DesktopOAuthSession(
      email: json['email'] as String? ?? '',
      accessToken: json['accessToken'] as String? ?? '',
      refreshToken: json['refreshToken'] as String? ?? '',
      expiresAtEpochSec: json['expiresAtEpochSec'] as int? ?? 0,
    );
  }
}

/// Callback that opens the system browser to [uri] during RFC 8252 loopback OAuth.
typedef SystemBrowserLauncher = Future<void> Function(Uri uri);

/// RFC 8252 Native Desktop OAuth 2.0 + PKCE (S256) client for Windows, Linux,
/// and macOS requesting ONLY `drive.appdata` + `email`.
///
/// Security guarantees:
/// - Generates PKCE verifier & CSRF state strictly from `libsodium` CSPRNG.
/// - Binds ephemeral loopback listener strictly to `127.0.0.1` (never `0.0.0.0`).
/// - Rejects any callback with mismatched CSRF `state`.
/// - Stores refresh tokens exclusively in OS secure storage (`FlutterSecureStorage`).
/// - Never logs access tokens, refresh tokens, or client secrets.
class DesktopGoogleOAuthService {
  DesktopGoogleOAuthService({
    required CoreCrypto crypto,
    FlutterSecureStorage? secureStorage,
    http.Client? httpClient,
    SystemBrowserLauncher? browserLauncher,
    this.authTimeout = const Duration(minutes: 3),
  })  : _crypto = crypto,
        _secureStorage = secureStorage ?? const FlutterSecureStorage(),
        _http = httpClient ?? http.Client(),
        _browserLauncher = browserLauncher ?? _launchSystemBrowser;

  static const String _sessionStorageKey = 'talachabi_desktop_oauth_session_v1';
  static const String _configStorageKey = 'talachabi_desktop_oauth_config_v1';
  static const String _authEndpoint = 'https://accounts.google.com/o/oauth2/v2/auth';
  static const String _tokenEndpoint = 'https://oauth2.googleapis.com/token';
  static const String _userInfoEndpoint =
      'https://www.googleapis.com/oauth2/v3/userinfo';

  /// Strictly limited to hidden appDataFolder + email display label.
  static const String scopes =
      '${GoogleDriveAppDataClient.driveAppDataScope} email';

  final CoreCrypto _crypto;
  final FlutterSecureStorage _secureStorage;
  final http.Client _http;
  final SystemBrowserLauncher _browserLauncher;
  final Duration authTimeout;

  DesktopOAuthSession? _cachedSession;

  /// Generates RFC 7636 PKCE verifier (43+ base64url chars) and S256 challenge
  /// using `libsodium` OS CSPRNG.
  static ({String verifier, String challenge}) generatePkcePair(
    CoreCrypto crypto,
  ) {
    final randomBytes = crypto.generateRecoveryKeyBytes(); // 32 CSPRNG bytes
    final verifier = _base64UrlNoPad(randomBytes);
    zeroBytes(randomBytes);
    final challenge = _base64UrlNoPad(sha256.convert(utf8.encode(verifier)).bytes);
    return (verifier: verifier, challenge: challenge);
  }

  static String _base64UrlNoPad(List<int> bytes) =>
      base64UrlEncode(bytes).replaceAll('=', '');

  /// Loads Desktop OAuth client config (user-saved config takes priority over
  /// compile-time `--dart-define` / local debug `dart_defines.json`).
  Future<DesktopOAuthConfig> loadConfig() async {
    final builtIn = DesktopOAuthConfig.resolveDefaultConfig();
    try {
      final raw = await _secureStorage.read(key: _configStorageKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        final id = (decoded['clientId'] as String? ?? '').trim();
        final storedSecret = (decoded['clientSecret'] as String? ?? '').trim();
        if (id.isNotEmpty) {
          final effectiveSecret = storedSecret.isNotEmpty
              ? storedSecret
              : (id == builtIn.clientId ? builtIn.clientSecret : '');
          return DesktopOAuthConfig(
            clientId: id,
            clientSecret: effectiveSecret,
          );
        }
      }
    } catch (_) {
      // Fall back to built-in config.
    }
    return builtIn;
  }

  /// Saves user-configured Desktop OAuth Client ID (and optional Desktop Client Secret)
  /// inside OS secure credential storage.
  Future<void> saveConfig(DesktopOAuthConfig config) async {
    if (!config.isConfigured) {
      await _secureStorage.delete(key: _configStorageKey);
      return;
    }
    await _secureStorage.write(
      key: _configStorageKey,
      value: jsonEncode({
        'clientId': config.clientId.trim(),
        'clientSecret': config.clientSecret.trim(),
      }),
    );
  }

  /// Restores any previously persisted Desktop OAuth session from OS secure storage.
  Future<DesktopOAuthSession?> restoreSession() async {
    if (_cachedSession != null) return _cachedSession;
    try {
      final raw = await _secureStorage.read(key: _sessionStorageKey);
      if (raw == null || raw.isEmpty) return null;
      final session = DesktopOAuthSession.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
      if (session.refreshToken.isEmpty && session.accessToken.isEmpty) {
        return null;
      }
      _cachedSession = session;
      return session;
    } catch (_) {
      return null;
    }
  }

  /// Runs interactive RFC 8252 loopback OAuth 2.0 + PKCE flow in the system browser.
  Future<DesktopOAuthSession?> signInInteractive() async {
    final config = await loadConfig();
    if (!config.isConfigured) {
      throw const SyncConfigException(
        'desktop_oauth_not_configured',
        'Desktop Google OAuth Client ID is not configured.',
      );
    }

    final pkce = generatePkcePair(_crypto);
    final stateBytes = _crypto.generateSalt(); // 16 CSPRNG bytes
    final expectedState = _base64UrlNoPad(stateBytes);
    zeroBytes(stateBytes);

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final redirectUri = 'http://127.0.0.1:${server.port}/callback';

    try {
      final authUri = Uri.parse(_authEndpoint).replace(
        queryParameters: {
          'client_id': config.clientId,
          'redirect_uri': redirectUri,
          'response_type': 'code',
          'scope': scopes,
          'code_challenge': pkce.challenge,
          'code_challenge_method': 'S256',
          'state': expectedState,
          'access_type': 'offline',
          'prompt': 'consent',
        },
      );

      final codeCompleter = Completer<String?>();
      late final StreamSubscription<HttpRequest> sub;
      sub = server.listen((request) async {
        try {
          if (request.uri.path != '/callback') {
            request.response.statusCode = HttpStatus.notFound;
            await request.response.close();
            return;
          }

          final qp = request.uri.queryParameters;
          final returnedState = qp['state'];
          final error = qp['error'];
          final code = qp['code'];

          request.response.headers.contentType = ContentType.html;
          if (error != null || code == null || returnedState != expectedState) {
            request.response.statusCode = HttpStatus.badRequest;
            request.response.write(_callbackHtml(success: false));
            await request.response.close();
            if (!codeCompleter.isCompleted) {
              codeCompleter.complete(null);
            }
          } else {
            request.response.statusCode = HttpStatus.ok;
            request.response.write(_callbackHtml(success: true));
            await request.response.close();
            if (!codeCompleter.isCompleted) {
              codeCompleter.complete(code);
            }
          }
        } catch (_) {
          if (!codeCompleter.isCompleted) codeCompleter.complete(null);
        }
      });

      await _browserLauncher(authUri);
      final authCode = await codeCompleter.future.timeout(
        authTimeout,
        onTimeout: () => null,
      );
      await sub.cancel();

      if (authCode == null || authCode.isEmpty) {
        return null;
      }

      return _exchangeAuthorizationCode(
        config: config,
        code: authCode,
        redirectUri: redirectUri,
        codeVerifier: pkce.verifier,
      );
    } finally {
      await server.close(force: true);
    }
  }

  Future<DesktopOAuthSession> _exchangeAuthorizationCode({
    required DesktopOAuthConfig config,
    required String code,
    required String redirectUri,
    required String codeVerifier,
  }) async {
    final body = <String, String>{
      'client_id': config.clientId,
      'code': code,
      'code_verifier': codeVerifier,
      'grant_type': 'authorization_code',
      'redirect_uri': redirectUri,
      if (config.clientSecret.isNotEmpty) 'client_secret': config.clientSecret,
    };

    final response = await _sendTokenRequest(body);
    final accessToken = response['access_token'] as String? ?? '';
    final refreshToken = response['refresh_token'] as String? ?? '';
    final expiresIn = (response['expires_in'] as num?)?.toInt() ?? 3600;
    if (accessToken.isEmpty) {
      throw const SyncAuthException();
    }

    final email = await _fetchUserEmail(accessToken) ?? 'Google Drive';
    final nowSec = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
    final session = DesktopOAuthSession(
      email: email,
      accessToken: accessToken,
      refreshToken: refreshToken,
      expiresAtEpochSec: nowSec + expiresIn,
    );
    await _persistSession(session);
    return session;
  }

  /// Returns a valid Bearer access token, silently refreshing via `refresh_token`
  /// when expired.
  Future<String?> getValidAccessToken() async {
    final session = await restoreSession();
    if (session == null) return null;
    if (!session.isExpired() && session.accessToken.isNotEmpty) {
      return session.accessToken;
    }
    if (session.refreshToken.isEmpty) {
      return null;
    }

    final config = await loadConfig();
    if (!config.isConfigured) return null;

    try {
      final body = <String, String>{
        'client_id': config.clientId,
        'refresh_token': session.refreshToken,
        'grant_type': 'refresh_token',
        if (config.clientSecret.isNotEmpty)
          'client_secret': config.clientSecret,
      };
      final response = await _sendTokenRequest(body);
      final newAccess = response['access_token'] as String? ?? '';
      final expiresIn = (response['expires_in'] as num?)?.toInt() ?? 3600;
      if (newAccess.isEmpty) return null;

      final nowSec = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
      final refreshed = DesktopOAuthSession(
        email: session.email,
        accessToken: newAccess,
        refreshToken:
            (response['refresh_token'] as String?)?.isNotEmpty == true
                ? response['refresh_token'] as String
                : session.refreshToken,
        expiresAtEpochSec: nowSec + expiresIn,
      );
      await _persistSession(refreshed);
      return refreshed.accessToken;
    } on SyncOfflineException {
      rethrow;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>> _sendTokenRequest(
    Map<String, String> body,
  ) async {
    try {
      final res = await _http
          .post(
            Uri.parse(_tokenEndpoint),
            headers: const {
              HttpHeaders.contentTypeHeader:
                  'application/x-www-form-urlencoded',
            },
            body: body,
          )
          .timeout(const Duration(seconds: 15));

      if (res.statusCode < 200 || res.statusCode >= 300) {
        String? oauthError;
        try {
          final decoded = jsonDecode(res.body);
          if (decoded is Map<String, dynamic>) {
            final rawErr = decoded['error'] as String?;
            if (rawErr != null &&
                RegExp(r'^[a-z0-9_]{2,40}$').hasMatch(rawErr)) {
              oauthError = rawErr;
            }
          }
        } catch (_) {
          // Ignore non-JSON error body.
        }
        if (oauthError != null) {
          throw SyncConfigException(
            'oauth_$oauthError',
            'Google OAuth rejected token request ($oauthError).',
          );
        }
        throw const SyncAuthException();
      }
      return jsonDecode(res.body) as Map<String, dynamic>;
    } on SocketException {
      throw const SyncOfflineException();
    } on TimeoutException {
      throw const SyncOfflineException();
    } on http.ClientException {
      throw const SyncOfflineException();
    }
  }

  Future<String?> _fetchUserEmail(String accessToken) async {
    try {
      final res = await _http
          .get(
            Uri.parse(_userInfoEndpoint),
            headers: {
              HttpHeaders.authorizationHeader: 'Bearer $accessToken',
            },
          )
          .timeout(const Duration(seconds: 10));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final decoded = jsonDecode(res.body) as Map<String, dynamic>;
        return decoded['email'] as String?;
      }
    } catch (_) {
      // Optional display label; never fail sign-in if userinfo is unreachable.
    }
    return null;
  }

  Future<void> _persistSession(DesktopOAuthSession session) async {
    _cachedSession = session;
    await _secureStorage.write(
      key: _sessionStorageKey,
      value: jsonEncode(session.toJson()),
    );
  }

  /// Signs out cleanly and deletes stored OAuth tokens from OS secure storage.
  Future<void> signOut() async {
    _cachedSession = null;
    try {
      await _secureStorage.delete(key: _sessionStorageKey);
    } catch (_) {
      // Ignore storage errors during sign-out cleanup.
    }
  }

  static const MethodChannel _securityChannel =
      MethodChannel('com.talachabi/security');

  static Future<void> _launchSystemBrowser(Uri uri) async {
    if (Platform.isWindows) {
      // Prefer native Win32 ShellExecuteW via flutter_window.cpp so long HTTPS
      // OAuth URLs containing '&' never get truncated by rundll32/cmd.
      try {
        final opened = await _securityChannel.invokeMethod<bool>(
          'openExternalUrl',
          {'url': uri.toString()},
        );
        if (opened == true) return;
      } catch (_) {
        // Fall through to PowerShell Start-Process.
      }
      final escaped = uri.toString().replaceAll("'", "''");
      await Process.start(
        'powershell',
        [
          '-NoProfile',
          '-WindowStyle',
          'Hidden',
          '-Command',
          "Start-Process '$escaped'",
        ],
        mode: ProcessStartMode.detached,
      );
    } else if (Platform.isMacOS) {
      await Process.start('open', [uri.toString()], mode: ProcessStartMode.detached);
    } else if (Platform.isLinux) {
      await Process.start(
        'xdg-open',
        [uri.toString()],
        mode: ProcessStartMode.detached,
      );
    }
  }

  static String _callbackHtml({required bool success}) {
    final title = success ? 'Talachabi Connected' : 'Sign-In Cancelled';
    final msg = success
        ? 'Google Drive zero-knowledge sync is now connected. You can close this browser tab and return to Talachabi.'
        : 'Authorization did not complete. Please close this tab and try again in Talachabi.';
    return '''
<!doctype html>
<html>
<head>
  <meta charset="utf-8" />
  <title>$title</title>
  <style>
    body { background: #0E1116; color: #E8ECF1; font-family: system-ui, sans-serif; display: flex; align-items: center; justify-content: center; height: 100vh; margin: 0; }
    .card { background: #161B22; border: 1px solid #2A3340; border-radius: 14px; padding: 28px 32px; max-width: 420px; text-align: center; }
    h1 { color: ${success ? '#2DD4BF' : '#F2555A'}; font-size: 20px; margin: 0 0 10px; }
    p { color: #98A2B3; font-size: 14px; line-height: 1.5; margin: 0; }
  </style>
</head>
<body>
  <div class="card">
    <h1>$title</h1>
    <p>$msg</p>
  </div>
</body>
</html>
''';
  }
}
