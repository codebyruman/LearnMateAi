import 'dart:convert';

import 'package:flutter/foundation.dart';

/// Centralized compile-time environment configuration via `--dart-define`.
///
/// Expected flags:
/// - `--dart-define=SUPABASE_URL=https://<project-ref>.supabase.co`
/// - `--dart-define=SUPABASE_ANON_KEY=<sb_publishable_...>`
/// - `--dart-define=BACKEND_BASE_URL=https://learnmate-ai-backend-three.vercel.app`
class AppConfig {
  static const String _envSupabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const String _envSupabaseAnonKey = String.fromEnvironment(
    'SUPABASE_ANON_KEY',
  );
  static const String _envBackendBaseUrl = String.fromEnvironment(
    'BACKEND_BASE_URL',
  );

  static const String localDevelopmentBackendUrl = 'http://10.0.2.2:8000';
  static const String cloudBackendUrl =
      'https://learnmate-ai-backend-three.vercel.app';

  final String supabaseUrl;
  final String supabaseAnonKey;
  final String backendBaseUrl;

  AppConfig({
    required String supabaseUrl,
    required String supabaseAnonKey,
    required String backendBaseUrl,
  })  : supabaseUrl = supabaseUrl.trim().replaceAll(RegExp(r'/+$'), ''),
        supabaseAnonKey = supabaseAnonKey.trim(),
        backendBaseUrl = backendBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');

  factory AppConfig.fromEnvironment() {
    return AppConfig(
      supabaseUrl: _envSupabaseUrl,
      supabaseAnonKey: _envSupabaseAnonKey,
      backendBaseUrl: _envBackendBaseUrl,
    );
  }

  bool get hasAnySupabaseInput =>
      supabaseUrl.isNotEmpty || supabaseAnonKey.isNotEmpty;

  bool get hasBackendBaseUrlOverride => backendBaseUrl.isNotEmpty;

  /// Returns null only when both Supabase settings are valid; otherwise returns
  /// a safe human-readable diagnostic without echoing credentials.
  String? get supabaseValidationError {
    if (!hasAnySupabaseInput) {
      return 'SUPABASE_URL and SUPABASE_ANON_KEY are not configured.';
    }
    if (supabaseUrl.isEmpty || supabaseAnonKey.isEmpty) {
      return 'Both SUPABASE_URL and SUPABASE_ANON_KEY must be provided together.';
    }
    if (RegExp(r'\s').hasMatch(supabaseUrl)) {
      return 'SUPABASE_URL must not contain whitespace.';
    }
    final parsedUrl = Uri.tryParse(supabaseUrl);
    if (parsedUrl == null ||
        parsedUrl.scheme != 'https' ||
        parsedUrl.host.isEmpty ||
        !parsedUrl.host.contains('.')) {
      return 'SUPABASE_URL must be a valid HTTPS Supabase project URL.';
    }
    final lowerHost = parsedUrl.host.toLowerCase();
    if (lowerHost.contains('your-project-ref') ||
        lowerHost.contains('example.com')) {
      return 'SUPABASE_URL cannot use a placeholder host.';
    }

    return _validateSupabaseClientKey(supabaseAnonKey);
  }

  bool get isSupabaseConfigValid => supabaseValidationError == null;

  /// Validates `BACKEND_BASE_URL` when supplied via `--dart-define`.
  /// Returns null when omitted (falls back to emulator/profile config) or valid.
  String? get backendUrlValidationError =>
      backendUrlValidationErrorFor();

  /// Mode-aware validation for `BACKEND_BASE_URL`.
  /// In release mode, non-HTTPS URLs are always rejected.
  String? backendUrlValidationErrorFor({bool isReleaseMode = kReleaseMode}) {
    if (backendBaseUrl.isEmpty) return null;
    return validateBackendUrl(
      backendBaseUrl,
      allowEmpty: true,
      requireHttps: isReleaseMode,
      label: 'BACKEND_BASE_URL',
    );
  }

  /// Validates a backend server URL candidate.
  /// When [requireHttps] is true, only `https://` URLs are permitted.
  static String? validateBackendUrl(
    String rawUrl, {
    bool allowEmpty = false,
    bool requireHttps = kReleaseMode,
    String label = 'Backend URL',
  }) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) {
      return allowEmpty ? null : '$label must not be empty.';
    }
    if (RegExp(r'\s').hasMatch(trimmed)) {
      return '$label must not contain whitespace.';
    }
    final parsed = Uri.tryParse(trimmed);
    if (parsed == null ||
        (parsed.scheme != 'http' && parsed.scheme != 'https') ||
        parsed.host.isEmpty) {
      return '$label must be a valid HTTP/HTTPS URL.';
    }
    if (requireHttps && parsed.scheme != 'https') {
      return '$label must use HTTPS in release builds.';
    }
    if (parsed.scheme == 'http' && !_isLocalDevelopmentHost(parsed.host)) {
      return 'Non-local $label must use HTTPS.';
    }
    return null;
  }

  bool get hasValidBackendOverride =>
      hasBackendBaseUrlOverride && backendUrlValidationError == null;

  /// Resolves the backend base URL for the active build mode.
  /// Release builds always require HTTPS and default to [cloudBackendUrl].
  String resolvedBackendBaseUrlFor({bool isReleaseMode = kReleaseMode}) {
    final modeOverrideErr =
        backendUrlValidationErrorFor(isReleaseMode: isReleaseMode);
    if (hasBackendBaseUrlOverride && modeOverrideErr == null) {
      return backendBaseUrl;
    }
    return isReleaseMode ? cloudBackendUrl : localDevelopmentBackendUrl;
  }

  String get resolvedBackendBaseUrl => resolvedBackendBaseUrlFor();

  static String? _validateSupabaseClientKey(String key) {
    if (RegExp(r'\s').hasMatch(key)) {
      return 'SUPABASE_ANON_KEY must not contain whitespace.';
    }
    final lower = key.toLowerCase();
    if (lower.contains('your_supabase') ||
        lower.contains('placeholder') ||
        lower.contains('anon_key_here')) {
      return 'SUPABASE_ANON_KEY cannot use a placeholder value.';
    }
    if (lower.startsWith('sb_secret_')) {
      return 'Supabase Secret keys (sb_secret_...) must never be used in the Flutter client.';
    }
    if (key.startsWith('sb_publishable_')) {
      final tokenPart = key.substring('sb_publishable_'.length);
      if (tokenPart.length < 12) {
        return 'SUPABASE_ANON_KEY publishable key appears incomplete or malformed.';
      }
      return null;
    }

    // Legacy JWT anon key check: accept only well-formed 3-segment JWT with role == "anon",
    // and strictly block service_role JWTs.
    final parts = key.split('.');
    if (parts.length == 3 && parts.every((p) => p.isNotEmpty)) {
      try {
        final normalized = base64Url.normalize(parts[1]);
        final decoded = utf8.decode(base64Url.decode(normalized));
        final payload = jsonDecode(decoded);
        if (payload is Map<String, dynamic>) {
          final role = payload['role']?.toString().trim().toLowerCase();
          if (role == 'service_role') {
            return 'Supabase service_role keys must never be used in the Flutter client.';
          }
          if (role == 'anon') {
            return null;
          }
        }
      } catch (_) {
        // Fall through to invalid format message.
      }
    }

    return 'Invalid SUPABASE_ANON_KEY format. Provide a Supabase Publishable key (sb_publishable_...).';
  }

  static bool _isLocalDevelopmentHost(String rawHost) {
    final host = rawHost.toLowerCase();
    if (host == 'localhost' || host == '127.0.0.1' || host == '10.0.2.2') {
      return true;
    }
    final ipv4 = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$')
        .firstMatch(host);
    if (ipv4 == null) return false;
    final a = int.tryParse(ipv4.group(1)!) ?? -1;
    final b = int.tryParse(ipv4.group(2)!) ?? -1;
    if (a == 10) return true;
    if (a == 192 && b == 168) return true;
    if (a == 172 && b >= 16 && b <= 31) return true;
    return false;
  }
}
