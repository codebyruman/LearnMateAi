import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/app_theme.dart';
import 'package:mobile/core/constants/api_constants.dart';
import 'package:mobile/models/flashcard.dart';
import 'package:mobile/models/quiz_question.dart';
import 'package:mobile/models/study_activity.dart';
import 'package:mobile/screens/analytics/learning_analytics_screen.dart';
import 'package:mobile/screens/planner/study_planner_screen.dart';
import 'package:mobile/screens/profile/profile_screen.dart';
import 'package:mobile/services/analytics_service.dart';
import 'package:mobile/services/flashcards_storage_service.dart';
import 'package:mobile/services/profile_storage_service.dart';
import 'package:mobile/services/quiz_storage_service.dart';
import 'package:mobile/services/study_planner_storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ApiConstants.baseUrl = ApiConstants.defaultBaseUrl;
  });

  test('StudyTask serializes and StudyPlannerStorageService manages tasks', () async {
    final dueSoon = DateTime.utc(2026, 12, 26);
    final dueLater = DateTime.utc(2026, 12, 30);

    final second = await StudyPlannerStorageService.addTask(
      title: 'Practice Graph Algorithms',
      dueDate: dueLater,
    );
    final first = await StudyPlannerStorageService.addTask(
      title: 'Revise OS Deadlocks',
      dueDate: dueSoon,
      documentId: 'doc_1',
      documentTitle: 'OS.pdf',
    );

    var tasks = await StudyPlannerStorageService.getTasks();
    expect(tasks.length, 2);
    expect(tasks.first.title, 'Revise OS Deadlocks');

    await StudyPlannerStorageService.toggleTask(first.id);
    tasks = await StudyPlannerStorageService.getTasks();
    // Incomplete task sorts ahead of completed task
    expect(tasks.first.id, second.id);
    expect(tasks.last.isCompleted, isTrue);

    await StudyPlannerStorageService.deleteTask(second.id);
    tasks = await StudyPlannerStorageService.getTasks();
    expect(tasks.length, 1);
  });

  test('ProfileStorageService updates persisted profile and ApiConstants.baseUrl', () async {
    await ProfileStorageService.saveProfile(
      const UserProfile(
        displayName: 'Ruman',
        email: 'ruman@example.com',
        dailyGoalMinutes: 60,
        backendUrl: 'http://192.168.1.50:8000/',
      ),
    );

    expect(ApiConstants.baseUrl, 'http://192.168.1.50:8000');

    final loaded = await ProfileStorageService.getProfile();
    expect(loaded.displayName, 'Ruman');
    expect(loaded.dailyGoalMinutes, 60);
    expect(loaded.backendUrl, 'http://192.168.1.50:8000');
  });

  test('AnalyticsService computes quiz accuracy, flashcard mastery, and streak', () async {
    final tempDir = await Directory.systemTemp.createTemp('learnmate_test_');
    try {
      final dummyPdf = File('${tempDir.path}/dummy.pdf');
      await dummyPdf.writeAsBytes(List.filled(2048, 1));

      SharedPreferences.setMockInitialValues({
        'saved_documents': [
          jsonEncode({
            'id': 'doc_ana',
            'name': 'DBMS.pdf',
            'path': dummyPdf.path,
            'size': 2048,
          }),
        ],
      });

      await QuizStorageService.addAttempt(
        QuizAttempt(
          id: 'a1',
          documentId: 'doc_ana',
          difficulty: 'medium',
          score: 4,
          totalQuestions: 5,
          completedAt: DateTime.utc(2026, 12, 25),
        ),
      );
      await FlashcardsStorageService.saveFlashcards('doc_ana', [
        Flashcard(
          id: 'fc1',
          documentId: 'doc_ana',
          front: 'ACID',
          back: 'Atomicity, Consistency, Isolation, Durability',
          isMastered: true,
          createdAt: DateTime.utc(2026, 12, 25),
        ),
        Flashcard(
          id: 'fc2',
          documentId: 'doc_ana',
          front: 'BCNF',
          back: 'Boyce-Codd Normal Form',
          isMastered: false,
          createdAt: DateTime.utc(2026, 12, 25),
        ),
      ]);

      final now = DateTime(2026, 12, 25, 14, 0);
      final streak = AnalyticsService.calculateDayStreak(
        [
          StudyActivity(
            id: '1',
            documentId: 'doc_ana',
            documentTitle: 'DBMS.pdf',
            activityType: 'quiz',
            detail: '4/5',
            createdAt: now.toUtc(),
          ),
          StudyActivity(
            id: '2',
            documentId: 'doc_ana',
            documentTitle: 'DBMS.pdf',
            activityType: 'read',
            detail: 'Opened',
            createdAt: now.subtract(const Duration(days: 1)).toUtc(),
          ),
        ],
        now: now,
      );
      expect(streak, 2);

      final summary = await AnalyticsService.computeSummary(nowOverride: now);
      expect(summary.documentCount, 1);
      expect(summary.formattedStorageSize, '2.0 KB');
      expect(summary.quizzesCompleted, 1);
      expect(summary.averageQuizPercentage, 80);
      expect(summary.totalFlashcards, 2);
      expect(summary.masteredFlashcards, 1);
      expect(summary.flashcardMasteryPercentage, 50);
    } finally {
      await tempDir.delete(recursive: true);
    }
  });

  testWidgets('StudyPlannerScreen adds, completes, filters, and deletes tasks', (
    WidgetTester tester,
  ) async {
    await StudyPlannerStorageService.addTask(
      title: 'Late Revision Task',
      dueDate: DateTime.now().subtract(const Duration(days: 2)),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: const MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: StudyPlannerScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final switcher = tester.widget<AnimatedSwitcher>(
      find.ancestor(
        of: find.byKey(const ValueKey('list_planner_all')),
        matching: find.byType(AnimatedSwitcher),
      ),
    );
    expect(switcher.duration, Duration.zero);
    expect(find.text('Overdue'), findsOneWidget);

    final deleteSize = tester.getSize(
      find.widgetWithIcon(IconButton, Icons.delete_outline_rounded),
    );
    expect(deleteSize.width, greaterThanOrEqualTo(48));
    expect(deleteSize.height, greaterThanOrEqualTo(48));

    await tester.tap(find.byTooltip('Delete Task'));
    await tester.pumpAndSettle();
    expect(find.text('No Study Tasks Scheduled'), findsOneWidget);

    await tester.tap(find.text('Add Task'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'Review Trees & Graphs');
    await tester.tap(find.text('Add Task').last);
    await tester.pumpAndSettle();

    expect(find.text('Review Trees & Graphs'), findsOneWidget);
    expect(find.text('1 Pending · 0 Completed'), findsOneWidget);

    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    expect(find.text('0 Pending · 1 Completed'), findsOneWidget);

    await tester.tap(find.text('Pending'));
    await tester.pumpAndSettle();
    expect(find.text('No Study Tasks Scheduled'), findsOneWidget);

    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Delete Task'));
    await tester.pumpAndSettle();
    expect(find.text('No Study Tasks Scheduled'), findsOneWidget);
  });

  testWidgets('LearningAnalyticsScreen and ProfileScreen render persisted data', (
    WidgetTester tester,
  ) async {
    await ProfileStorageService.saveProfile(
      const UserProfile(
        displayName: 'Ruman Ahamed',
        email: 'ruman@learnmate.ai',
        dailyGoalMinutes: 50,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: const ProfileScreen(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Ruman Ahamed'), findsOneWidget);
    expect(find.text('ruman@learnmate.ai · Goal 50 min/day'), findsOneWidget);
    expect(find.text('http://10.0.2.2:8000'), findsOneWidget);

    final quickEditBtn = find.widgetWithIcon(IconButton, Icons.edit_outlined);
    final quickEditSize = tester.getSize(quickEditBtn);
    expect(quickEditSize.width, greaterThanOrEqualTo(48));
    expect(quickEditSize.height, greaterThanOrEqualTo(48));

    await tester.tap(quickEditBtn);
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextField, 'Ruman Ahamed'),
      'Ruman Updated',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.text('Ruman Updated'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: const MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: LearningAnalyticsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Quiz Accuracy'), findsOneWidget);
    expect(find.text('Flashcard Mastery'), findsOneWidget);
    expect(find.text('Activity Breakdown'), findsOneWidget);

    final switcher = tester.widget<AnimatedSwitcher>(
      find.ancestor(
        of: find.byKey(const ValueKey('content_analytics')),
        matching: find.byType(AnimatedSwitcher),
      ),
    );
    expect(switcher.duration, Duration.zero);

    final refreshBtn = find.widgetWithIcon(IconButton, Icons.refresh_rounded);
    final refreshSize = tester.getSize(refreshBtn);
    expect(refreshSize.width, greaterThanOrEqualTo(48));
    expect(refreshSize.height, greaterThanOrEqualTo(48));
    await tester.tap(refreshBtn);
    await tester.pumpAndSettle();
  });
}
