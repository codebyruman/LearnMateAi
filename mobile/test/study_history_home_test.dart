import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/app_theme.dart';
import 'package:mobile/models/study_activity.dart';
import 'package:mobile/screens/history/history_screen.dart';
import 'package:mobile/screens/home/home_screen.dart';
import 'package:mobile/services/document_storage_service.dart';
import 'package:mobile/services/study_history_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('StudyActivity serializes and deserializes cleanly', () {
    final now = DateTime.utc(2026, 12, 24, 15, 0);
    final activity = StudyActivity(
      id: 'act_1',
      documentId: 'doc_1',
      documentTitle: 'Networks.pdf',
      activityType: 'quiz',
      detail: 'Scored 4/5 (80%)',
      createdAt: now,
    );

    final decoded = StudyActivity.fromJson(activity.toJson());
    expect(decoded.id, 'act_1');
    expect(decoded.typeLabel, 'AI Quiz');
    expect(decoded.detail, 'Scored 4/5 (80%)');
  });

  test('StudyHistoryService logs newest first and cleans up on delete', () async {
    await StudyHistoryService.logActivity(
      documentId: 'doc_a',
      documentTitle: 'A.pdf',
      activityType: 'read',
      detail: 'Opened PDF',
    );
    await StudyHistoryService.logActivity(
      documentId: 'doc_b',
      documentTitle: 'B.pdf',
      activityType: 'summary',
      detail: 'Generated study notes',
    );

    final items = await StudyHistoryService.getActivities();
    expect(items.length, 2);
    expect(items.first.documentId, 'doc_b');

    await DocumentStorageService.deleteDocument('doc_b');
    final afterDelete = await StudyHistoryService.getActivities();
    expect(afterDelete.length, 1);
    expect(afterDelete.first.documentId, 'doc_a');
  });

  testWidgets('HistoryScreen shows empty state and updates live when logged', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: const HistoryScreen(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('No Study Activity Yet'), findsOneWidget);
    expect(find.text('0 Activities'), findsOneWidget);

    await StudyHistoryService.logActivity(
      documentId: 'doc_live',
      documentTitle: 'DBMS_Unit1.pdf',
      activityType: 'flashcards',
      detail: 'Generated 10 flashcards',
    );
    await tester.pumpAndSettle();

    expect(find.text('1 Activity'), findsOneWidget);
    expect(find.text('DBMS_Unit1.pdf'), findsOneWidget);
    expect(find.text('AI Flashcards · Generated 10 flashcards'), findsOneWidget);
  });

  testWidgets('HomeScreen displays live recent activity and routes empty quick action to Library', (
    WidgetTester tester,
  ) async {
    int? navigatedTab;

    await StudyHistoryService.logActivity(
      documentId: 'doc_home',
      documentTitle: 'Compiler_Design.pdf',
      activityType: 'chat',
      detail: 'What is LR parsing?',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          onNavigateTab: (index) => navigatedTab = index,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Compiler_Design.pdf'), findsOneWidget);
    expect(
      find.text('Chat with PDF · What is LR parsing?'),
      findsOneWidget,
    );

    // Tapping Study Notes with no PDFs routes to Library (tab 1)
    await tester.ensureVisible(find.text('Study Notes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Study Notes'));
    await tester.pumpAndSettle();
    expect(navigatedTab, 1);
  });

  testWidgets(
      'HistoryScreen filters by type and query, resets empty results, and respects reduced motion',
      (WidgetTester tester) async {
    await StudyHistoryService.logActivity(
      documentId: 'doc_1',
      documentTitle: 'Networks.pdf',
      activityType: 'quiz',
      detail: 'Scored 5/5',
    );
    await StudyHistoryService.logActivity(
      documentId: 'doc_2',
      documentTitle: 'OS_Notes.pdf',
      activityType: 'summary',
      detail: 'Generated study notes',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: const MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: HistoryScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final switcher = tester.widget<AnimatedSwitcher>(
      find.ancestor(
        of: find.byKey(const ValueKey('list_history')),
        matching: find.byType(AnimatedSwitcher),
      ),
    );
    expect(switcher.duration, Duration.zero);

    final clearSize = tester.getSize(
      find.widgetWithIcon(IconButton, Icons.delete_sweep_outlined),
    );
    expect(clearSize.width, greaterThanOrEqualTo(48));
    expect(clearSize.height, greaterThanOrEqualTo(48));

    await tester.tap(find.widgetWithText(FilterChip, 'Quiz'));
    await tester.pumpAndSettle();

    expect(find.text('Networks.pdf'), findsOneWidget);
    expect(find.text('OS_Notes.pdf'), findsNothing);

    await tester.enterText(find.byType(TextField), 'Nonexistent');
    await tester.pumpAndSettle();
    expect(find.text('No matching study activities'), findsOneWidget);

    await tester.tap(find.text('Reset Filters'));
    await tester.pumpAndSettle();

    expect(find.text('Networks.pdf'), findsOneWidget);
    expect(find.text('OS_Notes.pdf'), findsOneWidget);
  });
}
