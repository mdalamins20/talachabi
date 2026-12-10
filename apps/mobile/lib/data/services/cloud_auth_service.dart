import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart' as fb;
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:sync_drive/sync_drive.dart';

import 'desktop_google_oauth_service.dart';

/// Identity provider used for account sign-in (identity only, never encryption keys).
enum CloudAuthProvider {
  google,
  apple,
}

/// Signed-in cloud identity used ONLY for identity and optional Google Drive
/// `appDataFolder` sync. Never derive cryptographic keys from [email] or Firebase UID.
@immutable
class CloudAccount {
  const CloudAccount({
    required this.email,
    this.displayName,
    this.provider = CloudAuthProvider.google,
    this.driveEmail,
  });

  final String email;
  final String? displayName;
  final CloudAuthProvider provider;

  /// When [provider] is [CloudAuthProvider.apple], an optional Google account
  /// linked strictly for Google Drive `appDataFolder` storage (Spec Section 3.4).
  final String? driveEmail;

  bool get hasDriveAccess =>
      provider == CloudAuthProvider.google ||
      (driveEmail != null && driveEmail!.isNotEmpty);
}

/// Abstract authentication gateway allowing clean offline fallback and unit tests.
abstract interface class CloudAuthGateway {
  CloudAccount? get currentAccount;

  /// Attempts silent sign-in on startup if the user previously enabled cloud sync.
  Future<CloudAccount?> restoreSessionSilently();

  /// Runs interactive Google Sign-In requesting ONLY `drive.appdata` scope,
  /// plus Firebase Auth identity sign-in when Firebase is configured.
  Future<CloudAccount?> signInWithGoogle();

  /// Runs Sign in with Apple (identity only; no Google Drive access).
  /// Spec Section 3.4: After Apple sign-in, offer (a) link Google for sync storage
  /// or (b) local-only mode with encrypted file backup export.
  Future<CloudAccount?> signInWithApple();

  /// Links a Google account strictly for `drive.appdata` storage for an
  /// Apple-signed-in user without replacing their Apple identity.
  Future<CloudAccount?> linkGoogleForDriveStorage();

  /// Returns a fresh OAuth 2.0 Bearer access token for Google Drive `appDataFolder`.
  Future<String?> getDriveAccessToken();

  /// Signs out of Google Sign-In and Firebase Auth without touching the local vault.
  Future<void> signOut();
}

/// Production gateway combining:
/// - Android / iOS / macOS: Native Google Sign-In (`drive.appdata` scope) + Firebase Auth (identity only).
/// - Windows / Linux (and macOS fallback): RFC 8252 Loopback + PKCE Google OAuth 2.0 via [DesktopGoogleOAuthService].
class GoogleFirebaseAuthGateway implements CloudAuthGateway {
  GoogleFirebaseAuthGateway({
    GoogleSignIn? googleSignIn,
    DesktopGoogleOAuthService? desktopOAuth,
    bool? forceDesktopOAuth,
  })  : _googleSignIn = googleSignIn ??
            GoogleSignIn(
              scopes: const [GoogleDriveAppDataClient.driveAppDataScope],
            ),
        _desktopOAuth = desktopOAuth,
        _forceDesktopOAuth = forceDesktopOAuth;

  final GoogleSignIn _googleSignIn;
  final DesktopGoogleOAuthService? _desktopOAuth;
  final bool? _forceDesktopOAuth;
  CloudAccount? _account;
  bool _firebaseInitialized = false;

  bool get _useDesktopOAuth {
    if (_forceDesktopOAuth != null) return _forceDesktopOAuth;
    if (kIsWeb) return false;
    return Platform.isWindows || Platform.isLinux;
  }

  @override
  CloudAccount? get currentAccount => _account;

  Future<void> _ensureFirebaseInitialized() async {
    if (_firebaseInitialized) return;
    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp();
      }
      _firebaseInitialized = Firebase.apps.isNotEmpty;
    } catch (_) {
      // DECISION: Firebase native config (google-services.json / GoogleService-Info.plist)
      // is user-provisioned and gitignored. Missing Firebase config must NEVER crash
      // the app; local-only mode remains 100% functional and Google OAuth still works
      // once configured.
      _firebaseInitialized = false;
    }
  }

  @override
  Future<CloudAccount?> restoreSessionSilently() async {
    if (_useDesktopOAuth && _desktopOAuth != null) {
      final session = await _desktopOAuth.restoreSession();
      if (session == null) {
        _account = null;
        return null;
      }
      _account = CloudAccount(
        email: session.email,
        provider: CloudAuthProvider.google,
        driveEmail: session.email,
      );
      return _account;
    }

    try {
      await _ensureFirebaseInitialized();
      final user = await _googleSignIn.signInSilently(suppressErrors: true);
      if (user == null) {
        _account = null;
        return null;
      }
      _account = CloudAccount(
        email: user.email,
        displayName: user.displayName,
        provider: CloudAuthProvider.google,
        driveEmail: user.email,
      );
      return _account;
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<CloudAccount?> signInWithGoogle() async {
    if (_useDesktopOAuth && _desktopOAuth != null) {
      final session = await _desktopOAuth.signInInteractive();
      if (session == null) return null;
      _account = CloudAccount(
        email: session.email,
        provider: CloudAuthProvider.google,
        driveEmail: session.email,
      );
      return _account;
    }

    await _ensureFirebaseInitialized();
    final googleUser = await _googleSignIn.signIn();
    if (googleUser == null) return null;

    final googleAuth = await googleUser.authentication;

    // Sign into Firebase Auth for identity only (never used for encryption keys).
    if (_firebaseInitialized &&
        (googleAuth.idToken != null || googleAuth.accessToken != null)) {
      try {
        final credential = fb.GoogleAuthProvider.credential(
          accessToken: googleAuth.accessToken,
          idToken: googleAuth.idToken,
        );
        await fb.FirebaseAuth.instance.signInWithCredential(credential);
      } catch (_) {
        // Keep Google Drive OAuth sync usable even if Firebase Auth sign-in
        // is temporarily unavailable offline or misconfigured.
      }
    }

    _account = CloudAccount(
      email: googleUser.email,
      displayName: googleUser.displayName,
      provider: CloudAuthProvider.google,
      driveEmail: googleUser.email,
    );
    return _account;
  }

  @override
  Future<CloudAccount?> signInWithApple() async {
    await _ensureFirebaseInitialized();
    if (!_firebaseInitialized) {
      throw const SyncAuthException();
    }
    final provider = fb.AppleAuthProvider()
      ..addScope('email')
      ..addScope('name');
    final userCred = await fb.FirebaseAuth.instance.signInWithProvider(provider);
    final user = userCred.user;
    if (user == null) return null;

    _account = CloudAccount(
      email: user.email ?? 'apple-user@privaterelay.appleid.com',
      displayName: user.displayName,
      provider: CloudAuthProvider.apple,
      driveEmail: null,
    );
    return _account;
  }

  @override
  Future<CloudAccount?> linkGoogleForDriveStorage() async {
    if (_useDesktopOAuth && _desktopOAuth != null) {
      final session = await _desktopOAuth.signInInteractive();
      if (session == null) return null;
      final existing = _account;
      _account = CloudAccount(
        email: existing?.email ?? session.email,
        displayName: existing?.displayName,
        provider: existing?.provider ?? CloudAuthProvider.google,
        driveEmail: session.email,
      );
      return _account;
    }

    final googleUser = await _googleSignIn.signIn();
    if (googleUser == null) return null;

    final existing = _account;
    if (existing != null && existing.provider == CloudAuthProvider.apple) {
      _account = CloudAccount(
        email: existing.email,
        displayName: existing.displayName,
        provider: CloudAuthProvider.apple,
        driveEmail: googleUser.email,
      );
    } else {
      _account = CloudAccount(
        email: googleUser.email,
        displayName: googleUser.displayName,
        provider: CloudAuthProvider.google,
        driveEmail: googleUser.email,
      );
    }
    return _account;
  }

  @override
  Future<String?> getDriveAccessToken() async {
    if (_useDesktopOAuth && _desktopOAuth != null) {
      return _desktopOAuth.getValidAccessToken();
    }

    try {
      var user = _googleSignIn.currentUser;
      user ??= await _googleSignIn.signInSilently(suppressErrors: true);
      if (user == null) return null;
      final auth = await user.authentication;
      return auth.accessToken;
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<void> signOut() async {
    _account = null;
    if (_desktopOAuth != null) {
      await _desktopOAuth.signOut();
    }
    try {
      await _googleSignIn.signOut();
    } catch (_) {
      // Ignore missing plugin / offline sign-out errors.
    }
    if (_firebaseInitialized) {
      try {
        await fb.FirebaseAuth.instance.signOut();
      } catch (_) {
        // Ignore offline Firebase sign-out errors.
      }
    }
  }
}
