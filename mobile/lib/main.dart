import 'dart:async';

import 'package:flutter/material.dart';
import 'core/app_theme.dart';
import 'core/config/app_config.dart';
import 'core/constants/api_constants.dart';
import 'screens/splash/splash_screen.dart';
import 'services/auth_service.dart';
import 'services/profile_storage_service.dart';
import 'services/supabase_service.dart';

// Application entry point
Future<void> main() async {
  debugPrint('[STARTUP] main() started');
  WidgetsFlutterBinding.ensureInitialized();
  debugPrint('[STARTUP] Binding initialized, configuring environment');
  final config = AppConfig.fromEnvironment();
  ApiConstants.configureFromAppConfig(config);
  await SupabaseService.initialize(config: config);
  await AuthService.instance.restoreSession();
  unawaited(_hydrateProfileSafely());
  runApp(const LearnMateApp());
  debugPrint('[STARTUP] runApp called');
}

Future<void> _hydrateProfileSafely() async {
  try {
    await ProfileStorageService.getProfile().timeout(
      const Duration(seconds: 3),
    );
    debugPrint('[STARTUP] Profile loading completed');
  } catch (error) {
    debugPrint('[STARTUP] Profile loading fallback triggered: $error');
  }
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
