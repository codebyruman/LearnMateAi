import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/quiz_question.dart';
import 'cloud_sync_service.dart';
import 'local_storage_scope.dart';

/// Persists generated quizzes and completed quiz attempts per PDF document.
class QuizStorageService {
  static String _quizKey(String documentId) =>
      LocalStorageScope.scopedKey('quiz_questions_$documentId');
  static String _quizUpdatedKey(String documentId) =>
      LocalStorageScope.scopedKey('quiz_updated_at_$documentId');
  static String _attemptsKey(String documentId) =>
      LocalStorageScope.scopedKey('quiz_attempts_$documentId');

  static Future<List<QuizQuestion>> getSavedQuiz(String documentId) async {
    final preferences = await SharedPreferences.getInstance();
    final raw = preferences.getString(_quizKey(documentId));
    if (raw == null || raw.isEmpty) return [];

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(QuizQuestion.fromJson)
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> saveQuiz(
    String documentId,
    List<QuizQuestion> questions,
  ) async {
    final now = DateTime.now().toUtc();
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(
      _quizKey(documentId),
      jsonEncode(questions.map((q) => q.toJson()).toList()),
    );
    await preferences.setString(
      _quizUpdatedKey(documentId),
      now.toIso8601String(),
    );
    await CloudSyncService.instance.enqueueMutation(
      PendingSyncOp(
        key: 'quizzes:$documentId',
        entity: 'quizzes',
        op: 'upsert',
        documentId: documentId,
        payload: {
          'document_id': documentId,
          'questions': questions.map((q) => q.toJson()).toList(),
        },
        timestamp: now,
      ),
    );
  }

  static Future<List<QuizAttempt>> getAttempts(String documentId) async {
    final preferences = await SharedPreferences.getInstance();
    final rawItems = preferences.getStringList(_attemptsKey(documentId)) ?? [];
    final attempts = <QuizAttempt>[];

    for (final raw in rawItems) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          attempts.add(QuizAttempt.fromJson(decoded));
        }
      } catch (_) {
        // Skip malformed records.
      }
    }

    return attempts;
  }

  static Future<void> addAttempt(QuizAttempt attempt) async {
    final preferences = await SharedPreferences.getInstance();
    final existing = preferences.getStringList(
          _attemptsKey(attempt.documentId),
        ) ??
        [];
    existing.insert(0, jsonEncode(attempt.toJson()));
    await preferences.setStringList(
      _attemptsKey(attempt.documentId),
      existing,
    );
    await CloudSyncService.instance.enqueueMutation(
      PendingSyncOp(
        key: 'quiz_attempts:${attempt.id}',
        entity: 'quiz_attempts',
        op: 'upsert',
        documentId: attempt.documentId,
        payload: {
          'id': attempt.id,
          'document_id': attempt.documentId,
          'difficulty': attempt.difficulty,
          'score': attempt.score,
          'total_questions': attempt.totalQuestions,
          'completed_at': attempt.completedAt.toUtc().toIso8601String(),
        },
        timestamp: attempt.completedAt.toUtc(),
      ),
    );
  }

  static Future<void> deleteQuizDataForDocument(String documentId) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove(_quizKey(documentId));
    await preferences.remove(_quizUpdatedKey(documentId));
    await preferences.remove(_attemptsKey(documentId));
    final now = DateTime.now().toUtc();
    await CloudSyncService.instance.enqueueMutation(
      PendingSyncOp(
        key: 'quizzes:$documentId',
        entity: 'quizzes',
        op: 'delete_by_doc',
        documentId: documentId,
        timestamp: now,
      ),
    );
    await CloudSyncService.instance.enqueueMutation(
      PendingSyncOp(
        key: 'quiz_attempts_doc:$documentId',
        entity: 'quiz_attempts',
        op: 'delete_by_doc',
        documentId: documentId,
        timestamp: now,
      ),
    );
  }

  static Future<void> applyCloudQuiz(
    String documentId,
    List<QuizQuestion> questions, {
    DateTime? updatedAt,
  }) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(
      _quizKey(documentId),
      jsonEncode(questions.map((q) => q.toJson()).toList()),
    );
    if (updatedAt != null) {
      await preferences.setString(
        _quizUpdatedKey(documentId),
        updatedAt.toUtc().toIso8601String(),
      );
    }
  }

  static Future<void> applyCloudQuizDeletion(String documentId) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove(_quizKey(documentId));
    await preferences.remove(_quizUpdatedKey(documentId));
  }

  static Future<void> applyCloudAttempts(
    String documentId,
    List<QuizAttempt> attempts,
  ) async {
    final preferences = await SharedPreferences.getInstance();
    if (attempts.isEmpty) {
      await preferences.remove(_attemptsKey(documentId));
    } else {
      await preferences.setStringList(
        _attemptsKey(documentId),
        attempts.map((a) => jsonEncode(a.toJson())).toList(),
      );
    }
  }
}
