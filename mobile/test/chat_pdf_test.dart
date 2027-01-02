import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile/core/app_theme.dart';
import 'package:mobile/core/constants/api_constants.dart';
import 'package:mobile/models/chat_message.dart';
import 'package:mobile/screens/chat_pdf/chat_pdf_screen.dart';
import 'package:mobile/screens/pdf_preview/pdf_preview_screen.dart';
import 'package:mobile/services/ai_chat_service.dart';
import 'package:mobile/services/chat_storage_service.dart';
import 'package:mobile/services/document_storage_service.dart';
import 'package:mobile/widgets/lm_components.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('ChatMessage serializes and deserializes cleanly', () {
    final now = DateTime.utc(2026, 12, 23, 12, 0);
    final msg = ChatMessage(
      id: 'm1',
      documentId: 'doc_1',
      role: 'assistant',
      text: 'Deadlock occurs when processes wait cyclically.',
      createdAt: now,
    );

    final decoded = ChatMessage.fromJson(msg.toJson());
    expect(decoded.id, 'm1');
    expect(decoded.documentId, 'doc_1');
    expect(decoded.isUser, isFalse);
    expect(decoded.text, msg.text);
  });

  test('ChatStorageService persists and clears messages on document delete', () async {
    await ChatStorageService.saveMessages('doc_55', [
      ChatMessage(
        id: 'u1',
        documentId: 'doc_55',
        role: 'user',
        text: 'What is paging?',
        createdAt: DateTime.utc(2026, 12, 23),
      ),
    ]);

    final loaded = await ChatStorageService.getMessages('doc_55');
    expect(loaded.length, 1);
    expect(loaded.first.text, 'What is paging?');

    await DocumentStorageService.deleteDocument('doc_55');
    final afterDelete = await ChatStorageService.getMessages('doc_55');
    expect(afterDelete, isEmpty);
  });

  testWidgets('ChatPdfScreen sends question, persists reply, and handles retry', (
    WidgetTester tester,
  ) async {
    var failNext = true;

    Future<String> mockAsk({
      required String filePath,
      required String question,
      List<ChatMessage> history = const [],
    }) async {
      if (failNext) {
        failNext = false;
        throw Exception('Temporary network error');
      }
      return 'Answer to: $question (history=${history.length})';
    }

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: ChatPdfScreen(
          documentId: 'doc_chat',
          filePath: '/tmp/test.pdf',
          fileName: 'OS_Notes.pdf',
          askQuestion: mockAsk,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Ask Anything About This PDF'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'What is a thread?');
    await tester.pump();
    await tester.tap(find.byTooltip('Send Question'));
    await tester.pumpAndSettle();

    expect(find.text('Temporary network error'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(
      find.text('Answer to: What is a thread? (history=0)'),
      findsOneWidget,
    );

    // Reopen screen and confirm persisted conversation
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: ChatPdfScreen(
          documentId: 'doc_chat',
          filePath: '/tmp/test.pdf',
          fileName: 'OS_Notes.pdf',
          askQuestion: mockAsk,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('What is a thread?'), findsOneWidget);
    expect(
      find.text('Answer to: What is a thread? (history=0)'),
      findsOneWidget,
    );
  });

  testWidgets(
      'ChatPdfScreen composer state, keyboard submit, copy feedback, quick prompts, and reduced motion',
      (WidgetTester tester) async {
    String? copiedText;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (MethodCall call) async {
        if (call.method == 'Clipboard.setData') {
          copiedText = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    Future<String> mockAsk({
      required String filePath,
      required String question,
      List<ChatMessage> history = const [],
    }) async {
      return 'Reply: $question';
    }

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: ChatPdfScreen(
            documentId: 'doc_ux',
            filePath: '/tmp/ux.pdf',
            fileName: 'UX_Notes.pdf',
            askQuestion: mockAsk,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final switcher = tester.widget<AnimatedSwitcher>(
      find.byType(AnimatedSwitcher),
    );
    expect(switcher.duration, Duration.zero);

    final sendButtonFinder = find.widgetWithIcon(IconButton, Icons.send_rounded);
    expect(
      tester.widget<IconButton>(sendButtonFinder).onPressed,
      isNull,
    );

    await tester.enterText(find.byType(TextField), 'Define semaphore');
    await tester.pump();
    expect(
      tester.widget<IconButton>(sendButtonFinder).onPressed,
      isNotNull,
    );

    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pumpAndSettle();

    expect(find.text('Reply: Define semaphore'), findsOneWidget);

    final copyFinder = find.byTooltip('Copy Answer');
    final copySize = tester.getSize(copyFinder);
    expect(copySize.width, greaterThanOrEqualTo(48));
    expect(copySize.height, greaterThanOrEqualTo(48));

    await tester.tap(copyFinder);
    await tester.pump();

    expect(copiedText, 'Reply: Define semaphore');
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);

    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await tester.tap(
      find.widgetWithIcon(IconButton, Icons.auto_awesome_outlined),
    );
    await tester.pumpAndSettle();

    expect(find.text('Suggested Questions'), findsOneWidget);
    await tester.tap(find.text('What are the most important exam topics here?'));
    await tester.pumpAndSettle();

    expect(
      find.text('Reply: What are the most important exam topics here?'),
      findsOneWidget,
    );
  });

  test('RagSourceReference and legacy ChatMessage backward-compatibility', () {
    final legacyJson = {
      'id': 'legacy_1',
      'documentId': 'doc_old',
      'role': 'assistant',
      'text': 'Old summary reply',
      'createdAt': '2026-12-20T10:00:00.000Z',
    };
    final legacy = ChatMessage.fromJson(legacyJson);
    expect(legacy.grounded, isTrue);
    expect(legacy.sources, isEmpty);

    final withSources = ChatMessage(
      id: 'rag_1',
      documentId: 'doc_new',
      role: 'assistant',
      text: 'Answer from pages',
      grounded: true,
      sources: const [
        RagSourceReference(
          documentId: 'doc_new',
          pageNumber: 2,
          chunkIndex: 1,
          excerpt: 'Paging excerpt',
          similarity: 0.81,
        ),
        RagSourceReference(
          documentId: 'doc_new',
          pageNumber: 4,
          pageEnd: 5,
          chunkIndex: 3,
          excerpt: 'Merged excerpt',
          similarity: 0.76,
        ),
      ],
      createdAt: DateTime.utc(2026, 12, 31),
    );
    final decoded = ChatMessage.fromJson(withSources.toJson());
    expect(decoded.sources.length, 2);
    expect(decoded.sources[0].pageLabel, 'Page 2');
    expect(decoded.sources[1].pageLabel, 'Pages 4-5');
  });

  test('AiChatService auto-indexes on 404 and queues/flushes failed deletes', () async {
    final tempFile = File('${Directory.systemTemp.path}/rag_svc_test.pdf');
    await tempFile.writeAsBytes(utf8.encode('%PDF-1.4\n'));
    addTearDown(() async {
      if (await tempFile.exists()) await tempFile.delete();
    });

    var askAttempts = 0;
    var indexedCalled = false;
    var allowDelete = false;

    final mockClient = MockClient((request) async {
      if (request.method == 'POST' && request.url.path == '/rag/ask') {
        askAttempts++;
        if (askAttempts == 1) {
          return http.Response(
            jsonEncode({'detail': 'Document not indexed yet'}),
            404,
          );
        }
        return http.Response(
          jsonEncode({
            'success': true,
            'document_id': 'doc_api',
            'answer': 'Page 2 discusses TLBs.',
            'grounded': true,
            'sources': [
              {
                'document_id': 'doc_api',
                'page_number': 2,
                'chunk_index': 0,
                'excerpt': 'Translation Lookaside Buffer',
                'similarity': 0.84,
              }
            ],
          }),
          200,
        );
      }

      if (request.method == 'POST' &&
          request.url.path == '/rag/documents/index') {
        indexedCalled = true;
        return http.Response(
          jsonEncode({
            'success': true,
            'document_id': 'doc_api',
            'status': 'indexed',
            'already_indexed': false,
            'total_pages': 3,
            'chunk_count': 4,
          }),
          200,
        );
      }

      if (request.method == 'DELETE' &&
          request.url.path == '/rag/documents/doc_api') {
        if (!allowDelete) {
          return http.Response(jsonEncode({'detail': 'DB down'}), 503);
        }
        return http.Response(
          jsonEncode({'success': true, 'document_id': 'doc_api', 'deleted_chunks': 4}),
          200,
        );
      }

      return http.Response('Not found', 404);
    });

    final result = await AiChatService.askWithRag(
      documentId: 'doc_api',
      filePath: tempFile.path,
      question: 'What is a TLB?',
      client: mockClient,
    );

    expect(indexedCalled, isTrue);
    expect(askAttempts, 2);
    expect(result.grounded, isTrue);
    expect(result.sources.single.pageNumber, 2);

    // Failed delete queues recovery instead of claiming clean backend sync.
    final deletedNow = await AiChatService.deleteIndexedDocument(
      'doc_api',
      client: mockClient,
    );
    expect(deletedNow, isFalse);
    expect(await AiChatService.getPendingDeletions(), ['doc_api']);

    // Once backend recovers, flushPendingDeletions clears the queue.
    allowDelete = true;
    await AiChatService.flushPendingDeletions(client: mockClient);
    expect(await AiChatService.getPendingDeletions(), isEmpty);
  });

  testWidgets(
      'ChatPdfScreen shows indexing failure retry, grounded citations navigation, ungrounded state, and isolates docs',
      (WidgetTester tester) async {
    var shouldFailIndex = true;
    int? jumpedPage;

    Future<RagIndexStatus> mockStatus(String docId) async {
      return RagIndexStatus(documentId: docId, indexed: false);
    }

    Future<RagIndexResult> mockIndex({
      required String documentId,
      required String filePath,
      bool forceReindex = false,
    }) async {
      if (shouldFailIndex) {
        shouldFailIndex = false;
        throw Exception('Embedding quota temporarily exceeded');
      }
      return RagIndexResult(
        documentId: documentId,
        status: 'indexed',
        alreadyIndexed: false,
        totalPages: 5,
        chunkCount: 6,
      );
    }

    Future<RagAnswerResult> mockAskRag({
      required String documentId,
      required String filePath,
      required String question,
      List<ChatMessage> history = const [],
    }) async {
      if (question.contains('cake')) {
        return const RagAnswerResult(
          answer: 'Your uploaded PDF does not appear to cover chocolate cake.',
          grounded: false,
        );
      }
      return RagAnswerResult(
        answer: 'CPU scheduling runs on Page 2.',
        grounded: true,
        sources: [
          RagSourceReference(
            documentId: documentId,
            pageNumber: 2,
            chunkIndex: 0,
            excerpt: 'Round Robin scheduling',
            similarity: 0.78,
          ),
          RagSourceReference(
            documentId: documentId,
            pageNumber: 4,
            pageEnd: 5,
            chunkIndex: 2,
            excerpt: 'Priority queues',
            similarity: 0.72,
          ),
        ],
      );
    }

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: ChatPdfScreen(
          documentId: 'doc_a',
          filePath: '/tmp/a.pdf',
          fileName: 'DocA.pdf',
          checkIndexStatus: mockStatus,
          indexDocument: mockIndex,
          askRag: mockAskRag,
          onJumpToPage: (p) => jumpedPage = p,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Initial index failed -> Retry Index recovers cleanly.
    expect(find.text('Embedding quota temporarily exceeded'), findsOneWidget);
    await tester.tap(find.text('Retry Index'));
    await tester.pumpAndSettle();
    expect(find.text('Indexed · 6 chunks ready'), findsOneWidget);

    // Ask relevant question -> grounded reply + interactive citations.
    await tester.enterText(find.byType(TextField), 'Explain CPU scheduling');
    await tester.pump();
    await tester.tap(find.byTooltip('Send Question'));
    await tester.pumpAndSettle();

    expect(find.text('CPU scheduling runs on Page 2.'), findsOneWidget);
    expect(find.text('Page 2'), findsOneWidget);
    expect(find.text('Pages 4-5'), findsOneWidget);

    // Ask unrelated question -> ungrounded badge with no fake sources.
    await tester.enterText(find.byType(TextField), 'How to bake chocolate cake?');
    await tester.pump();
    await tester.tap(find.byTooltip('Send Question'));
    await tester.pumpAndSettle();

    expect(find.text('LearnMate AI · Not in PDF'), findsOneWidget);

    // Switch to another document -> isolated empty chat for doc_b.
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: ChatPdfScreen(
          documentId: 'doc_b',
          filePath: '/tmp/b.pdf',
          fileName: 'DocB.pdf',
          checkIndexStatus: (id) async => RagIndexStatus(
            documentId: id,
            indexed: true,
            totalPages: 3,
            chunkCount: 4,
            compatible: true,
          ),
          indexDocument: mockIndex,
          askRag: mockAskRag,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Indexed (cached) · 4 chunks ready'), findsOneWidget);
    expect(find.text('CPU scheduling runs on Page 2.'), findsNothing);

    // Tapping a citation invokes onJumpToPage with 1-based page number.
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: Navigator(
          onGenerateRoute: (_) => MaterialPageRoute(
            builder: (_) => ChatPdfScreen(
              documentId: 'doc_a',
              filePath: '/tmp/a.pdf',
              fileName: 'DocA.pdf',
              checkIndexStatus: (id) async => RagIndexStatus(
                documentId: id,
                indexed: true,
                totalPages: 5,
                chunkCount: 6,
                compatible: true,
              ),
              indexDocument: mockIndex,
              askRag: mockAskRag,
              onJumpToPage: (p) => jumpedPage = p,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Page 2'));
    await tester.pumpAndSettle();
    expect(jumpedPage, 2);
  });

  testWidgets('PdfPreviewScreen honors initialPage and clamps out-of-range page safely',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: const PdfPreviewScreen(
          filePath: '/tmp/sample.pdf',
          fileName: 'Sample.pdf',
          documentId: 'doc_preview',
          initialPage: 99,
          initialTotalPagesOverride: 5,
          viewerOverride: Center(child: Text('Mock PDF Body')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Page 5 of 5'), findsOneWidget);
  });

  test('AiChatService formats SocketException and ClientException into friendly message', () async {
    final socketClient = MockClient(
      (_) async => throw const SocketException('Connection refused', port: 8000),
    );
    await expectLater(
      () => AiChatService.getDocumentStatus('doc_down', client: socketClient),
      throwsA(
        predicate(
          (e) =>
              e.toString().contains('Cannot reach the LearnMate AI server') &&
              !e.toString().contains('errno'),
        ),
      ),
    );

    final clientErr = ApiConstants.connectionException(
      http.ClientException('Connection refused'),
    );
    expect(
      clientErr.toString(),
      contains('Cannot reach the LearnMate AI server'),
    );
  });

  testWidgets('LmMarkdownText formats headings, bold, and bullets without raw markdown syntax',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: const Scaffold(
          body: LmMarkdownText(
            data: '### **1. Core Concept**\n* **Definition:** Finding new uses.\n---',
          ),
        ),
      ),
    );

    expect(find.text('1. Core Concept'), findsOneWidget);
    expect(find.text('Definition: Finding new uses.'), findsOneWidget);
    expect(find.textContaining('###'), findsNothing);
    expect(find.textContaining('**'), findsNothing);
    expect(find.byType(Divider), findsOneWidget);
  });

  testWidgets(
      'ChatPdfScreen loading thinking bubble wraps cleanly without RenderFlex overflow or overlapping composer across screen sizes',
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

    for (final testCase in const [
      (size: Size(320, 568), scale: 1.0),
      (size: Size(360, 780), scale: 1.5),
      (size: Size(412, 915), scale: 1.0),
    ]) {
      tester.view.physicalSize = testCase.size;
      tester.view.devicePixelRatio = 1.0;

      final responseCompleter = Completer<RagAnswerResult>();

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: MediaQuery(
            data: MediaQueryData(
              size: testCase.size,
              textScaler: TextScaler.linear(testCase.scale),
            ),
            child: ChatPdfScreen(
              documentId: 'doc_overflow_${testCase.size.width.toInt()}',
              filePath: '/tmp/overflow.pdf',
              fileName: 'Overflow_Test.pdf',
              checkIndexStatus: (id) async => RagIndexStatus(
                documentId: id,
                indexed: true,
                totalPages: 4,
                chunkCount: 8,
                compatible: true,
              ),
              askRag: ({
                required String documentId,
                required String filePath,
                required String question,
                List<ChatMessage> history = const [],
              }) =>
                  responseCompleter.future,
            ),
          ),
        ),
      );

      // Let async history/index check finish.
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'Summarize section 1');
      await tester.pump();
      await tester.tap(find.byTooltip('Send Question'));

      // Advance frames while responseCompleter is still pending so loading state renders.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final thinkingFinder =
          find.text('Searching PDF & generating grounded answer...');
      expect(thinkingFinder, findsOneWidget);
      expect(errors, isEmpty);
      expect(tester.takeException(), isNull);

      final thinkingRect = tester.getRect(thinkingFinder);
      final composerRect = tester.getRect(find.byType(TextField));
      expect(
        thinkingRect.bottom,
        lessThanOrEqualTo(composerRect.top),
        reason: 'Loading indicator must stay above the message composer.',
      );
      expect(
        thinkingRect.right,
        lessThanOrEqualTo(testCase.size.width),
        reason: 'Loading indicator must stay within screen bounds.',
      );

      responseCompleter.complete(
        const RagAnswerResult(answer: 'Done!', grounded: true),
      );
      await tester.pumpAndSettle();
      expect(thinkingFinder, findsNothing);
      expect(find.text('Done!'), findsOneWidget);
    }
  });
}
