import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/app_theme.dart';
import 'package:mobile/core/config/app_config.dart';
import 'package:mobile/core/constants/api_constants.dart';
import 'package:mobile/screens/profile/profile_screen.dart';
import 'package:mobile/services/local_storage_scope.dart';
import 'package:mobile/services/profile_storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LocalStorageScope.setActiveUserId(null);
    ApiConstants.baseUrl = ApiConstants.defaultBaseUrl;
  });

  group('AppConfig and ApiConstants release URL hardening', () {
    test('release mode defaults omitted BACKEND_BASE_URL to HTTPS cloud URL', () {
      final emptyConfig = AppConfig(
        supabaseUrl: '',
        supabaseAnonKey: '',
        backendBaseUrl: '',
      );

      expect(
        emptyConfig.resolvedBackendBaseUrlFor(isReleaseMode: false),
        AppConfig.localDevelopmentBackendUrl,
      );
      expect(
        emptyConfig.resolvedBackendBaseUrlFor(isReleaseMode: true),
        AppConfig.cloudBackendUrl,
      );

      final resolvedRelease = ApiConstants.configureFromAppConfig(
        emptyConfig,
        true,
      );
      expect(resolvedRelease, AppConfig.cloudBackendUrl);
      expect(ApiConstants.baseUrl, AppConfig.cloudBackendUrl);
    });

    test('release mode rejects HTTP BACKEND_BASE_URL even for emulator/LAN hosts',
        () {
      final httpEmulatorConfig = AppConfig(
        supabaseUrl: '',
        supabaseAnonKey: '',
        backendBaseUrl: 'http://10.0.2.2:8000',
      );

      expect(
        httpEmulatorConfig.backendUrlValidationErrorFor(isReleaseMode: false),
        isNull,
      );
      expect(
        httpEmulatorConfig.backendUrlValidationErrorFor(isReleaseMode: true),
        contains('HTTPS'),
      );
      expect(
        httpEmulatorConfig.resolvedBackendBaseUrlFor(isReleaseMode: true),
        AppConfig.cloudBackendUrl,
      );

      final resolved = ApiConstants.configureFromAppConfig(
        httpEmulatorConfig,
        true,
      );
      expect(resolved, AppConfig.cloudBackendUrl);
    });

    test('release mode accepts explicit valid HTTPS BACKEND_BASE_URL', () {
      final httpsConfig = AppConfig(
        supabaseUrl: '',
        supabaseAnonKey: '',
        backendBaseUrl: 'https://api.learnmate-custom.example',
      );

      expect(
        httpsConfig.backendUrlValidationErrorFor(isReleaseMode: true),
        isNull,
      );
      expect(
        ApiConstants.configureFromAppConfig(httpsConfig, true),
        'https://api.learnmate-custom.example',
      );
    });
  });

  group('ProfileStorageService release enforcement', () {
    test('release getProfile ignores stored cleartext URL override', () async {
      await ProfileStorageService.saveProfile(
        const UserProfile(
          displayName: 'Test Student',
          backendUrl: 'http://192.168.1.50:8000/',
        ),
        isReleaseMode: false,
      );

      final debugProfile = await ProfileStorageService.getProfile(
        isReleaseMode: false,
      );
      expect(debugProfile.backendUrl, 'http://192.168.1.50:8000');
      expect(ApiConstants.baseUrl, 'http://192.168.1.50:8000');

      final releaseProfile = await ProfileStorageService.getProfile(
        isReleaseMode: true,
      );
      expect(releaseProfile.displayName, 'Test Student');
      expect(releaseProfile.backendUrl, AppConfig.cloudBackendUrl);
      expect(ApiConstants.baseUrl, AppConfig.cloudBackendUrl);
    });

    test('release saveProfile keeps profile edits but refuses URL overrides',
        () async {
      await ProfileStorageService.saveProfile(
        const UserProfile(
          displayName: 'Ruman',
          dailyGoalMinutes: 60,
          backendUrl: 'http://attacker.invalid',
        ),
        isReleaseMode: true,
      );

      final loaded = await ProfileStorageService.getProfile(
        isReleaseMode: true,
      );
      expect(loaded.displayName, 'Ruman');
      expect(loaded.dailyGoalMinutes, 60);
      expect(loaded.backendUrl, AppConfig.cloudBackendUrl);
      expect(ApiConstants.baseUrl, AppConfig.cloudBackendUrl);
    });

    test('saveBackendUrl blocks release edits and rejects invalid URLs',
        () async {
      await expectLater(
        () => ProfileStorageService.saveBackendUrl(
          const UserProfile(),
          'https://custom.example.com',
          isReleaseMode: true,
        ),
        throwsA(isA<StateError>()),
      );

      await expectLater(
        () => ProfileStorageService.saveBackendUrl(
          const UserProfile(),
          'http://public-insecure.example.com',
          isReleaseMode: false,
        ),
        throwsA(isA<FormatException>()),
      );
    });

    test('applyCloudProfile does not overwrite release HTTPS baseUrl', () async {
      await ProfileStorageService.applyCloudProfile(
        const UserProfile(
          displayName: 'Cloud User',
          backendUrl: 'http://10.0.2.2:8000',
        ),
        updatedAt: DateTime.utc(2027, 1, 1),
        isReleaseMode: true,
      );

      expect(ApiConstants.baseUrl, AppConfig.cloudBackendUrl);
      final loaded = await ProfileStorageService.getProfile(
        isReleaseMode: true,
      );
      expect(loaded.backendUrl, AppConfig.cloudBackendUrl);
    });
  });

  group('ProfileScreen Backend Server URL debug-only visibility', () {
    testWidgets('shows Backend Server URL setting in debug mode', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const ProfileScreen(isDebugModeOverride: true),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('PREFERENCES & SERVER'), findsOneWidget);
      expect(find.text('Backend Server URL'), findsOneWidget);
    });

    testWidgets('hides Backend Server URL setting completely in release mode', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const ProfileScreen(isDebugModeOverride: false),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('PREFERENCES'), findsOneWidget);
      expect(find.text('PREFERENCES & SERVER'), findsNothing);
      expect(find.text('Backend Server URL'), findsNothing);
      expect(find.text('Edit Profile'), findsOneWidget);
      expect(find.text('Local PDF Storage'), findsOneWidget);
      expect(find.text('About LearnMate AI'), findsOneWidget);
    });
  });
}
