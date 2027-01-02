import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/study_task.dart';
import 'cloud_sync_service.dart';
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
    await CloudSyncService.instance.enqueueMutation(
      PendingSyncOp(
        key: 'study_tasks:${task.id}',
        entity: 'study_tasks',
        op: 'upsert',
        documentId: task.documentId,
        payload: {
          'id': task.id,
          'document_id': task.documentId,
          'document_title': task.documentTitle,
          'title': task.title,
          'due_date': task.dueDate.toIso8601String(),
          'is_completed': task.isCompleted,
          'created_at': task.createdAt.toIso8601String(),
        },
        timestamp: task.createdAt,
      ),
    );
    return task;
  }

  static Future<void> toggleTask(String taskId) async {
    final tasks = await getTasks();
    StudyTask? toggled;
    final updated = tasks.map((t) {
      if (t.id == taskId) {
        toggled = t.copyWith(isCompleted: !t.isCompleted);
        return toggled!;
      }
      return t;
    }).toList();
    await _saveAll(updated);
    if (toggled != null) {
      final t = toggled!;
      await CloudSyncService.instance.enqueueMutation(
        PendingSyncOp(
          key: 'study_tasks:${t.id}',
          entity: 'study_tasks',
          op: 'upsert',
          documentId: t.documentId,
          payload: {
            'id': t.id,
            'document_id': t.documentId,
            'document_title': t.documentTitle,
            'title': t.title,
            'due_date': t.dueDate.toIso8601String(),
            'is_completed': t.isCompleted,
            'created_at': t.createdAt.toIso8601String(),
          },
          timestamp: DateTime.now().toUtc(),
        ),
      );
    }
  }

  static Future<void> deleteTask(String taskId) async {
    final tasks = await getTasks();
    final updated = tasks.where((t) => t.id != taskId).toList();
    await _saveAll(updated);
    await CloudSyncService.instance.enqueueMutation(
      PendingSyncOp(
        key: 'study_tasks:$taskId',
        entity: 'study_tasks',
        op: 'delete',
        payload: {'id': taskId},
        timestamp: DateTime.now().toUtc(),
      ),
    );
  }

  static Future<void> applyCloudTasks(List<StudyTask> tasks) async {
    await _saveAll(tasks);
  }
}
