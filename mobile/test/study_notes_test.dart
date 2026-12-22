import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/models/study_note.dart';
import 'package:mobile/screens/study_notes/study_notes_screen.dart';
import 'package:mobile/services/document_storage_service.dart';
import 'package:mobile/services/study_notes_storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('StudyNote serializes and deserializes cleanly', () {
    final now = DateTime.utc(2026, 12, 22, 10, 0);
    final note = StudyNote(
      id: 'note_1',
      documentId: 'doc_1',
      title: 'OS Unit 1.pdf',
      contentMarkdown: '## Overview\n- Processes and threads',
      createdAt: now,
      updatedAt: now,
    );

    final decoded = StudyNote.fromJson(note.toJson());
    expect(decoded.id, 'note_1');
    expect(decoded.documentId, 'doc_1');
    expect(decoded.title, 'OS Unit 1.pdf');
    expect(decoded.contentMarkdown, note.contentMarkdown);
    expect(decoded.createdAt, now);
    expect(decoded.updatedAt, now);
  });

  test('StudyNotesStorageService saves, retrieves, and deletes notes', () async {
    final note = StudyNote(
      id: 'note_doc_42',
      documentId: 'doc_42',
      title: 'Algorithms.pdf',
      contentMarkdown: '## Sorting\n- Merge Sort O(n log n)',
      createdAt: DateTime.utc(2026, 12, 22),
      updatedAt: DateTime.utc(2026, 12, 22),
    );

    await StudyNotesStorageService.saveNote(note);
    final loaded = await StudyNotesStorageService.getNoteForDocument('doc_42');
    expect(loaded, isNotNull);
    expect(loaded!.contentMarkdown, note.contentMarkdown);

    await DocumentStorageService.deleteDocument('doc_42');
    final afterDelete =
        await StudyNotesStorageService.getNoteForDocument('doc_42');
    expect(afterDelete, isNull);
  });

  testWidgets('StudyNotesScreen generates, persists, reopens, regenerates, and copies', (
    WidgetTester tester,
  ) async {
    var callCount = 0;
    Future<String> mockGenerator({required String filePath}) async {
      callCount++;
      if (callCount == 1) {
        return '## Chapter Overview\n- First generated summary\n\n## Key Points\n- Point A';
      }
      return '## Chapter Overview\n- Regenerated summary v2';
    }

    String? copiedText;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copiedText = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );

    await tester.pumpWidget(
      MaterialApp(
        home: StudyNotesScreen(
          documentId: 'doc_100',
          filePath: '/tmp/sample.pdf',
          fileName: 'Sample.pdf',
          generateNotes: mockGenerator,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Empty state shown initially
    expect(find.text('No Study Notes Yet'), findsOneWidget);
    await tester.tap(find.text('Generate Study Notes'));
    await tester.pumpAndSettle();

    // Generated structured sections displayed
    expect(find.text('Chapter Overview'), findsOneWidget);
    expect(find.text('First generated summary'), findsOneWidget);

    // Copy works
    await tester.tap(find.byTooltip('Copy Notes'));
    await tester.pumpAndSettle();
    expect(copiedText, contains('First generated summary'));

    // Regenerate updates content
    await tester.tap(find.byTooltip('Regenerate Notes'));
    await tester.pumpAndSettle();
    expect(find.text('Regenerated summary v2'), findsOneWidget);

    // Reopening screen loads persisted note without calling generator again
    await tester.pumpWidget(
      MaterialApp(
        home: StudyNotesScreen(
          documentId: 'doc_100',
          filePath: '/tmp/sample.pdf',
          fileName: 'Sample.pdf',
          generateNotes: mockGenerator,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(callCount, 2);
    expect(find.text('Regenerated summary v2'), findsOneWidget);
  });

  testWidgets('StudyNotesScreen shows error state and retries on failure', (
    WidgetTester tester,
  ) async {
    var shouldFail = true;
    Future<String> flakyGenerator({required String filePath}) async {
      if (shouldFail) {
        throw Exception('Backend unreachable');
      }
      return '## Summary\n- Recovered notes';
    }

    await tester.pumpWidget(
      MaterialApp(
        home: StudyNotesScreen(
          documentId: 'doc_err',
          filePath: '/tmp/err.pdf',
          fileName: 'Err.pdf',
          generateNotes: flakyGenerator,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Generate Study Notes'));
    await tester.pumpAndSettle();

    expect(find.text('Could Not Generate Study Notes'), findsOneWidget);
    expect(find.text('Backend unreachable'), findsOneWidget);

    shouldFail = false;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(find.text('Recovered notes'), findsOneWidget);
  });
}
