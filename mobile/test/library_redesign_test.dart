import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/app_theme.dart';
import 'package:mobile/screens/ai_study_companion/ai_study_companion_screen.dart';
import 'package:mobile/screens/library/library_screen.dart';
import 'package:mobile/services/document_storage_service.dart';
import 'package:mobile/services/pdf_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('LibraryScreen imports PDFs, filters by search, and confirms before delete', (
    WidgetTester tester,
  ) async {
    final tempDir = Directory.systemTemp.createTempSync('lm_lib_test_');
    try {
      final srcPdf1 = File('${tempDir.path}/src_os.pdf')
        ..writeAsBytesSync(List.filled(2048, 1));
      final srcPdf2 = File('${tempDir.path}/src_dbms.pdf')
        ..writeAsBytesSync(List.filled(1024, 2));

      var idCounter = 0;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: LibraryScreen(
            pickPdfs: () async => [
              PickedPdfFile(
                name: 'Operating_Systems.pdf',
                path: srcPdf1.path,
              ),
              PickedPdfFile(
                name: 'DBMS_Notes.pdf',
                path: srcPdf2.path,
              ),
            ],
            savePdf: ({
              required String sourcePath,
              required String originalName,
            }) async {
              idCounter++;
              final doc = SavedDocument(
                id: 'doc_$idCounter',
                name: originalName,
                path: sourcePath,
                size: File(sourcePath).lengthSync(),
              );
              final prefs = await SharedPreferences.getInstance();
              final docs = prefs.getStringList('saved_documents') ?? [];
              docs.add(jsonEncode(doc.toJson()));
              await prefs.setStringList('saved_documents', docs);
              return doc;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('No Documents Yet'), findsOneWidget);

      await tester.tap(find.text('Upload PDF'));
      await tester.pumpAndSettle();

      expect(find.text('2 Documents'), findsOneWidget);
      expect(find.text('Operating_Systems.pdf'), findsOneWidget);
      expect(find.text('DBMS_Notes.pdf'), findsOneWidget);

      // Filter search
      await tester.enterText(find.byType(TextField), 'DBMS');
      await tester.pumpAndSettle();
      expect(find.text('DBMS_Notes.pdf'), findsOneWidget);
      expect(find.text('Operating_Systems.pdf'), findsNothing);

      // Clear search
      await tester.tap(find.byTooltip('Clear Search'));
      await tester.pumpAndSettle();
      expect(find.text('Operating_Systems.pdf'), findsOneWidget);

      // Open actions sheet via accessible More actions button & test Cancel on Delete
      await tester.tap(find.byTooltip('More actions for DBMS_Notes.pdf'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete PDF'));
      await tester.pumpAndSettle();

      expect(find.text('Delete "DBMS_Notes.pdf"?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('DBMS_Notes.pdf'), findsOneWidget);

      // Confirm Delete
      await tester.tap(find.byTooltip('More actions for DBMS_Notes.pdf'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete PDF'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();

      expect(find.text('DBMS_Notes.pdf'), findsNothing);
      expect(find.text('1 Document'), findsOneWidget);
    } finally {
      tempDir.deleteSync(recursive: true);
    }
  });

  testWidgets('LibraryScreen supports long-press, keyboard activation, and reduced motion', (
    WidgetTester tester,
  ) async {
    final tempDir = Directory.systemTemp.createTempSync('lm_lib_a11y_');
    try {
      final savedFile = File('${tempDir.path}/algo.pdf')
        ..writeAsBytesSync(List.filled(1024, 3));

      SharedPreferences.setMockInitialValues({
        'saved_documents': [
          jsonEncode({
            'id': 'doc_algo',
            'name': 'Algorithms.pdf',
            'path': savedFile.path,
            'size': 1024,
          }),
        ],
      });

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: LibraryScreen(pickPdfs: () async => []),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Reduced motion sets AnimatedScale duration to zero
      final scaleWidget = tester.widget<AnimatedScale>(
        find.byType(AnimatedScale).first,
      );
      expect(scaleWidget.duration, Duration.zero);

      // Long-press opens Document Actions sheet and navigates to AI Study Notes
      await tester.longPress(find.text('Algorithms.pdf'));
      await tester.pumpAndSettle();
      expect(find.text('Open PDF Reader'), findsOneWidget);

      await tester.tap(find.text('AI Study Notes'));
      await tester.pumpAndSettle();
      expect(find.byType(AiStudyCompanionScreen), findsOneWidget);

      // Navigate back and verify hardware keyboard focus activates More actions button
      Navigator.of(tester.element(find.byType(AiStudyCompanionScreen))).pop();
      await tester.pumpAndSettle();

      final moreButton = find.byTooltip('More actions for Algorithms.pdf');
      expect(moreButton, findsOneWidget);

      // Traverse focus with Tab until More actions button is focused, then press Enter
      for (var i = 0; i < 8; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final focusedCtx = FocusManager.instance.primaryFocus?.context;
        if (focusedCtx != null &&
            find
                .ancestor(
                  of: find.byElementPredicate((e) => e == focusedCtx),
                  matching: moreButton,
                )
                .evaluate()
                .isNotEmpty) {
          break;
        }
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Chat with PDF'), findsOneWidget);
    } finally {
      tempDir.deleteSync(recursive: true);
    }
  });
}
