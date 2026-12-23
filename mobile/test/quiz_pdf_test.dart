import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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
}
