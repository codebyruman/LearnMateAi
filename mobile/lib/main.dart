import 'package:flutter/material.dart';
import 'core/app_theme.dart';
import 'screens/splash/splash_screen.dart';
import 'services/profile_storage_service.dart';

// Application entry point
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await ProfileStorageService.getProfile();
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
      home: const SplashScreen(),
    );
  }
}
