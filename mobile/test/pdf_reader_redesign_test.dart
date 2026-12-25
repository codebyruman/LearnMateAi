import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/app_theme.dart';
import 'package:mobile/screens/pdf_preview/pdf_preview_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Widget buildTestableReader({bool disableAnimations = false}) {
    final child = MaterialApp(
      theme: AppTheme.darkTheme,
      home: const PdfPreviewScreen(
        filePath: '/tmp/sample.pdf',
        fileName: 'Operating_Systems.pdf',
        documentId: 'doc_reader_1',
        viewerOverride: Center(child: Text('PDF Canvas')),
        initialTotalPagesOverride: 10,
      ),
    );

    return disableAnimations
        ? MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: child,
          )
        : child;
  }

  testWidgets('PdfPreviewScreen morphs toolbar, jumps to page, and toggles focus mode', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(buildTestableReader());
    await tester.pumpAndSettle();

    expect(find.text('Page 1 of 10'), findsOneWidget);

    // Next page & bookmark persistence
    await tester.tap(find.byTooltip('Next Page'));
    await tester.pumpAndSettle();
    expect(find.text('Page 2 of 10'), findsOneWidget);

    await tester.tap(find.byTooltip('Bookmark this page'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Remove Bookmark'), findsOneWidget);

    // Let the bookmark snackbar auto-dismiss before tapping bottom toolbar
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    // Go-to-Page dialog
    await tester.tap(find.text('Page 2 of 10'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '7');
    await tester.tap(find.text('Go'));
    await tester.pumpAndSettle();
    expect(find.text('Page 7 of 10'), findsOneWidget);

    // Morph to Secondary Toolbar (Zoom & Bookmarks)
    await tester.tap(find.byTooltip('Zoom & Bookmarks'));
    await tester.pumpAndSettle();
    expect(find.text('100%'), findsOneWidget);

    await tester.tap(find.byTooltip('Zoom In'));
    await tester.pumpAndSettle();
    expect(find.text('120%'), findsOneWidget);

    await tester.tap(find.byTooltip('View Bookmarks'));
    await tester.pumpAndSettle();
    expect(find.text('My Bookmarks'), findsOneWidget);
    expect(find.text('Page 2'), findsOneWidget);

    await tester.tap(find.text('Page 2'));
    await tester.pumpAndSettle();
    expect(find.text('Page 2 of 10'), findsNothing); // secondary toolbar still active
    await tester.tap(find.byTooltip('Back to Page Controls'));
    await tester.pumpAndSettle();
    expect(find.text('Page 2 of 10'), findsOneWidget);

    // Focus Reading Mode toggle
    await tester.tap(find.byTooltip('Focus Reading Mode'));
    await tester.pumpAndSettle();
    expect(find.text('Page 2 of 10'), findsNothing);
    expect(find.byTooltip('Exit Focus Mode'), findsOneWidget);

    await tester.tap(find.byTooltip('Exit Focus Mode'));
    await tester.pumpAndSettle();
    expect(find.text('Page 2 of 10'), findsOneWidget);
  });

  testWidgets('PdfPreviewScreen supports hardware keyboard paging and reduced motion', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(buildTestableReader(disableAnimations: true));
    await tester.pumpAndSettle();

    final switcher = tester.widget<AnimatedSwitcher>(
      find.byType(AnimatedSwitcher),
    );
    expect(switcher.duration, Duration.zero);

    expect(find.text('Page 1 of 10'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(find.text('Page 2 of 10'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
    await tester.pumpAndSettle();
    expect(find.text('Page 1 of 10'), findsOneWidget);
  });
}
