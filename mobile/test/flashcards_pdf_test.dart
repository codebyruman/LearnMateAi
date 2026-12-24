import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/models/flashcard.dart';
import 'package:mobile/screens/flashcards_pdf/flashcards_pdf_screen.dart';
import 'package:mobile/services/document_storage_service.dart';
import 'package:mobile/services/flashcards_storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('Flashcard serializes and deserializes cleanly', () {
    final now = DateTime.utc(2026, 12, 24);
    final card = Flashcard(
      id: 'fc1',
      documentId: 'doc_1',
      front: 'Define Semaphore.',
      back: 'A synchronization primitive using an integer counter.',
      isMastered: true,
      createdAt: now,
    );

    final decoded = Flashcard.fromJson(card.toJson());
    expect(decoded.id, 'fc1');
    expect(decoded.isMastered, isTrue);
    expect(decoded.back, card.back);
  });

  test('FlashcardsStorageService persists and cleans up on document delete', () async {
    await FlashcardsStorageService.saveFlashcards('doc_fc', [
      Flashcard(
        id: 'fc1',
        documentId: 'doc_fc',
        front: 'Front',
        back: 'Back',
        createdAt: DateTime.utc(2026, 12, 24),
      ),
    ]);

    expect((await FlashcardsStorageService.getFlashcards('doc_fc')).length, 1);

    await DocumentStorageService.deleteDocument('doc_fc');
    expect(await FlashcardsStorageService.getFlashcards('doc_fc'), isEmpty);
  });

  testWidgets('FlashcardsPdfScreen generates, flips, marks mastered, and persists', (
    WidgetTester tester,
  ) async {
    Future<List<Flashcard>> mockGenerator({
      required String documentId,
      required String filePath,
      int count = 10,
    }) async {
      final now = DateTime.utc(2026, 12, 24);
      return [
        Flashcard(
          id: 'fc1',
          documentId: documentId,
          front: 'What is Virtual Memory?',
          back: 'Abstraction giving processes an illusion of large contiguous memory.',
          createdAt: now,
        ),
        Flashcard(
          id: 'fc2',
          documentId: documentId,
          front: 'What is a Page Fault?',
          back: 'Interrupt raised when a referenced page is not in physical RAM.',
          createdAt: now,
        ),
      ];
    }

    await tester.pumpWidget(
      MaterialApp(
        home: FlashcardsPdfScreen(
          documentId: 'doc_fc_ui',
          filePath: '/tmp/os.pdf',
          fileName: 'OS_Memory.pdf',
          generateFlashcards: mockGenerator,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Active Recall Flashcards'), findsOneWidget);
    await tester.tap(find.text('Generate Flashcards'));
    await tester.pumpAndSettle();

    expect(find.text('Card 1 of 2'), findsOneWidget);
    expect(find.text('What is Virtual Memory?'), findsOneWidget);

    // Flip card to see answer
    await tester.tap(find.text('What is Virtual Memory?'));
    await tester.pumpAndSettle();
    expect(
      find.text('Abstraction giving processes an illusion of large contiguous memory.'),
      findsOneWidget,
    );

    // Mark mastered and navigate to card 2
    await tester.tap(find.text('Mark as Mastered'));
    await tester.pumpAndSettle();
    expect(find.text('Mastered 1 / 2'), findsOneWidget);

    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(find.text('Card 2 of 2'), findsOneWidget);
    expect(find.text('What is a Page Fault?'), findsOneWidget);

    // Reopen screen and verify mastery persisted
    await tester.pumpWidget(
      MaterialApp(
        home: FlashcardsPdfScreen(
          documentId: 'doc_fc_ui',
          filePath: '/tmp/os.pdf',
          fileName: 'OS_Memory.pdf',
          generateFlashcards: mockGenerator,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Mastered 1 / 2'), findsOneWidget);
  });
}
