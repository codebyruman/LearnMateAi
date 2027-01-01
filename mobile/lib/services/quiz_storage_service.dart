import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/quiz_question.dart';
import 'local_storage_scope.dart';

/// Persists generated quizzes and completed quiz attempts per PDF document.
class QuizStorageService {
  static String _quizKey(String documentId) =>
      LocalStorageScope.scopedKey('quiz_questions_$documentId');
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
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(
      _quizKey(documentId),
      jsonEncode(questions.map((q) => q.toJson()).toList()),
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
  }

  static Future<void> deleteQuizDataForDocument(String documentId) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove(_quizKey(documentId));
    await preferences.remove(_attemptsKey(documentId));
  }
}
