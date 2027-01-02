import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../config/app_config.dart';

/// Backend API configuration constants for mobile clients.
class ApiConstants {
  // Android emulator connects to the host machine via 10.0.2.2.
  static const String defaultBaseUrl = AppConfig.localDevelopmentBackendUrl;

  /// Production/Preview Vercel FastAPI backend URL.
  static const String cloudBaseUrl = AppConfig.cloudBackendUrl;

  /// Active backend base URL (initialized from BACKEND_BASE_URL or local profile).
  static String baseUrl = defaultBaseUrl;

  /// Returns the default backend URL appropriate for debug vs release mode.
  static String defaultForMode({bool isReleaseMode = kReleaseMode}) =>
      isReleaseMode ? cloudBaseUrl : defaultBaseUrl;

  /// Applies `--dart-define=BACKEND_BASE_URL=...` if valid, otherwise keeps safe default.
  static String configureFromAppConfig([
    AppConfig? config,
    bool? isReleaseMode,
  ]) {
    final release = isReleaseMode ?? kReleaseMode;
    final resolvedConfig = config ?? AppConfig.fromEnvironment();
    final err = resolvedConfig.backendUrlValidationErrorFor(
      isReleaseMode: release,
    );
    if (err != null) {
      debugPrint('[CONFIG] Invalid BACKEND_BASE_URL ignored: $err');
      baseUrl = defaultForMode(isReleaseMode: release);
      return baseUrl;
    }
    baseUrl = resolvedConfig.resolvedBackendBaseUrlFor(
      isReleaseMode: release,
    );
    return baseUrl;
  }

  /// Converts low-level SocketException / ClientException failures into a clear student message.
  static Exception connectionException(Object error) {
    final msg = error.toString();
    if (error is SocketException ||
        error is http.ClientException ||
        msg.contains('SocketException') ||
        msg.contains('Connection refused') ||
        msg.contains('Failed host lookup')) {
      return Exception(
        'Cannot reach the LearnMate AI server ($baseUrl). Start the backend server and tap Retry.',
      );
    }
    return error is Exception ? error : Exception(msg);
  }
}
