import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/config/app_config.dart';

enum SupabaseInitStatus {
  unconfigured,
  invalidConfig,
  initialized,
  failed,
}

class SupabaseInitState {
  final SupabaseInitStatus status;
  final String message;

  const SupabaseInitState({
    required this.status,
    required this.message,
  });

  bool get isReady => status == SupabaseInitStatus.initialized;
}

typedef SupabaseSdkInitializer = Future<void> Function(
  String url,
  String anonKey,
);

/// Centralized, single-init lifecycle owner for the Supabase Flutter SDK.
class SupabaseService {
  static SupabaseInitState _state = const SupabaseInitState(
    status: SupabaseInitStatus.unconfigured,
    message: 'Supabase has not been initialized yet.',
  );
  static Future<SupabaseInitState>? _inFlight;
  static bool _sdkInitialized = false;

  static SupabaseInitState get state => _state;
  static bool get isReady => _state.isReady;

  /// Returns the active [SupabaseClient] only when SDK initialization succeeded.
  static SupabaseClient? get clientOrNull {
    if (!_state.isReady || !_sdkInitialized) return null;
    try {
      return Supabase.instance.client;
    } catch (_) {
      return null;
    }
  }

  /// Initializes Supabase at most once from centralized `--dart-define` config.
  /// Never throws on missing/invalid config so local offline mode & widget tests
  /// remain runnable while keeping [isReady] strictly false.
  static Future<SupabaseInitState> initialize({
    AppConfig? config,
    SupabaseSdkInitializer? sdkInitializer,
    Duration timeout = const Duration(seconds: 6),
  }) {
    if (_state.isReady) {
      return Future.value(_state);
    }
    if (_inFlight != null) {
      return _inFlight!;
    }

    final future = _runInitialize(
      config: config ?? AppConfig.fromEnvironment(),
      sdkInitializer: sdkInitializer,
      timeout: timeout,
    );
    _inFlight = future;
    future.whenComplete(() {
      if (identical(_inFlight, future)) {
        _inFlight = null;
      }
    });
    return future;
  }

  static Future<SupabaseInitState> _runInitialize({
    required AppConfig config,
    required SupabaseSdkInitializer? sdkInitializer,
    required Duration timeout,
  }) async {
    if (!config.hasAnySupabaseInput) {
      _sdkInitialized = false;
      _state = const SupabaseInitState(
        status: SupabaseInitStatus.unconfigured,
        message:
            'Supabase configuration omitted (--dart-define=SUPABASE_URL / SUPABASE_ANON_KEY); cloud features disabled.',
      );
      debugPrint('[SUPABASE] ${_state.message}');
      return _state;
    }

    final validationError = config.supabaseValidationError;
    if (validationError != null) {
      _sdkInitialized = false;
      _state = SupabaseInitState(
        status: SupabaseInitStatus.invalidConfig,
        message: validationError,
      );
      debugPrint('[SUPABASE] Invalid configuration: $validationError');
      return _state;
    }

    try {
      if (sdkInitializer != null) {
        await sdkInitializer(config.supabaseUrl, config.supabaseAnonKey)
            .timeout(timeout);
        _sdkInitialized = false;
      } else {
        await Supabase.initialize(
          url: config.supabaseUrl,
          publishableKey: config.supabaseAnonKey,
        ).timeout(timeout);
        _sdkInitialized = true;
      }
      _state = const SupabaseInitState(
        status: SupabaseInitStatus.initialized,
        message: 'Supabase initialized.',
      );
      debugPrint('[SUPABASE] Initialized cleanly');
      return _state;
    } catch (error) {
      _sdkInitialized = false;
      _state = SupabaseInitState(
        status: SupabaseInitStatus.failed,
        message: 'Supabase initialization failed (${error.runtimeType}).',
      );
      debugPrint('[SUPABASE] ${_state.message}');
      return _state;
    }
  }

  @visibleForTesting
  static void resetForTest() {
    _state = const SupabaseInitState(
      status: SupabaseInitStatus.unconfigured,
      message: 'Supabase has not been initialized yet.',
    );
    _inFlight = null;
    _sdkInitialized = false;
  }
}
