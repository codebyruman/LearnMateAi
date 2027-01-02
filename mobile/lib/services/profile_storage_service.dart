import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/config/app_config.dart';
import '../core/constants/api_constants.dart';
import 'cloud_sync_service.dart';
import 'local_storage_scope.dart';

class UserProfile {
  final String displayName;
  final String email;
  final int dailyGoalMinutes;
  final String backendUrl;

  const UserProfile({
    this.displayName = 'LearnMate Student',
    this.email = 'student@learnmate.ai',
    this.dailyGoalMinutes = 45,
    this.backendUrl = ApiConstants.defaultBaseUrl,
  });

  UserProfile copyWith({
    String? displayName,
    String? email,
    int? dailyGoalMinutes,
    String? backendUrl,
  }) {
    return UserProfile(
      displayName: displayName ?? this.displayName,
      email: email ?? this.email,
      dailyGoalMinutes: dailyGoalMinutes ?? this.dailyGoalMinutes,
      backendUrl: backendUrl ?? this.backendUrl,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'displayName': displayName,
      'email': email,
      'dailyGoalMinutes': dailyGoalMinutes,
      'backendUrl': backendUrl,
    };
  }

  factory UserProfile.fromJson(Map<String, dynamic> json) {
    final rawUrl = (json['backendUrl'] as String? ?? '').trim();
    return UserProfile(
      displayName: (json['displayName'] as String? ?? '').trim().isNotEmpty
          ? (json['displayName'] as String).trim()
          : 'LearnMate Student',
      email: (json['email'] as String? ?? '').trim().isNotEmpty
          ? (json['email'] as String).trim()
          : 'student@learnmate.ai',
      dailyGoalMinutes: (json['dailyGoalMinutes'] as num?)?.toInt() ?? 45,
      backendUrl: rawUrl.isNotEmpty ? rawUrl : ApiConstants.defaultBaseUrl,
    );
  }
}

/// Persists local student profile preferences and active backend URL.
class ProfileStorageService {
  static String get _profileKey =>
      LocalStorageScope.scopedKey('user_profile_settings');
  static final ValueNotifier<int> changeVersion = ValueNotifier<int>(0);
  static final bool _scopeRegistered = _registerScopeListener();

  static bool _registerScopeListener() {
    LocalStorageScope.addScopeListener(() => changeVersion.value++);
    return true;
  }

  static Future<UserProfile> getProfile({
    bool? isReleaseMode,
    AppConfig? appConfig,
  }) async {
    assert(_scopeRegistered);
    final release = isReleaseMode ?? kReleaseMode;
    final config = appConfig ?? AppConfig.fromEnvironment();
    final hasValidOverride = config.hasBackendBaseUrlOverride &&
        config.backendUrlValidationErrorFor(isReleaseMode: release) == null;
    final configuredUrl = config.resolvedBackendBaseUrlFor(
      isReleaseMode: release,
    );

    final preferences = await SharedPreferences.getInstance();
    final raw = preferences.getString(_profileKey);
    if (raw == null || raw.isEmpty) {
      ApiConstants.baseUrl = configuredUrl;
      return UserProfile(backendUrl: configuredUrl);
    }

    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        final profile = UserProfile.fromJson(decoded);
        if (release) {
          // Release builds must never allow stored preferences to override
          // the configured HTTPS backend URL or reintroduce cleartext HTTP.
          ApiConstants.baseUrl = configuredUrl;
          return profile.copyWith(backendUrl: configuredUrl);
        }
        final storedErr = AppConfig.validateBackendUrl(
          profile.backendUrl,
          requireHttps: false,
        );
        if (hasValidOverride || storedErr != null) {
          ApiConstants.baseUrl = configuredUrl;
          return hasValidOverride
              ? profile
              : profile.copyWith(backendUrl: configuredUrl);
        }
        ApiConstants.baseUrl = profile.backendUrl;
        return profile;
      }
    } catch (_) {
      // Fall back to default profile if stored JSON is invalid.
    }

    ApiConstants.baseUrl = configuredUrl;
    return UserProfile(backendUrl: configuredUrl);
  }

  static Future<void> saveProfile(
    UserProfile profile, {
    bool? isReleaseMode,
    AppConfig? appConfig,
  }) async {
    final release = isReleaseMode ?? kReleaseMode;
    final config = appConfig ?? AppConfig.fromEnvironment();
    final hasValidOverride = config.hasBackendBaseUrlOverride &&
        config.backendUrlValidationErrorFor(isReleaseMode: release) == null;
    final configuredUrl = config.resolvedBackendBaseUrlFor(
      isReleaseMode: release,
    );

    final normalizedUrl = profile.backendUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final String effectiveUrl;
    if (release) {
      // Enforce immutable HTTPS backend configuration in release builds.
      effectiveUrl = configuredUrl;
    } else if (normalizedUrl.isEmpty) {
      effectiveUrl = ApiConstants.defaultBaseUrl;
    } else {
      final err = AppConfig.validateBackendUrl(
        normalizedUrl,
        requireHttps: false,
      );
      if (err != null) {
        throw FormatException(err);
      }
      effectiveUrl = normalizedUrl;
    }

    final updated = profile.copyWith(backendUrl: effectiveUrl);

    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(_profileKey, jsonEncode(updated.toJson()));
    await preferences.setString(
      LocalStorageScope.scopedKey('profile_updated_at'),
      DateTime.now().toUtc().toIso8601String(),
    );
    ApiConstants.baseUrl =
        (release || hasValidOverride) ? configuredUrl : updated.backendUrl;
    changeVersion.value++;

    await CloudSyncService.instance.enqueueMutation(
      PendingSyncOp(
        key: 'profiles:self',
        entity: 'profiles',
        op: 'upsert',
        payload: {
          'display_name': updated.displayName,
          'email': updated.email,
          'daily_goal_minutes': updated.dailyGoalMinutes,
        },
        timestamp: DateTime.now().toUtc(),
      ),
    );
  }

  /// Updates the custom backend URL in debug builds only.
  /// Throws [StateError] in release builds and [FormatException] on invalid URLs.
  static Future<void> saveBackendUrl(
    UserProfile profile,
    String rawUrl, {
    bool? isReleaseMode,
    AppConfig? appConfig,
  }) async {
    final release = isReleaseMode ?? kReleaseMode;
    if (release) {
      throw StateError(
        'Backend Server URL cannot be changed in release builds.',
      );
    }
    final normalized = rawUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final err = AppConfig.validateBackendUrl(normalized, requireHttps: false);
    if (err != null) {
      throw FormatException(err);
    }
    await saveProfile(
      profile.copyWith(backendUrl: normalized),
      isReleaseMode: false,
      appConfig: appConfig,
    );
  }

  static Future<void> applyCloudProfile(
    UserProfile profile, {
    required DateTime updatedAt,
    bool? isReleaseMode,
    AppConfig? appConfig,
  }) async {
    final release = isReleaseMode ?? kReleaseMode;
    final config = appConfig ?? AppConfig.fromEnvironment();
    final hasValidOverride = config.hasBackendBaseUrlOverride &&
        config.backendUrlValidationErrorFor(isReleaseMode: release) == null;
    final configuredUrl = config.resolvedBackendBaseUrlFor(
      isReleaseMode: release,
    );
    final sanitizedProfile =
        release ? profile.copyWith(backendUrl: configuredUrl) : profile;

    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(
      _profileKey,
      jsonEncode(sanitizedProfile.toJson()),
    );
    await preferences.setString(
      LocalStorageScope.scopedKey('profile_updated_at'),
      updatedAt.toUtc().toIso8601String(),
    );
    if (release || hasValidOverride) {
      ApiConstants.baseUrl = configuredUrl;
    } else if (AppConfig.validateBackendUrl(
          sanitizedProfile.backendUrl,
          requireHttps: false,
        ) ==
        null) {
      ApiConstants.baseUrl = sanitizedProfile.backendUrl;
    }
    changeVersion.value++;
  }
}
