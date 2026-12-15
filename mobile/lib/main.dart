
import 'package:flutter/material.dart';
import 'core/app_theme.dart';
import 'widgets/main_navigation.dart';

// Application entry point
void main() {
  runApp(const LearnMateApp());
}

// Root widget of our application
class LearnMateApp extends StatelessWidget {
  const LearnMateApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'LearnMate AI',
      theme: AppTheme.darkTheme,
      home: const MainNavigation(),
    );
  }
}
