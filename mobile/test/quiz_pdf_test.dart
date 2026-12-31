import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/app_theme.dart';
import 'package:mobile/models/quiz_question.dart';
import 'package:mobile/screens/quiz_pdf/quiz_pdf_screen.dart';
import 'package:mobile/services/document_storage_service.dart';
import 'package:mobile/services/quiz_storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('QuizQuestion and QuizAttempt serialize cleanly', () {
    const q = QuizQuestion(
      id: 'q1',
      question: 'What is thrashing?',
      options: ['Fast paging', 'Excessive paging', 'Deadlock', 'Caching'],
      correctIndex: 1,
      explanation: 'System spends more time paging than executing.',
    );

    final decodedQ = QuizQuestion.fromJson(q.toJson());
    expect(decodedQ.correctIndex, 1);
    expect(decodedQ.options.length, 4);

    final attempt = QuizAttempt(
      id: 'a1',
      documentId: 'doc_1',
      difficulty: 'hard',
      score: 4,
      totalQuestions: 5,
      completedAt: DateTime.utc(2026, 12, 23),
    );
    expect(attempt.percentage, 80);
    expect(QuizAttempt.fromJson(attempt.toJson()).score, 4);
  });

  test('QuizStorageService saves and cleans up on document delete', () async {
    await QuizStorageService.saveQuiz('doc_q', const [
      QuizQuestion(
        id: 'q1',
        question: 'Q?',
        options: ['A', 'B', 'C', 'D'],
        correctIndex: 0,
        explanation: 'Because A.',
      ),
    ]);

    expect((await QuizStorageService.getSavedQuiz('doc_q')).length, 1);

    await DocumentStorageService.deleteDocument('doc_q');
    expect(await QuizStorageService.getSavedQuiz('doc_q'), isEmpty);
  });

  testWidgets('QuizPdfScreen generates, checks answers, scores, and persists attempt', (
    WidgetTester tester,
  ) async {
    Future<List<QuizQuestion>> mockGenerator({
      required String filePath,
      int numQuestions = 5,
      String difficulty = 'medium',
    }) async {
      return const [
        QuizQuestion(
          id: 'q1',
          question: 'Which unit executes instructions?',
          options: ['CPU', 'RAM', 'Disk', 'Bus'],
          correctIndex: 0,
          explanation: 'CPU fetches and executes instructions.',
        ),
        QuizQuestion(
          id: 'q2',
          question: 'What stores volatile program data?',
          options: ['SSD', 'RAM', 'ROM', 'BIOS'],
          correctIndex: 1,
          explanation: 'RAM is volatile main memory.',
        ),
      ];
    }

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: QuizPdfScreen(
          documentId: 'doc_quiz_1',
          filePath: '/tmp/cpu.pdf',
          fileName: 'Architecture.pdf',
          generateQuiz: mockGenerator,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Test Your Understanding'), findsOneWidget);
    await tester.tap(find.text('Generate Quiz'));
    await tester.pumpAndSettle();

    expect(find.text('Question 1 of 2'), findsOneWidget);
    await tester.tap(find.text('CPU'));
    await tester.pump();
    await tester.tap(find.text('Check Answer'));
    await tester.pumpAndSettle();

    expect(find.text('CPU fetches and executes instructions.'), findsOneWidget);
    await tester.tap(find.text('Next Question'));
    await tester.pumpAndSettle();

    expect(find.text('Question 2 of 2'), findsOneWidget);
    await tester.tap(find.text('RAM'));
    await tester.pump();
    await tester.tap(find.text('Check Answer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Finish Quiz'));
    await tester.pumpAndSettle();

    expect(find.text('2 / 2 Correct'), findsOneWidget);
    expect(find.text('Accuracy: 100%'), findsOneWidget);

    final attempts = await QuizStorageService.getAttempts('doc_quiz_1');
    expect(attempts.length, 1);
    expect(attempts.first.score, 2);
  });

  testWidgets(
      'QuizPdfScreen supports difficulty selection, option states, setup return, and reduced motion',
      (WidgetTester tester) async {
    int? capturedCount;
    String? capturedDifficulty;

    Future<List<QuizQuestion>> mockGenerator({
      required String filePath,
      int numQuestions = 5,
      String difficulty = 'medium',
    }) async {
      capturedCount = numQuestions;
      capturedDifficulty = difficulty;
      return const [
        QuizQuestion(
          id: 'q1',
          question: 'Which data structure is FIFO?',
          options: ['Stack', 'Queue', 'Heap', 'Tree'],
          correctIndex: 1,
          explanation: 'A queue removes items in first-in, first-out order.',
        ),
      ];
    }

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: QuizPdfScreen(
            documentId: 'doc_quiz_ux',
            filePath: '/tmp/ds.pdf',
            fileName: 'DS.pdf',
            generateQuiz: mockGenerator,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final switcher = tester.widget<AnimatedSwitcher>(
      find.byType(AnimatedSwitcher).first,
    );
    expect(switcher.duration, Duration.zero);

    await tester.tap(find.text('Hard'));
    await tester.tap(find.text('10 Questions'));
    await tester.pump();

    await tester.tap(find.text('Generate Quiz'));
    await tester.pumpAndSettle();

    expect(capturedDifficulty, 'hard');
    expect(capturedCount, 10);

    final setupBtnFinder = find.widgetWithIcon(IconButton, Icons.tune_rounded);
    final setupSize = tester.getSize(setupBtnFinder);
    expect(setupSize.width, greaterThanOrEqualTo(48));
    expect(setupSize.height, greaterThanOrEqualTo(48));

    final optionCardFinder = find.ancestor(
      of: find.text('Stack'),
      matching: find.byType(InkWell),
    );
    expect(tester.getSize(optionCardFinder).height, greaterThanOrEqualTo(52));

    await tester.tap(find.text('Stack'));
    await tester.pump();
    await tester.tap(find.text('Check Answer'));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.cancel_rounded), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);

    await tester.tap(setupBtnFinder);
    await tester.pumpAndSettle();
    expect(find.text('Resume Current Quiz'), findsOneWidget);

    await tester.ensureVisible(find.text('Resume Current Quiz'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Resume Current Quiz'));
    await tester.pumpAndSettle();
    expect(find.text('Which data structure is FIFO?'), findsOneWidget);
  });

  testWidgets(
      'QuizPdfScreen supports custom quantities (1, 20, 50), validates invalid inputs, and handles incomplete responses',
      (WidgetTester tester) async {
    final requestedCounts = <int>[];
    var incompleteMode = false;

    Future<List<QuizQuestion>> mockGenerator({
      required String filePath,
      int numQuestions = 5,
      String difficulty = 'medium',
    }) async {
      requestedCounts.add(numQuestions);
      final actualCount = incompleteMode ? 2 : numQuestions;
      return List.generate(
        actualCount,
        (i) => QuizQuestion(
          id: 'q_${i + 1}',
          question: 'Unique Question ${i + 1}?',
          options: const ['A', 'B', 'C', 'D'],
          correctIndex: i % 4,
          explanation: 'Explanation ${i + 1}.',
        ),
      );
    }

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: QuizPdfScreen(
          documentId: 'doc_quiz_dyn',
          filePath: '/tmp/dyn.pdf',
          fileName: 'DynamicQuiz.pdf',
          generateQuiz: mockGenerator,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Test preset 20 Questions
    await tester.ensureVisible(find.text('20 Questions'));
    await tester.tap(find.text('20 Questions'));
    await tester.pump();
    expect(find.text('Selected: 20 Questions'), findsOneWidget);
    await tester.ensureVisible(find.text('Generate Quiz'));
    await tester.tap(find.text('Generate Quiz'));
    await tester.pumpAndSettle();
    expect(find.text('Question 1 of 20'), findsOneWidget);

    // Return to setup and test invalid custom inputs
    await tester.tap(find.byTooltip('Quiz Setup'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Custom'));
    await tester.tap(find.text('Custom'));
    await tester.pumpAndSettle();

    for (final bad in ['', '0', '-2', '3.5', '51', 'xyz']) {
      await tester.enterText(
        find.byKey(const Key('custom_quantity_field')),
        bad,
      );
      await tester.pump();
      await tester.ensureVisible(find.text('Generate Quiz'));
      await tester.tap(find.text('Generate Quiz'));
      await tester.pump();
      expect(find.text('Invalid quantity'), findsOneWidget);
    }
    expect(requestedCounts, [20]);

    // Test custom count = 1
    await tester.enterText(find.byKey(const Key('custom_quantity_field')), '1');
    await tester.pump();
    expect(find.text('Selected: 1 Question'), findsOneWidget);
    await tester.tap(find.text('Generate Quiz'));
    await tester.pumpAndSettle();
    expect(find.text('Question 1 of 1'), findsOneWidget);

    // Test custom count = 50
    await tester.tap(find.byTooltip('Quiz Setup'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Custom'));
    await tester.tap(find.text('Custom'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('custom_quantity_field')), '50');
    await tester.pump();
    expect(find.text('Selected: 50 Questions'), findsOneWidget);
    await tester.tap(find.text('Generate Quiz'));
    await tester.pumpAndSettle();
    expect(find.text('Question 1 of 50'), findsOneWidget);

    // Incomplete response warning when backend yields fewer than requested
    incompleteMode = true;
    await tester.tap(find.byTooltip('Quiz Setup'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('10 Questions'));
    await tester.pump();
    await tester.tap(find.text('Generate Quiz'));
    await tester.pumpAndSettle();
    expect(find.text('Question 1 of 2'), findsOneWidget);
    expect(
      find.textContaining('Generated 2 of 10 requested questions'),
      findsOneWidget,
    );
    expect(requestedCounts, [20, 1, 50, 10]);
  });
}
