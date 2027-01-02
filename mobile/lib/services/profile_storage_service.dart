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

  static Future<UserProfile> getProfile() async {
    assert(_scopeRegistered);
    final appConfig = AppConfig.fromEnvironment();
    final hasValidOverride = appConfig.hasValidBackendOverride;
    final fallbackUrl = appConfig.resolvedBackendBaseUrl;

    final preferences = await SharedPreferences.getInstance();
    final raw = preferences.getString(_profileKey);
    if (raw == null || raw.isEmpty) {
      ApiConstants.baseUrl = fallbackUrl;
      return UserProfile(backendUrl: fallbackUrl);
    }

    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        final profile = UserProfile.fromJson(decoded);
        ApiConstants.baseUrl =
            hasValidOverride ? fallbackUrl : profile.backendUrl;
        return profile;
      }
    } catch (_) {
      // Fall back to default profile if stored JSON is invalid.
    }

    ApiConstants.baseUrl = fallbackUrl;
    return UserProfile(backendUrl: fallbackUrl);
  }

  static Future<void> saveProfile(UserProfile profile) async {
    final normalizedUrl = profile.backendUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final updated = profile.copyWith(
      backendUrl: normalizedUrl.isEmpty
          ? ApiConstants.defaultBaseUrl
          : normalizedUrl,
    );

    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(_profileKey, jsonEncode(updated.toJson()));
    await preferences.setString(
      LocalStorageScope.scopedKey('profile_updated_at'),
      DateTime.now().toUtc().toIso8601String(),
    );
    ApiConstants.baseUrl = updated.backendUrl;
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

  static Future<void> applyCloudProfile(
    UserProfile profile, {
    required DateTime updatedAt,
  }) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(_profileKey, jsonEncode(profile.toJson()));
    await preferences.setString(
      LocalStorageScope.scopedKey('profile_updated_at'),
      updatedAt.toUtc().toIso8601String(),
    );
    final appConfig = AppConfig.fromEnvironment();
    if (!appConfig.hasValidBackendOverride) {
      ApiConstants.baseUrl = profile.backendUrl;
    }
    changeVersion.value++;
  }
}
