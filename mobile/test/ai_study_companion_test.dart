import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/app_theme.dart';
import 'package:mobile/models/study_note.dart';
import 'package:mobile/screens/ai_study_companion/ai_study_companion_screen.dart';
import 'package:mobile/services/ai_summary_service.dart';
import 'package:mobile/services/document_storage_service.dart';
import 'package:mobile/services/study_notes_storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('StudyNote stays backwards compatible with legacy notes and serializes topics cleanly', () {
    final legacyJson = {
      'id': 'note_old',
      'documentId': 'doc_old',
      'title': 'Legacy_OS.pdf',
      'contentMarkdown': '## Chapter Overview\nOld markdown notes.',
      'createdAt': '2026-12-22T10:00:00.000Z',
      'updatedAt': '2026-12-22T10:00:00.000Z',
    };

    final legacyNote = StudyNote.fromJson(legacyJson);
    expect(legacyNote.hasCompanionData, isFalse);
    expect(legacyNote.topics, isEmpty);
    expect(legacyNote.contentMarkdown, contains('Old markdown notes'));

    const topic = StudyTopic(
      name: 'Supervised Learning',
      description: 'Learn with labelled training examples.',
      searchQuery: 'supervised learning explained with examples',
      level: 'Beginner',
    );
    expect(
      topic.youtubeSearchUri.toString(),
      'https://www.youtube.com/results?search_query=supervised+learning+explained+with+examples',
    );

    final companionNote = StudyNote(
      id: 'note_new',
      documentId: 'doc_new',
      title: 'ML Notes',
      contentMarkdown: '## Document Overview\nSummary text',
      structuredSummary: const StudyCompanionSummary(
        title: 'ML Notes',
        overview: 'Summary text',
        introduction: 'Intro text',
        importantConcepts: [
          StudyConcept(title: 'Classification', explanation: 'Predicts discrete labels.'),
        ],
        keyPoints: ['Training requires labelled samples.'],
        definitions: [
          StudyDefinition(
            term: 'Label',
            definition: 'Target output associated with an example.',
          ),
        ],
        examples: ['Spam email classification'],
        formulasOrTerms: ['Loss = -sum(y log p)'],
        revisionNotes: ['Check train/test split carefully.'],
      ),
      topics: const [topic],
      createdAt: DateTime.utc(2026, 12, 28),
      updatedAt: DateTime.utc(2026, 12, 28),
    );

    final roundTrip = StudyNote.fromJson(companionNote.toJson());
    expect(roundTrip.hasCompanionData, isTrue);
    expect(roundTrip.structuredSummary?.importantConcepts.first.title, 'Classification');
    expect(roundTrip.topics.first.searchQuery, topic.searchQuery);
  });

  testWidgets('AiStudyCompanionScreen generates, displays structured summary & topics, launches YouTube search, and persists across reopen', (
    WidgetTester tester,
  ) async {
    final launchedUris = <Uri>[];
    final completer = Completer<StudyCompanionResponseData>();

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: AiStudyCompanionScreen(
          documentId: 'doc_ml_1',
          filePath: '/tmp/ml.pdf',
          fileName: 'Machine_Learning.pdf',
          generateCompanion: ({required String filePath}) => completer.future,
          uriLauncher: (uri) async {
            launchedUris.add(uri);
            return true;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Generate Study Companion'), findsOneWidget);

    await tester.tap(find.text('Generate Study Companion'));
    await tester.pump();
    expect(find.text('AI is analyzing your PDF content...'), findsOneWidget);

    completer.complete(
      const StudyCompanionResponseData(
        documentName: 'Machine_Learning.pdf',
        summary: StudyCompanionSummary(
          title: 'Introduction to Machine Learning',
          overview: 'Explains how algorithms learn patterns from data.',
          introduction: 'Core foundations of predictive modeling.',
          importantConcepts: [
            StudyConcept(
              title: 'Supervised Learning',
              explanation: 'Models learn a mapping from inputs to known labels.',
            ),
          ],
          keyPoints: ['Always separate training and test sets.'],
          definitions: [
            StudyDefinition(
              term: 'Overfitting',
              definition: 'Model memorizes noise instead of generalizing.',
            ),
          ],
          examples: ['House price prediction'],
          formulasOrTerms: ['y = mx + b'],
          revisionNotes: ['Review bias-variance tradeoff before exams.'],
          markdown: '## Document Overview\nExplains how algorithms learn patterns from data.',
        ),
        topics: [
          StudyTopic(
            name: 'Supervised Learning',
            description: 'Understand regression and classification models.',
            searchQuery: 'supervised learning explained for beginners',
            level: 'Beginner',
          ),
          StudyTopic(
            name: 'Bias Variance Tradeoff',
            description: 'Balance underfitting and overfitting.',
            searchQuery: 'bias variance tradeoff machine learning',
            level: 'Intermediate',
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Understand'), findsOneWidget);
    expect(find.text('Document Overview'), findsOneWidget);
    expect(find.text('Explains how algorithms learn patterns from data.'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Watch & Learn'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    expect(find.text('Watch & Learn'), findsOneWidget);
    expect(find.text('Beginner'), findsOneWidget);

    await tester.ensureVisible(find.text('Watch Video on YouTube').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Watch Video on YouTube').first);
    await tester.pumpAndSettle();

    expect(launchedUris.length, 1);
    expect(
      launchedUris.first.toString(),
      'https://www.youtube.com/results?search_query=supervised+learning+explained+for+beginners',
    );

    // Reopen fresh screen instance and verify persisted summary & topics load without regenerating
    var calledAgain = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: AiStudyCompanionScreen(
          key: const ValueKey('reopened_companion'),
          documentId: 'doc_ml_1',
          filePath: '/tmp/ml.pdf',
          fileName: 'Machine_Learning.pdf',
          generateCompanion: ({required String filePath}) async {
            calledAgain = true;
            throw Exception('Should not regenerate when already persisted');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(calledAgain, isFalse);
    expect(find.text('Introduction to Machine Learning'), findsOneWidget);
  });

  testWidgets('AiStudyCompanionScreen handles errors, retry, launch failure fallback, and document deletion', (
    WidgetTester tester,
  ) async {
    var shouldFail = true;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: AiStudyCompanionScreen(
          documentId: 'doc_retry_1',
          filePath: '/tmp/net.pdf',
          fileName: 'Networks.pdf',
          generateCompanion: ({required String filePath}) async {
            if (shouldFail) {
              shouldFail = false;
              throw Exception('Backend unavailable');
            }
            return const StudyCompanionResponseData(
              documentName: 'Networks.pdf',
              summary: StudyCompanionSummary(
                title: 'TCP/IP Basics',
                overview: 'Explains packet routing and reliable delivery.',
                introduction: 'Intro to networking.',
              ),
              topics: [
                StudyTopic(
                  name: 'TCP Three-Way Handshake',
                  description: 'SYN, SYN-ACK, ACK sequence.',
                  searchQuery: 'tcp three way handshake explained',
                  level: 'Beginner',
                ),
              ],
            );
          },
          uriLauncher: (_) async => false,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Generate Study Companion'));
    await tester.pumpAndSettle();

    expect(find.text('Could Not Generate Study Companion'), findsOneWidget);
    expect(find.text('Backend unavailable'), findsOneWidget);

    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(find.text('TCP/IP Basics'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Watch Video on YouTube'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('Watch Video on YouTube'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Watch Video on YouTube'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('No YouTube app or browser available'),
      findsOneWidget,
    );

    // Deleting the document cleans up companion note while keeping bookmarks on other docs
    await DocumentStorageService.toggleBookmark(
      documentId: 'doc_other',
      pageNumber: 3,
    );
    await DocumentStorageService.deleteDocument('doc_retry_1');

    expect(
      await StudyNotesStorageService.getNoteForDocument('doc_retry_1'),
      isNull,
    );
    expect(await DocumentStorageService.getBookmarks('doc_other'), [3]);
  });

  testWidgets('StudyTopic preserves pageNumbers and renders topic page jump pills', (
    WidgetTester tester,
  ) async {
    const topicWithPages = StudyTopic(
      name: 'Virtual Memory TLB',
      description: 'Translation lookaside buffer lookup.',
      searchQuery: 'tlb virtual memory',
      level: 'Intermediate',
      pageNumbers: [2, 5],
    );
    final decoded = StudyTopic.fromJson(topicWithPages.toJson());
    expect(decoded.pageNumbers, [2, 5]);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: AiStudyCompanionScreen(
          documentId: 'doc_p4_ui',
          filePath: '/tmp/p4.pdf',
          fileName: 'OS_Textbook.pdf',
          generateCompanion: ({required String filePath}) async {
            return const StudyCompanionResponseData(
              documentName: 'OS_Textbook.pdf',
              summary: StudyCompanionSummary(
                title: 'OS Guide',
                overview: 'Covers memory management.',
                introduction: 'Virtual memory overview.',
              ),
              topics: [topicWithPages],
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Generate Study Companion'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Page 2'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    expect(find.text('Page 2'), findsOneWidget);
    expect(find.text('Page 5'), findsOneWidget);
  });

  testWidgets(
      'AiStudyCompanionScreen section tabs scroll cleanly to Video Topics even when Section A is long, return to Summary, support repeated taps, and preserve YouTube launch across screen sizes',
      (WidgetTester tester) async {
    final errors = <FlutterErrorDetails>[];
    final previousOnError = FlutterError.onError;
    FlutterError.onError = (details) {
      errors.add(details);
    };
    addTearDown(() {
      FlutterError.onError = previousOnError;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    for (final viewport in const [Size(360, 640), Size(412, 915)]) {
      tester.view.physicalSize = viewport;
      tester.view.devicePixelRatio = 1.0;

      final launchedUris = <Uri>[];
      final docId = 'doc_scroll_${viewport.width.toInt()}';
      await StudyNotesStorageService.saveNote(
        StudyNote(
          id: 'note_$docId',
          documentId: docId,
          title: 'Deep Learning Architecture Guide',
          contentMarkdown: '## Overview\nComprehensive study notes.',
          structuredSummary: StudyCompanionSummary(
            title: 'Deep Learning Architecture Guide',
            overview: List.filled(8, 'Transformers use self-attention to model long-range sequence dependencies.').join(' '),
            introduction: List.filled(8, 'Convolutional and recurrent architectures preceded modern attention blocks.').join(' '),
            importantConcepts: List.generate(
              6,
              (i) => StudyConcept(
                title: 'Concept ${i + 1}',
                explanation: List.filled(4, 'Detailed explanation for concept ${i + 1}.').join(' '),
              ),
            ),
            keyPoints: List.generate(8, (i) => 'Key takeaway number ${i + 1} with extended details.'),
            definitions: List.generate(
              5,
              (i) => StudyDefinition(
                term: 'Term ${i + 1}',
                definition: 'Formal definition explaining term ${i + 1} in depth.',
              ),
            ),
            examples: const ['Example 1: Machine translation', 'Example 2: Image captioning'],
            formulasOrTerms: const ['Attention(Q,K,V) = softmax(QK^T / sqrt(d_k))V'],
            revisionNotes: const ['Verify scaling factor sqrt(d_k) before softmax.'],
          ),
          topics: const [
            StudyTopic(
              name: 'Self-Attention Explained',
              description: 'Visual intuition behind queries, keys, and values.',
              searchQuery: 'transformer self attention explained visually',
              level: 'Intermediate',
            ),
            StudyTopic(
              name: 'Positional Encoding',
              description: 'How sequence order enters transformer inputs.',
              searchQuery: 'positional encoding transformers tutorial',
              level: 'Beginner',
            ),
          ],
          createdAt: DateTime.utc(2027, 1, 2),
          updatedAt: DateTime.utc(2027, 1, 2),
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: MediaQuery(
            data: MediaQueryData(size: viewport),
            child: AiStudyCompanionScreen(
              key: ValueKey('companion_${viewport.width.toInt()}'),
              documentId: docId,
              filePath: '/tmp/dl.pdf',
              fileName: 'Deep_Learning.pdf',
              uriLauncher: (uri) async {
                launchedUris.add(uri);
                return true;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Initially Summary section is at top and Watch & Learn is off-screen below.
      final initialSectionBTop = tester.getRect(find.text('Watch & Learn')).top;
      expect(initialSectionBTop, greaterThan(viewport.height));

      // Tap Video Topics -> smoothly scrolls Section B & video cards into view.
      await tester.tap(find.text('Video Topics (2)'));
      await tester.pumpAndSettle();

      final pillBottom = tester.getRect(find.text('Video Topics (2)')).bottom;
      final afterScrollBTop = tester.getRect(find.text('Watch & Learn')).top;
      expect(afterScrollBTop, greaterThanOrEqualTo(pillBottom - 4));
      expect(afterScrollBTop, lessThan(viewport.height));
      expect(find.text('Self-Attention Explained'), findsOneWidget);

      // Clickable YouTube video link still works after jumping to Section B.
      await tester.ensureVisible(find.text('Watch Video on YouTube').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Watch Video on YouTube').first);
      await tester.pumpAndSettle();
      expect(launchedUris.length, 1);

      // Tap Summary -> smoothly returns back to Summary section at top.
      await tester.tap(find.text('Summary'));
      await tester.pumpAndSettle();
      final returnedATop = tester.getRect(find.text('Understand')).top;
      expect(returnedATop, lessThan(viewport.height));
      expect(returnedATop, greaterThanOrEqualTo(pillBottom - 4));

      // Repeated taps work reliably with zero errors.
      await tester.tap(find.text('Video Topics (2)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Video Topics (2)'));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.text('Watch & Learn')).top, lessThan(viewport.height));

      await tester.tap(find.text('Summary'));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.text('Understand')).top, lessThan(viewport.height));

      expect(errors, isEmpty);
      expect(tester.takeException(), isNull);
    }
  });
}
