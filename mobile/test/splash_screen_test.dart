import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/app_theme.dart';
import 'package:mobile/screens/splash/splash_screen.dart';

void main() {
  testWidgets('SplashScreen displays Option B logo animation and navigates to destination', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: SplashScreen(
          splashDuration: const Duration(milliseconds: 120),
          fallbackTimeout: const Duration(milliseconds: 400),
          nextScreenBuilder: (_) => const Scaffold(
            body: Center(child: Text('Main Navigation Reached')),
          ),
        ),
      ),
    );

    expect(find.byKey(const Key('splash_brand_logo')), findsOneWidget);
    expect(find.textContaining('LearnMate'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(find.text('Main Navigation Reached'), findsOneWidget);
  });

  testWidgets('SplashScreen uses Option B white background and respects reduced motion', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: SplashScreen(
            splashDuration: const Duration(milliseconds: 60),
            fallbackTimeout: const Duration(milliseconds: 200),
            nextScreenBuilder: (_) => const Scaffold(
              body: Center(child: Text('Fallback Destination')),
            ),
          ),
        ),
      ),
    );

    final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
    expect(scaffold.backgroundColor, AppTheme.background);

    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
    expect(find.text('Fallback Destination'), findsOneWidget);
  });
}
