import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/study_task.dart';
import 'local_storage_scope.dart';

/// Persists scheduled study tasks in SharedPreferences and notifies listeners.
class StudyPlannerStorageService {
  static String get _tasksKey =>
      LocalStorageScope.scopedKey('study_planner_tasks');
  static final ValueNotifier<int> changeVersion = ValueNotifier<int>(0);
  static final bool _scopeRegistered = _registerScopeListener();

  static bool _registerScopeListener() {
    LocalStorageScope.addScopeListener(() => changeVersion.value++);
    return true;
  }

  static Future<List<StudyTask>> getTasks() async {
    assert(_scopeRegistered);
    final preferences = await SharedPreferences.getInstance();
    final rawItems = preferences.getStringList(_tasksKey) ?? [];
    final tasks = <StudyTask>[];

    for (final raw in rawItems) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          tasks.add(StudyTask.fromJson(decoded));
        }
      } catch (_) {
        // Skip invalid task records.
      }
    }

    tasks.sort((a, b) {
      if (a.isCompleted != b.isCompleted) {
        return a.isCompleted ? 1 : -1;
      }
      return a.dueDate.compareTo(b.dueDate);
    });

    return tasks;
  }

  static Future<void> _saveAll(List<StudyTask> tasks) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setStringList(
      _tasksKey,
      tasks.map((t) => jsonEncode(t.toJson())).toList(),
    );
    changeVersion.value++;
  }

  static Future<StudyTask> addTask({
    required String title,
    required DateTime dueDate,
    String? documentId,
    String? documentTitle,
  }) async {
    final tasks = await getTasks();
    final task = StudyTask(
      id: 'task_${DateTime.now().microsecondsSinceEpoch}',
      title: title.trim(),
      documentId: documentId,
      documentTitle: documentTitle,
      dueDate: dueDate.toUtc(),
      createdAt: DateTime.now().toUtc(),
    );
    await _saveAll([task, ...tasks]);
    return task;
  }

  static Future<void> toggleTask(String taskId) async {
    final tasks = await getTasks();
    final updated = tasks
        .map((t) => t.id == taskId ? t.copyWith(isCompleted: !t.isCompleted) : t)
        .toList();
    await _saveAll(updated);
  }

  static Future<void> deleteTask(String taskId) async {
    final tasks = await getTasks();
    final updated = tasks.where((t) => t.id != taskId).toList();
    await _saveAll(updated);
  }
}
