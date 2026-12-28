import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/app_theme.dart';
import 'package:mobile/screens/ai_study_companion/ai_study_companion_screen.dart';
import 'package:mobile/screens/home/home_screen.dart';
import 'package:mobile/widgets/action_card.dart';
import 'package:mobile/widgets/main_navigation.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('HomeScreen picker sheet filters PDFs and opens tool on touch', (
    WidgetTester tester,
  ) async {
    final tempDir = Directory.systemTemp.createTempSync('lm_home_test_');
    try {
      final docs = <String>[];
      for (var i = 1; i <= 4; i++) {
        final file = File('${tempDir.path}/unit_$i.pdf');
        file.writeAsBytesSync(List.filled(1024 * i, i));
        docs.add(
          jsonEncode({
            'id': 'doc_$i',
            'name': i == 4 ? 'Operating_Systems_Unit_4.pdf' : 'Subject_$i.pdf',
            'path': file.path,
            'size': 1024 * i,
          }),
        );
      }

      SharedPreferences.setMockInitialValues({'saved_documents': docs});

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: const HomeScreen(),
        ),
      );
      await tester.pumpAndSettle();

      // Hero shows latest document name
      expect(
        find.text('Continue reading: Operating_Systems_Unit_4.pdf'),
        findsOneWidget,
      );

      // Tap Quick Action -> opens picker sheet with search field (> 3 PDFs)
      await tester.ensureVisible(find.text('Study Notes'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Study Notes'));
      await tester.pumpAndSettle();

      expect(find.text('Choose a PDF for Study Notes'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Operating');
      await tester.pumpAndSettle();

      expect(find.text('Operating_Systems_Unit_4.pdf'), findsOneWidget);
      expect(find.text('Subject_1.pdf'), findsNothing);

      await tester.tap(find.text('Operating_Systems_Unit_4.pdf'));
      await tester.pumpAndSettle();

      expect(find.byType(AiStudyCompanionScreen), findsOneWidget);
    } finally {
      tempDir.deleteSync(recursive: true);
    }
  });

  testWidgets('ActionCard supports hardware keyboard focus, activation, and semantics', (
    WidgetTester tester,
  ) async {
    var tapped = false;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: Scaffold(
          body: SizedBox(
            width: 180,
            height: 160,
            child: ActionCard(
              title: 'Study Notes',
              subtitle: 'Structured AI notes',
              icon: Icons.auto_awesome,
              color: AppTheme.primary,
              onTap: () => tapped = true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final semanticsHandle = tester.ensureSemantics();
    expect(
      tester.getSemantics(find.byType(ActionCard)),
      matchesSemantics(
        label: 'Study Notes. Structured AI notes',
        isButton: true,
        hasTapAction: true,
        hasFocusAction: true,
        isFocusable: true,
      ),
    );
    semanticsHandle.dispose();

    // Move focus via Tab and activate via Enter
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(tapped, isTrue);
  });

  testWidgets('HomeScreen and ActionCard honor MediaQuery.disableAnimations reduced motion', (
    WidgetTester tester,
  ) async {
    final tempDir = Directory.systemTemp.createTempSync('lm_rm_test_');
    try {
      final f1 = File('${tempDir.path}/a.pdf')..writeAsBytesSync([1, 2]);
      final f2 = File('${tempDir.path}/b.pdf')..writeAsBytesSync([3, 4]);
      SharedPreferences.setMockInitialValues({
        'saved_documents': [
          jsonEncode({'id': 'd1', 'name': 'A.pdf', 'path': f1.path, 'size': 2}),
          jsonEncode({'id': 'd2', 'name': 'B.pdf', 'path': f2.path, 'size': 2}),
        ],
      });

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const HomeScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final scales = tester.widgetList<AnimatedScale>(find.byType(AnimatedScale));
      expect(scales.isNotEmpty, isTrue);
      for (final s in scales) {
        expect(s.duration, Duration.zero);
      }

      // Open bottom sheet with reduced motion enabled
      await tester.ensureVisible(find.text('Ask AI'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ask AI'));
      await tester.pumpAndSettle();

      expect(find.text('Choose a PDF for Chat with PDF'), findsOneWidget);
    } finally {
      tempDir.deleteSync(recursive: true);
    }
  });

  testWidgets('AppTheme deep navy palette and elevated bottom navigation render cleanly', (
    WidgetTester tester,
  ) async {
    expect(AppTheme.background, const Color(0xFF101426));
    expect(AppTheme.surface, const Color(0xFF191E32));
    expect(AppTheme.surfaceElevated, const Color(0xFF222943));
    expect(AppTheme.border, const Color(0xFF343B59));
    expect(
      AppTheme.darkTheme.navigationBarTheme.backgroundColor,
      AppTheme.surfaceElevated,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: const MainNavigation(),
      ),
    );
    await tester.pumpAndSettle();

    final navDecorated = tester.widget<DecoratedBox>(
      find.ancestor(
        of: find.byType(NavigationBar),
        matching: find.byType(DecoratedBox),
      ),
    );
    final boxDeco = navDecorated.decoration as BoxDecoration;
    expect(
      boxDeco.border,
      const Border(top: BorderSide(color: AppTheme.border, width: 1)),
    );
  });
}
