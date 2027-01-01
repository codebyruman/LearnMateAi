import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/study_activity.dart';
import 'local_storage_scope.dart';

/// Persists chronological study activities in SharedPreferences and notifies listeners.
class StudyHistoryService {
  static String get _historyKey =>
      LocalStorageScope.scopedKey('study_activities');
  static const int _maxEntries = 50;

  /// Incremented whenever activities are added, deleted, or cleared.
  static final ValueNotifier<int> changeVersion = ValueNotifier<int>(0);
  static final bool _scopeRegistered = _registerScopeListener();

  static bool _registerScopeListener() {
    LocalStorageScope.addScopeListener(() => changeVersion.value++);
    return true;
  }

  static Future<List<StudyActivity>> getActivities() async {
    assert(_scopeRegistered);
    final preferences = await SharedPreferences.getInstance();
    final rawItems = preferences.getStringList(_historyKey) ?? [];
    final activities = <StudyActivity>[];

    for (final raw in rawItems) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          activities.add(StudyActivity.fromJson(decoded));
        }
      } catch (_) {
        // Skip malformed activity records.
      }
    }

    return activities;
  }

  static Future<void> logActivity({
    required String documentId,
    required String documentTitle,
    required String activityType,
    String detail = '',
  }) async {
    final preferences = await SharedPreferences.getInstance();
    final existing = preferences.getStringList(_historyKey) ?? [];

    final activity = StudyActivity(
      id: 'act_${DateTime.now().microsecondsSinceEpoch}',
      documentId: documentId,
      documentTitle: documentTitle,
      activityType: activityType,
      detail: detail,
      createdAt: DateTime.now().toUtc(),
    );

    final updated = [jsonEncode(activity.toJson()), ...existing];
    if (updated.length > _maxEntries) {
      updated.removeRange(_maxEntries, updated.length);
    }

    await preferences.setStringList(_historyKey, updated);
    changeVersion.value++;
  }

  static Future<void> deleteActivitiesForDocument(String documentId) async {
    final preferences = await SharedPreferences.getInstance();
    final existing = preferences.getStringList(_historyKey) ?? [];

    final filtered = existing.where((raw) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          return decoded['documentId'] != documentId;
        }
      } catch (_) {
        // Keep unparseable check conservative; drop malformed entries.
      }
      return false;
    }).toList();

    await preferences.setStringList(_historyKey, filtered);
    changeVersion.value++;
  }

  static Future<void> clearHistory() async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove(_historyKey);
    changeVersion.value++;
  }
}
