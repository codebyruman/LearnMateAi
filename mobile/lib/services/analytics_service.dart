import '../models/study_activity.dart';
import 'document_storage_service.dart';
import 'flashcards_storage_service.dart';
import 'quiz_storage_service.dart';
import 'study_history_service.dart';
import 'study_planner_storage_service.dart';

class LearningAnalyticsSummary {
  final int documentCount;
  final int totalStorageBytes;
  final int totalActivities;
  final int dayStreak;
  final int quizzesCompleted;
  final int averageQuizPercentage;
  final int totalFlashcards;
  final int masteredFlashcards;
  final int pendingTasks;
  final int completedTasks;
  final Map<String, int> activityCounts;

  const LearningAnalyticsSummary({
    required this.documentCount,
    required this.totalStorageBytes,
    required this.totalActivities,
    required this.dayStreak,
    required this.quizzesCompleted,
    required this.averageQuizPercentage,
    required this.totalFlashcards,
    required this.masteredFlashcards,
    required this.pendingTasks,
    required this.completedTasks,
    required this.activityCounts,
  });

  int get flashcardMasteryPercentage => totalFlashcards == 0
      ? 0
      : ((masteredFlashcards / totalFlashcards) * 100).round();

  String get formattedStorageSize {
    if (totalStorageBytes < 1024) return '$totalStorageBytes B';
    final kb = totalStorageBytes / 1024;
    if (kb < 1024) return '${kb.toStringAsFixed(1)} KB';
    final mb = kb / 1024;
    return '${mb.toStringAsFixed(2)} MB';
  }
}

/// Aggregates real learning metrics across all local persistence stores.
class AnalyticsService {
  static Future<LearningAnalyticsSummary> computeSummary({
    DateTime? nowOverride,
  }) async {
    final documents = await DocumentStorageService.getSavedDocuments();
    final activities = await StudyHistoryService.getActivities();
    final tasks = await StudyPlannerStorageService.getTasks();

    var totalBytes = 0;
    var quizzesCompleted = 0;
    var percentageSum = 0;
    var totalFlashcards = 0;
    var masteredFlashcards = 0;

    for (final doc in documents) {
      totalBytes += doc.size;

      final attempts = await QuizStorageService.getAttempts(doc.id);
      quizzesCompleted += attempts.length;
      for (final attempt in attempts) {
        percentageSum += attempt.percentage;
      }

      final cards = await FlashcardsStorageService.getFlashcards(doc.id);
      totalFlashcards += cards.length;
      masteredFlashcards += cards.where((c) => c.isMastered).length;
    }

    final counts = <String, int>{
      'read': 0,
      'summary': 0,
      'chat': 0,
      'quiz': 0,
      'flashcards': 0,
    };
    for (final activity in activities) {
      counts[activity.activityType] = (counts[activity.activityType] ?? 0) + 1;
    }

    return LearningAnalyticsSummary(
      documentCount: documents.length,
      totalStorageBytes: totalBytes,
      totalActivities: activities.length,
      dayStreak: calculateDayStreak(activities, now: nowOverride),
      quizzesCompleted: quizzesCompleted,
      averageQuizPercentage:
          quizzesCompleted == 0 ? 0 : (percentageSum / quizzesCompleted).round(),
      totalFlashcards: totalFlashcards,
      masteredFlashcards: masteredFlashcards,
      pendingTasks: tasks.where((t) => !t.isCompleted).length,
      completedTasks: tasks.where((t) => t.isCompleted).length,
      activityCounts: counts,
    );
  }

  /// Counts consecutive local calendar days with recorded study activity.
  static int calculateDayStreak(
    List<StudyActivity> activities, {
    DateTime? now,
  }) {
    if (activities.isEmpty) return 0;

    final activeDays = activities
        .map((a) => a.createdAt.toLocal())
        .map((dt) => DateTime(dt.year, dt.month, dt.day))
        .toSet();

    final reference = (now ?? DateTime.now()).toLocal();
    var cursor = DateTime(reference.year, reference.month, reference.day);

    // Allow streak to continue if user studied yesterday even if not yet today.
    if (!activeDays.contains(cursor)) {
      cursor = cursor.subtract(const Duration(days: 1));
      if (!activeDays.contains(cursor)) {
        return 0;
      }
    }

    var streak = 0;
    while (activeDays.contains(cursor)) {
      streak++;
      cursor = cursor.subtract(const Duration(days: 1));
    }
    return streak;
  }
}
