import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/app_theme.dart';
import 'package:mobile/models/chat_message.dart';
import 'package:mobile/screens/chat_pdf/chat_pdf_screen.dart';
import 'package:mobile/services/chat_storage_service.dart';
import 'package:mobile/services/document_storage_service.dart';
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
}
