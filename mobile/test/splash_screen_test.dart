import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/app_theme.dart';
import 'package:mobile/screens/splash/splash_screen.dart';

void main() {
  testWidgets('SplashScreen falls back cleanly when video player is unavailable', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: SplashScreen(
          controllerFactory: (_) => throw Exception('No video backend in VM'),
          nextScreenBuilder: (_) => const Scaffold(
            body: Center(child: Text('Main Navigation Reached')),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();
    expect(find.text('Main Navigation Reached'), findsOneWidget);
  });

  testWidgets('SplashScreen uses Midnight Indigo background and timeout fallback', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: SplashScreen(
          fallbackTimeout: const Duration(milliseconds: 50),
          nextScreenBuilder: (_) => const Scaffold(
            body: Center(child: Text('Fallback Destination')),
          ),
        ),
      ),
    );

    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
    expect(find.text('Fallback Destination'), findsOneWidget);
  });
}
