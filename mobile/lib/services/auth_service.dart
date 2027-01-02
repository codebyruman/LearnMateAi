import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'local_storage_scope.dart';
import 'supabase_service.dart';

class AuthUserInfo {
  final String id;
  final String? email;
  final String? displayName;
  final bool emailConfirmed;

  const AuthUserInfo({
    required this.id,
    this.email,
    this.displayName,
    this.emailConfirmed = false,
  });
}

class AuthSessionInfo {
  final AuthUserInfo user;
  final String accessToken;
  final DateTime? expiresAt;

  const AuthSessionInfo({
    required this.user,
    required this.accessToken,
    this.expiresAt,
  });

  bool get isExpired {
    final exp = expiresAt;
    if (exp == null) return false;
    return !DateTime.now().toUtc().isBefore(
          exp.toUtc().subtract(const Duration(seconds: 30)),
        );
  }
}

class AuthSignUpResult {
  final bool requiresEmailConfirmation;
  final AuthSessionInfo? session;
  final String email;
  final String message;

  const AuthSignUpResult({
    required this.requiresEmailConfirmation,
    required this.session,
    required this.email,
    required this.message,
  });
}

enum AuthGateStatus {
  offlineUnconfigured,
  initializationFailed,
  restoring,
  authenticated,
  unauthenticated,
}

class AuthSnapshot {
  final AuthGateStatus status;
  final AuthSessionInfo? session;
  final String? errorMessage;

  const AuthSnapshot({
    required this.status,
    this.session,
    this.errorMessage,
  });
}

class AuthUserFailure implements Exception {
  final String message;

  const AuthUserFailure(this.message);

  @override
  String toString() => message;
}

/// Abstract auth backend interface so unit/widget tests never require live Supabase credentials.
abstract class AuthGateway {
  AuthSessionInfo? get currentSession;
  Stream<AuthSessionInfo?> get sessionChanges;

  Future<AuthSessionInfo> signInWithPassword({
    required String email,
    required String password,
  });

  Future<AuthSignUpResult> signUp({
    required String email,
    required String password,
    String? fullName,
  });

  Future<AuthSessionInfo?> refreshSession();
  Future<void> resetPasswordForEmail(String email);
  Future<void> signOut();
}

/// Live Supabase GoTrue implementation backed by [SupabaseService.clientOrNull].
class SupabaseAuthGateway implements AuthGateway {
  const SupabaseAuthGateway();

  GoTrueClient get _auth {
    final client = SupabaseService.clientOrNull;
    if (client == null) {
      throw const AuthUserFailure(
        'Cloud authentication is not available because Supabase is not initialized.',
      );
    }
    return client.auth;
  }

  static AuthSessionInfo? _mapSession(Session? session) {
    if (session == null || session.accessToken.trim().isEmpty) return null;
    final rawUser = session.user;
    final meta = rawUser.userMetadata;
    final name = meta?['full_name']?.toString().trim() ??
        meta?['name']?.toString().trim();
    final expiresAt = session.expiresAt != null
        ? DateTime.fromMillisecondsSinceEpoch(
            session.expiresAt! * 1000,
            isUtc: true,
          )
        : null;

    return AuthSessionInfo(
      user: AuthUserInfo(
        id: rawUser.id,
        email: rawUser.email,
        displayName: (name == null || name.isEmpty) ? null : name,
        emailConfirmed: rawUser.emailConfirmedAt != null,
      ),
      accessToken: session.accessToken,
      expiresAt: expiresAt,
    );
  }

  @override
  AuthSessionInfo? get currentSession {
    if (!SupabaseService.isReady) return null;
    return _mapSession(_auth.currentSession);
  }

  @override
  Stream<AuthSessionInfo?> get sessionChanges {
    if (!SupabaseService.isReady) return const Stream.empty();
    return _auth.onAuthStateChange.map((event) => _mapSession(event.session));
  }

  @override
  Future<AuthSessionInfo> signInWithPassword({
    required String email,
    required String password,
  }) async {
    final res = await _auth.signInWithPassword(
      email: email,
      password: password,
    );
    final mapped = _mapSession(res.session);
    if (mapped == null) {
      throw const AuthUserFailure(
        'Unable to sign in. Please confirm your email and try again.',
      );
    }
    return mapped;
  }

  @override
  Future<AuthSignUpResult> signUp({
    required String email,
    required String password,
    String? fullName,
  }) async {
    final trimmedName = fullName?.trim();
    final res = await _auth.signUp(
      email: email,
      password: password,
      data: (trimmedName != null && trimmedName.isNotEmpty)
          ? {'full_name': trimmedName}
          : null,
    );
    final mapped = _mapSession(res.session);
    final needsConfirm = mapped == null;
    return AuthSignUpResult(
      requiresEmailConfirmation: needsConfirm,
      session: mapped,
      email: res.user?.email ?? email,
      message: needsConfirm
          ? 'Account created! Please check your email and confirm your address before signing in.'
          : 'Account created and signed in.',
    );
  }

  @override
  Future<AuthSessionInfo?> refreshSession() async {
    final res = await _auth.refreshSession();
    return _mapSession(res.session);
  }

  @override
  Future<void> resetPasswordForEmail(String email) async {
    await _auth.resetPasswordForEmail(email);
  }

  @override
  Future<void> signOut() async {
    await _auth.signOut();
  }
}

/// Centralized authentication and session coordinator for LearnMate AI.
class AuthService {
  static AuthService instance = AuthService();

  final AuthGateway _gateway;
  final SupabaseInitState Function() _readInitState;

  final ValueNotifier<AuthSnapshot> stateListenable = ValueNotifier(
    const AuthSnapshot(status: AuthGateStatus.restoring),
  );
  final StreamController<AuthSnapshot> _stateStreamController =
      StreamController<AuthSnapshot>.broadcast();

  StreamSubscription<AuthSessionInfo?>? _gatewaySub;
  Future<AuthSnapshot>? _restoreInFlight;

  AuthService({
    AuthGateway? gateway,
    SupabaseInitState Function()? readInitState,
  })  : _gateway = gateway ?? const SupabaseAuthGateway(),
        _readInitState = readInitState ?? (() => SupabaseService.state);

  Stream<AuthSnapshot> get onAuthStateChanged => _stateStreamController.stream;
  AuthSnapshot get snapshot => stateListenable.value;
  AuthSessionInfo? get currentSession => stateListenable.value.session;
  AuthUserInfo? get currentUser => stateListenable.value.session?.user;
  bool get isAuthenticated =>
      stateListenable.value.status == AuthGateStatus.authenticated;

  void _emit(AuthSnapshot next) {
    final userId = next.status == AuthGateStatus.authenticated
        ? next.session?.user.id
        : null;
    LocalStorageScope.setActiveUserId(userId);
    stateListenable.value = next;
    if (!_stateStreamController.isClosed) {
      _stateStreamController.add(next);
    }
  }

  void _ensureGatewaySubscription() {
    if (_gatewaySub != null) return;
    _gatewaySub = _gateway.sessionChanges.listen(
      (session) {
        final initState = _readInitState();
        if (!initState.isReady) return;
        if (session == null) {
          if (stateListenable.value.status == AuthGateStatus.authenticated) {
            _emit(
              const AuthSnapshot(status: AuthGateStatus.unauthenticated),
            );
          }
          return;
        }
        _emit(
          AuthSnapshot(
            status: AuthGateStatus.authenticated,
            session: session,
          ),
        );
      },
      onError: (Object error, StackTrace _) {
        if (isTransientNetworkError(error)) {
          debugPrint(
            '[AUTH] Background token refresh deferred offline (${error.runtimeType})',
          );
          return;
        }
        debugPrint('[AUTH] Session stream error (${error.runtimeType})');
      },
    );
  }

  /// Restores persisted Supabase session cleanly or enters offline/error mode.
  Future<AuthSnapshot> restoreSession() {
    if (_restoreInFlight != null) {
      return _restoreInFlight!;
    }

    final future = _runRestoreSession();
    _restoreInFlight = future;
    future.whenComplete(() {
      if (identical(_restoreInFlight, future)) {
        _restoreInFlight = null;
      }
    });
    return future;
  }

  Future<AuthSnapshot> _runRestoreSession() async {
    final initState = _readInitState();
    if (initState.status == SupabaseInitStatus.unconfigured) {
      const snap = AuthSnapshot(status: AuthGateStatus.offlineUnconfigured);
      _emit(snap);
      return snap;
    }

    if (!initState.isReady) {
      final snap = AuthSnapshot(
        status: AuthGateStatus.initializationFailed,
        errorMessage: initState.message,
      );
      _emit(snap);
      return snap;
    }

    _ensureGatewaySubscription();

    try {
      var session = _gateway.currentSession;
      if (session == null) {
        const snap = AuthSnapshot(status: AuthGateStatus.unauthenticated);
        _emit(snap);
        return snap;
      }

      if (session.isExpired) {
        try {
          session = await _gateway.refreshSession();
        } catch (error) {
          if (isTransientNetworkError(error)) {
            final snap = AuthSnapshot(
              status: AuthGateStatus.authenticated,
              session: session,
            );
            _emit(snap);
            debugPrint(
              '[AUTH] Offline startup: preserved persisted session without network refresh',
            );
            return snap;
          }
          rethrow;
        }
        if (session == null || session.isExpired) {
          await _safeLocalClearSignOut();
          const snap = AuthSnapshot(
            status: AuthGateStatus.unauthenticated,
            errorMessage: 'Your session has expired. Please sign in again.',
          );
          _emit(snap);
          return snap;
        }
      }

      final snap = AuthSnapshot(
        status: AuthGateStatus.authenticated,
        session: session,
      );
      _emit(snap);
      debugPrint('[AUTH] Session restored cleanly');
      return snap;
    } catch (error) {
      if (isTransientNetworkError(error)) {
        final cached = _gateway.currentSession ?? stateListenable.value.session;
        if (cached != null) {
          final snap = AuthSnapshot(
            status: AuthGateStatus.authenticated,
            session: cached,
          );
          _emit(snap);
          return snap;
        }
      }
      await _safeLocalClearSignOut();
      final mapped = mapAuthError(
        error,
        fallback: 'Your session could not be restored. Please sign in again.',
      );
      final snap = AuthSnapshot(
        status: AuthGateStatus.unauthenticated,
        errorMessage: mapped,
      );
      _emit(snap);
      debugPrint('[AUTH] Session restoration fell back to sign-in');
      return snap;
    }
  }

  Future<void> _safeLocalClearSignOut() async {
    try {
      await _gateway.signOut();
    } catch (_) {
      // Clear active client scope even if remote sign-out fails during recovery.
    }
  }

  /// Returns a valid access token, refreshing if needed; transitions cleanly to
  /// unauthenticated on expiry/refresh failure without leaking tokens.
  Future<String?> getAccessToken({bool refreshIfExpired = true}) async {
    final initState = _readInitState();
    if (!initState.isReady) return null;

    var session = _gateway.currentSession ?? stateListenable.value.session;
    if (session == null) return null;

    if (session.isExpired && refreshIfExpired) {
      try {
        session = await _gateway.refreshSession();
      } catch (error) {
        if (isTransientNetworkError(error)) {
          return null;
        }
        session = null;
      }
      if (session == null || session.isExpired) {
        await _safeLocalClearSignOut();
        _emit(
          const AuthSnapshot(
            status: AuthGateStatus.unauthenticated,
            errorMessage: 'Your session has expired. Please sign in again.',
          ),
        );
        return null;
      }
      _emit(
        AuthSnapshot(
          status: AuthGateStatus.authenticated,
          session: session,
        ),
      );
    }

    return session.accessToken;
  }

  /// Forces a token refresh after an upstream HTTP 401 response.
  /// Clears session cleanly to [AuthGateStatus.unauthenticated] if refresh fails.
  Future<String?> refreshAccessToken() async {
    final initState = _readInitState();
    if (!initState.isReady) return null;

    try {
      final refreshed = await _gateway.refreshSession();
      if (refreshed == null ||
          refreshed.accessToken.trim().isEmpty ||
          refreshed.isExpired) {
        await markSessionExpired();
        return null;
      }
      _emit(
        AuthSnapshot(
          status: AuthGateStatus.authenticated,
          session: refreshed,
        ),
      );
      return refreshed.accessToken;
    } catch (error) {
      if (isTransientNetworkError(error)) {
        return null;
      }
      await markSessionExpired();
      return null;
    }
  }

  /// Transitions cleanly out of an invalid/expired authenticated state.
  Future<void> markSessionExpired() async {
    if (!_readInitState().isReady) return;
    await _safeLocalClearSignOut();
    _emit(
      const AuthSnapshot(
        status: AuthGateStatus.unauthenticated,
        errorMessage: 'Your session has expired. Please sign in again.',
      ),
    );
  }

  Future<AuthSessionInfo> signInWithEmailPassword({
    required String email,
    required String password,
  }) async {
    final cleanEmail = email.trim();
    if (cleanEmail.isEmpty || password.isEmpty) {
      throw const AuthUserFailure('Please enter both email and password.');
    }

    _ensureReadyForAuthAction();
    _ensureGatewaySubscription();

    try {
      final session = await _gateway.signInWithPassword(
        email: cleanEmail,
        password: password,
      );
      _emit(
        AuthSnapshot(
          status: AuthGateStatus.authenticated,
          session: session,
        ),
      );
      debugPrint('[AUTH] Sign-in succeeded');
      return session;
    } catch (error) {
      debugPrint('[AUTH] Sign-in failed (${error.runtimeType})');
      throw AuthUserFailure(mapAuthError(error));
    }
  }

  Future<AuthSignUpResult> signUpWithEmailPassword({
    required String email,
    required String password,
    String? fullName,
  }) async {
    final cleanEmail = email.trim();
    if (cleanEmail.isEmpty || password.isEmpty) {
      throw const AuthUserFailure('Please enter your email and password.');
    }

    _ensureReadyForAuthAction();
    _ensureGatewaySubscription();

    try {
      final result = await _gateway.signUp(
        email: cleanEmail,
        password: password,
        fullName: fullName,
      );
      if (!result.requiresEmailConfirmation && result.session != null) {
        _emit(
          AuthSnapshot(
            status: AuthGateStatus.authenticated,
            session: result.session,
          ),
        );
        debugPrint('[AUTH] Sign-up auto-confirmed');
      } else {
        debugPrint('[AUTH] Sign-up awaiting email confirmation');
      }
      return result;
    } catch (error) {
      debugPrint('[AUTH] Sign-up failed (${error.runtimeType})');
      throw AuthUserFailure(mapAuthError(error));
    }
  }

  Future<void> sendPasswordReset({required String email}) async {
    final cleanEmail = email.trim();
    if (cleanEmail.isEmpty) {
      throw const AuthUserFailure('Please enter your account email address.');
    }
    _ensureReadyForAuthAction();
    try {
      await _gateway.resetPasswordForEmail(cleanEmail);
    } catch (error) {
      throw AuthUserFailure(mapAuthError(error));
    }
  }

  Future<void> signOut() async {
    if (!_readInitState().isReady) {
      _emit(const AuthSnapshot(status: AuthGateStatus.offlineUnconfigured));
      return;
    }

    try {
      await _gateway.signOut();
      _emit(const AuthSnapshot(status: AuthGateStatus.unauthenticated));
      debugPrint('[AUTH] Signed out cleanly');
    } catch (error) {
      debugPrint('[AUTH] Sign-out failed (${error.runtimeType})');
      throw AuthUserFailure(
        mapAuthError(
          error,
          fallback:
              'Unable to sign out right now. Please check your connection and try again.',
        ),
      );
    }
  }

  void _ensureReadyForAuthAction() {
    if (!_readInitState().isReady) {
      throw const AuthUserFailure(
        'Cloud authentication is unavailable because Supabase is not initialized.',
      );
    }
  }

  Future<void> dispose() async {
    await _gatewaySub?.cancel();
    _gatewaySub = null;
    await _stateStreamController.close();
  }

  /// Returns `true` when [error] represents a transient offline/network condition
  /// (e.g. DNS lookup failure or `AuthRetryableFetchException`) rather than an
  /// invalid or revoked user account.
  static bool isTransientNetworkError(Object error) {
    if (error is SocketException ||
        error is TimeoutException ||
        error is http.ClientException ||
        error is AuthRetryableFetchException) {
      return true;
    }
    final raw = error.toString().toLowerCase();
    return raw.contains('authretryablefetchexception') ||
        raw.contains('socketexception') ||
        raw.contains('failed host lookup') ||
        raw.contains('connection refused') ||
        raw.contains('network is unreachable') ||
        raw.contains('timed out');
  }

  /// Translates low-level Supabase/network errors into safe student messages.
  static String mapAuthError(
    Object error, {
    String fallback = 'Authentication failed. Please try again.',
  }) {
    if (error is AuthUserFailure) return error.message;

    final rawMessage = error is AuthException ? error.message : error.toString();
    final lower = rawMessage.toLowerCase();

    if (error is SocketException ||
        error is TimeoutException ||
        error is http.ClientException ||
        lower.contains('socketexception') ||
        lower.contains('failed host lookup') ||
        lower.contains('connection refused') ||
        lower.contains('network')) {
      return 'Network error. Check your internet connection and try again.';
    }
    if (lower.contains('email not confirmed') ||
        lower.contains('email_not_confirmed')) {
      return 'Please confirm your email address from the link sent to your inbox before signing in.';
    }
    if (lower.contains('invalid login credentials') ||
        lower.contains('invalid_credentials')) {
      return 'Incorrect email or password. Please try again.';
    }
    if (lower.contains('already registered') ||
        lower.contains('already exists') ||
        lower.contains('user_already_exists')) {
      return 'An account with this email already exists. Try signing in instead.';
    }
    if (lower.contains('weak_password') ||
        lower.contains('at least 6 characters') ||
        lower.contains('password should be')) {
      return 'Password is too weak. Choose at least 8 characters with letters and numbers.';
    }
    if (lower.contains('rate limit') ||
        lower.contains('over_email_send_rate_limit') ||
        lower.contains('429')) {
      return 'Too many attempts right now. Please wait a moment and try again.';
    }
    if (lower.contains('expired') ||
        lower.contains('refresh_token') ||
        lower.contains('session_not_found')) {
      return 'Your session has expired. Please sign in again.';
    }
    return fallback;
  }
}
