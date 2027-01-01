import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/config/app_config.dart';
import 'package:mobile/core/constants/api_constants.dart';
import 'package:mobile/services/supabase_service.dart';

String _fakeJwtWithRole(String role) {
  final header = base64Url.encode(utf8.encode('{"alg":"HS256","typ":"JWT"}')).replaceAll('=', '');
  final payload = base64Url
      .encode(utf8.encode('{"role":"$role","iss":"supabase"}'))
      .replaceAll('=', '');
  return '$header.$payload.sigpart123456789';
}

void main() {
  setUp(() {
    SupabaseService.resetForTest();
    ApiConstants.baseUrl = ApiConstants.defaultBaseUrl;
  });

  tearDown(() {
    SupabaseService.resetForTest();
    ApiConstants.baseUrl = ApiConstants.defaultBaseUrl;
  });

  group('AppConfig validation', () {
    test('accepts valid HTTPS Supabase URL, publishable key, and normalizes trailing slashes', () {
      final config = AppConfig(
        supabaseUrl: 'https://learnmateproj.supabase.co/',
        supabaseAnonKey: 'sb_publishable_ValidClientKey123456',
        backendBaseUrl: 'https://learnmate-ai-backend-three.vercel.app/',
      );

      expect(config.supabaseUrl, 'https://learnmateproj.supabase.co');
      expect(config.supabaseValidationError, isNull);
      expect(config.isSupabaseConfigValid, isTrue);
      expect(config.backendUrlValidationError, isNull);
      expect(config.hasValidBackendOverride, isTrue);
      expect(
        config.resolvedBackendBaseUrl,
        'https://learnmate-ai-backend-three.vercel.app',
      );
    });

    test('detects missing and partial Supabase configuration cleanly', () {
      final emptyConfig = AppConfig(
        supabaseUrl: '',
        supabaseAnonKey: '',
        backendBaseUrl: '',
      );
      expect(emptyConfig.hasAnySupabaseInput, isFalse);
      expect(emptyConfig.isSupabaseConfigValid, isFalse);
      expect(emptyConfig.resolvedBackendBaseUrl, ApiConstants.defaultBaseUrl);

      final partialConfig = AppConfig(
        supabaseUrl: 'https://learnmateproj.supabase.co',
        supabaseAnonKey: '',
        backendBaseUrl: '',
      );
      expect(partialConfig.hasAnySupabaseInput, isTrue);
      expect(partialConfig.isSupabaseConfigValid, isFalse);
      expect(partialConfig.supabaseValidationError, contains('Both'));
    });

    test('rejects insecure URLs, placeholders, secret keys, and service_role tokens', () {
      final httpSupabase = AppConfig(
        supabaseUrl: 'http://learnmateproj.supabase.co',
        supabaseAnonKey: 'sb_publishable_ValidClientKey123456',
        backendBaseUrl: '',
      );
      expect(httpSupabase.isSupabaseConfigValid, isFalse);

      final secretKeyConfig = AppConfig(
        supabaseUrl: 'https://learnmateproj.supabase.co',
        supabaseAnonKey: 'sb_secret_DoNotUseInMobileApp12345',
        backendBaseUrl: '',
      );
      expect(secretKeyConfig.isSupabaseConfigValid, isFalse);
      expect(secretKeyConfig.supabaseValidationError, contains('Secret'));

      final serviceRoleJwtConfig = AppConfig(
        supabaseUrl: 'https://learnmateproj.supabase.co',
        supabaseAnonKey: _fakeJwtWithRole('service_role'),
        backendBaseUrl: '',
      );
      expect(serviceRoleJwtConfig.isSupabaseConfigValid, isFalse);
      expect(serviceRoleJwtConfig.supabaseValidationError, contains('service_role'));

      final legacyAnonJwtConfig = AppConfig(
        supabaseUrl: 'https://learnmateproj.supabase.co',
        supabaseAnonKey: _fakeJwtWithRole('anon'),
        backendBaseUrl: '',
      );
      expect(legacyAnonJwtConfig.isSupabaseConfigValid, isTrue);

      final malformedKey = AppConfig(
        supabaseUrl: 'https://learnmateproj.supabase.co',
        supabaseAnonKey: 'sb_publishable_short',
        backendBaseUrl: '',
      );
      expect(malformedKey.isSupabaseConfigValid, isFalse);
    });

    test('validates local HTTP dev URLs and requires HTTPS for cloud BACKEND_BASE_URL', () {
      final emulatorConfig = AppConfig(
        supabaseUrl: '',
        supabaseAnonKey: '',
        backendBaseUrl: 'http://10.0.2.2:8000/',
      );
      expect(emulatorConfig.backendUrlValidationError, isNull);
      expect(ApiConstants.configureFromAppConfig(emulatorConfig), 'http://10.0.2.2:8000');

      final insecureCloudConfig = AppConfig(
        supabaseUrl: '',
        supabaseAnonKey: '',
        backendBaseUrl: 'http://learnmate-ai-backend-three.vercel.app',
      );
      expect(insecureCloudConfig.backendUrlValidationError, contains('HTTPS'));
      expect(insecureCloudConfig.hasValidBackendOverride, isFalse);
      expect(
        ApiConstants.configureFromAppConfig(insecureCloudConfig),
        ApiConstants.defaultBaseUrl,
      );

      final validCloudConfig = AppConfig(
        supabaseUrl: '',
        supabaseAnonKey: '',
        backendBaseUrl: 'https://learnmate-ai-backend-three.vercel.app/',
      );
      expect(validCloudConfig.backendUrlValidationError, isNull);
      expect(
        ApiConstants.configureFromAppConfig(validCloudConfig),
        'https://learnmate-ai-backend-three.vercel.app',
      );
      expect(
        ApiConstants.baseUrl,
        'https://learnmate-ai-backend-three.vercel.app',
      );
    });
  });

  group('SupabaseService initialization lifecycle', () {
    test('remains unconfigured without throwing when credentials are omitted', () async {
      var initCalls = 0;
      final state = await SupabaseService.initialize(
        config: AppConfig(
          supabaseUrl: '',
          supabaseAnonKey: '',
          backendBaseUrl: '',
        ),
        sdkInitializer: (url, anonKey) async {
          initCalls++;
        },
      );

      expect(initCalls, 0);
      expect(state.status, SupabaseInitStatus.unconfigured);
      expect(state.isReady, isFalse);
      expect(SupabaseService.isReady, isFalse);
      expect(SupabaseService.clientOrNull, isNull);
    });

    test('rejects invalid credentials cleanly without invoking SDK initializer', () async {
      var initCalls = 0;
      final state = await SupabaseService.initialize(
        config: AppConfig(
          supabaseUrl: 'https://learnmateproj.supabase.co',
          supabaseAnonKey: 'sb_secret_forbidden_key_12345',
          backendBaseUrl: '',
        ),
        sdkInitializer: (url, anonKey) async {
          initCalls++;
        },
      );

      expect(initCalls, 0);
      expect(state.status, SupabaseInitStatus.invalidConfig);
      expect(state.isReady, isFalse);
      expect(SupabaseService.clientOrNull, isNull);
    });

    test('initializes only once across repeated and concurrent calls', () async {
      var initCalls = 0;
      String? capturedUrl;
      String? capturedKey;

      final validConfig = AppConfig(
        supabaseUrl: 'https://learnmateproj.supabase.co',
        supabaseAnonKey: 'sb_publishable_ValidClientKey123456',
        backendBaseUrl: '',
      );

      final futures = await Future.wait([
        SupabaseService.initialize(
          config: validConfig,
          sdkInitializer: (url, anonKey) async {
            initCalls++;
            capturedUrl = url;
            capturedKey = anonKey;
            await Future<void>.delayed(const Duration(milliseconds: 20));
          },
        ),
        SupabaseService.initialize(
          config: validConfig,
          sdkInitializer: (url, anonKey) async {
            initCalls++;
          },
        ),
      ]);

      final thirdCall = await SupabaseService.initialize(
        config: validConfig,
        sdkInitializer: (url, anonKey) async {
          initCalls++;
        },
      );

      expect(initCalls, 1);
      expect(capturedUrl, 'https://learnmateproj.supabase.co');
      expect(capturedKey, 'sb_publishable_ValidClientKey123456');
      expect(futures[0].status, SupabaseInitStatus.initialized);
      expect(futures[1].status, SupabaseInitStatus.initialized);
      expect(thirdCall.status, SupabaseInitStatus.initialized);
      expect(SupabaseService.isReady, isTrue);
    });

    test('captures SDK initialization failure without claiming ready state', () async {
      final validConfig = AppConfig(
        supabaseUrl: 'https://learnmateproj.supabase.co',
        supabaseAnonKey: 'sb_publishable_ValidClientKey123456',
        backendBaseUrl: '',
      );

      final state = await SupabaseService.initialize(
        config: validConfig,
        sdkInitializer: (url, anonKey) async {
          throw StateError('Simulated SDK failure');
        },
      );

      expect(state.status, SupabaseInitStatus.failed);
      expect(state.isReady, isFalse);
      expect(SupabaseService.isReady, isFalse);
      expect(SupabaseService.clientOrNull, isNull);
    });
  });
}
