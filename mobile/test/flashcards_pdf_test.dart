import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/app_theme.dart';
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
        theme: AppTheme.darkTheme,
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
        theme: AppTheme.darkTheme,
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

  testWidgets(
      'FlashcardsPdfScreen supports keyboard flip, swipe/stepper alternatives, setup return, and reduced motion',
      (WidgetTester tester) async {
    int? capturedCount;

    Future<List<Flashcard>> mockGenerator({
      required String documentId,
      required String filePath,
      int count = 10,
    }) async {
      capturedCount = count;
      final now = DateTime.utc(2026, 12, 25);
      return [
        Flashcard(
          id: 'fc1',
          documentId: documentId,
          front: 'What is Deadlock?',
          back: 'Circular waiting where no process can proceed.',
          createdAt: now,
        ),
        Flashcard(
          id: 'fc2',
          documentId: documentId,
          front: 'What is Thrashing?',
          back: 'Excessive paging overhead reducing CPU throughput.',
          createdAt: now,
        ),
      ];
    }

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: FlashcardsPdfScreen(
            documentId: 'doc_fc_ux',
            filePath: '/tmp/os2.pdf',
            fileName: 'Deadlock.pdf',
            generateFlashcards: mockGenerator,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final topSwitcher = tester.widget<AnimatedSwitcher>(
      find.byType(AnimatedSwitcher).first,
    );
    expect(topSwitcher.duration, Duration.zero);

    await tester.tap(find.text('15 Cards'));
    await tester.pump();
    await tester.tap(find.text('Generate Flashcards'));
    await tester.pumpAndSettle();

    expect(capturedCount, 15);

    final deckSetupBtn = find.widgetWithIcon(IconButton, Icons.tune_rounded);
    final setupSize = tester.getSize(deckSetupBtn);
    expect(setupSize.width, greaterThanOrEqualTo(48));
    expect(setupSize.height, greaterThanOrEqualTo(48));

    final cardSwitcher = tester.widget<AnimatedSwitcher>(
      find.byType(AnimatedSwitcher).last,
    );
    expect(cardSwitcher.duration, Duration.zero);

    // Focus the flashcard InkWell (using descendant context inside InkWell) and activate via keyboard Enter
    final focusNode = Focus.of(tester.element(find.text('What is Deadlock?')));
    focusNode.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(
      find.text('Circular waiting where no process can proceed.'),
      findsOneWidget,
    );

    // Open Deck Setup and safely resume current deck
    await tester.tap(deckSetupBtn);
    await tester.pumpAndSettle();
    expect(find.text('Resume Current Deck'), findsOneWidget);

    await tester.tap(find.text('Resume Current Deck'));
    await tester.pumpAndSettle();
    expect(find.text('Card 1 of 2'), findsOneWidget);
  });

  testWidgets(
      'FlashcardsPdfScreen supports custom counts (1, 5, 20, 50), validates invalid inputs, and handles incomplete responses',
      (WidgetTester tester) async {
    final requestedCounts = <int>[];
    var incompleteMode = false;

    Future<List<Flashcard>> mockGenerator({
      required String documentId,
      required String filePath,
      int count = 10,
    }) async {
      requestedCounts.add(count);
      final actualCount = incompleteMode ? 3 : count;
      final now = DateTime.utc(2026, 12, 28);
      return List.generate(
        actualCount,
        (i) => Flashcard(
          id: 'fc_${i + 1}',
          documentId: documentId,
          front: 'Unique Card Front ${i + 1}',
          back: 'Clear Card Back ${i + 1}',
          createdAt: now,
        ),
      );
    }

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: FlashcardsPdfScreen(
          documentId: 'doc_fc_dyn',
          filePath: '/tmp/dyn_fc.pdf',
          fileName: 'DynamicDeck.pdf',
          generateFlashcards: mockGenerator,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Test preset 20 Cards
    await tester.ensureVisible(find.text('20 Cards'));
    await tester.tap(find.text('20 Cards'));
    await tester.pump();
    expect(find.text('Selected: 20 Cards'), findsOneWidget);
    await tester.ensureVisible(find.text('Generate Flashcards'));
    await tester.tap(find.text('Generate Flashcards'));
    await tester.pumpAndSettle();
    expect(find.text('Card 1 of 20'), findsOneWidget);

    // Return to setup and test invalid custom inputs
    await tester.tap(find.byTooltip('Deck Setup'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Custom'));
    await tester.tap(find.text('Custom'));
    await tester.pumpAndSettle();

    for (final bad in ['', '0', '-5', '7.2', '51', 'abc']) {
      await tester.enterText(
        find.byKey(const Key('custom_quantity_field')),
        bad,
      );
      await tester.pump();
      await tester.ensureVisible(find.text('Generate Flashcards'));
      await tester.tap(find.text('Generate Flashcards'));
      await tester.pump();
      expect(find.text('Invalid quantity'), findsOneWidget);
    }
    expect(requestedCounts, [20]);

    // Test custom count = 1
    await tester.enterText(find.byKey(const Key('custom_quantity_field')), '1');
    await tester.pump();
    expect(find.text('Selected: 1 Card'), findsOneWidget);
    await tester.tap(find.text('Generate Flashcards'));
    await tester.pumpAndSettle();
    expect(find.text('Card 1 of 1'), findsOneWidget);

    // Test custom count = 50
    await tester.tap(find.byTooltip('Deck Setup'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Custom'));
    await tester.tap(find.text('Custom'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('custom_quantity_field')), '50');
    await tester.pump();
    expect(find.text('Selected: 50 Cards'), findsOneWidget);
    await tester.tap(find.text('Generate Flashcards'));
    await tester.pumpAndSettle();
    expect(find.text('Card 1 of 50'), findsOneWidget);

    // Incomplete response warning
    incompleteMode = true;
    await tester.tap(find.byTooltip('Deck Setup'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('5 Cards'));
    await tester.pump();
    await tester.tap(find.text('Generate Flashcards'));
    await tester.pumpAndSettle();
    expect(find.text('Card 1 of 3'), findsOneWidget);
    expect(
      find.textContaining('Generated 3 of 5 requested flashcards'),
      findsOneWidget,
    );
    expect(requestedCounts, [20, 1, 50, 5]);
  });
}
