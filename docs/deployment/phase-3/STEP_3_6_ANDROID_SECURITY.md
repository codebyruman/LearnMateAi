# Phase 3 — Step 3.6: Android & Profile Security Hardening

**Branch:** `feature/flutter-supabase-foundation`  
**Status:** Implemented and verified locally

## 1. Pre-Implementation Audit Summary

Before Step 3.6, the Flutter Android build and profile configuration had four production-readiness gaps:

1. **Runtime Backend URL Override (`ProfileScreen`, `ProfileStorageService`, `ApiConstants`, `AppConfig`):**
   - `ProfileScreen` rendered the **Backend Server URL** setting and edit dialog unconditionally, allowing release users to redirect API traffic (including Bearer JWTs) or fall back to cleartext HTTP.
   - `AppConfig.resolvedBackendBaseUrl` defaulted omitted `BACKEND_BASE_URL` to `http://10.0.2.2:8000` regardless of build mode.
   - `ProfileStorageService.getProfile`, `saveProfile`, and `applyCloudProfile` read/wrote unvalidated URLs into `ApiConstants.baseUrl`.
2. **Cleartext HTTP Enabled Globally (`AndroidManifest.xml`):**
   - `mobile/android/app/src/main/AndroidManifest.xml` set `android:usesCleartextTraffic="true"`, permitting cleartext HTTP in release APKs.
3. **Placeholder Android Application ID:**
   - `mobile/android/app/build.gradle.kts` used `namespace = "com.example.mobile"` and `applicationId = "com.example.mobile"`, matching `mobile/android/app/src/main/kotlin/com/example/mobile/MainActivity.kt`.
4. **Release Build Signed with Debug Keys:**
   - `mobile/android/app/build.gradle.kts` set `signingConfig = signingConfigs.getByName("debug")` on `buildTypes.release`.
   - `mobile/.gitignore` lacked explicit exclusions for `key.properties` and keystore binaries (`*.jks`, `*.keystore`, `*.p12`, `*.pfx`).

## 2. Backend Server URL Hardening

| File | Change |
|---|---|
| `mobile/lib/core/config/app_config.dart` | Added shared `AppConfig.validateBackendUrl(...)`, `backendUrlValidationErrorFor({bool isReleaseMode})`, and `resolvedBackendBaseUrlFor({bool isReleaseMode})`. Release builds reject any `http://` URL (even local/emulator IPs) and default omitted `BACKEND_BASE_URL` to `https://learnmate-ai-backend-three.vercel.app`. |
| `mobile/lib/core/constants/api_constants.dart` | Updated `configureFromAppConfig` to enforce mode-aware validation and fall back to `cloudBaseUrl` (`https://learnmate-ai-backend-three.vercel.app`) in release mode when `BACKEND_BASE_URL` is absent or invalid. |
| `mobile/lib/services/profile_storage_service.dart` | Hardened `getProfile`, `saveProfile`, `applyCloudProfile`, and added `saveBackendUrl(...)`: release mode ignores stored/user/cloud URL overrides and locks `ApiConstants.baseUrl` to the validated HTTPS release URL while keeping profile display name and study goal editable. |
| `mobile/lib/screens/profile/profile_screen.dart` | Gated the **Backend Server URL** tile, dialog trigger, and section header behind debug mode (`widget.isDebugModeOverride ?? kDebugMode`) and validated debug URL inputs before testing/saving. |

## 3. Android Cleartext Traffic Hardening

- `mobile/android/app/src/main/AndroidManifest.xml`: set `android:usesCleartextTraffic="false"` so release and profile builds reject all cleartext HTTP traffic at the OS level.
- `mobile/android/app/src/debug/AndroidManifest.xml` + `mobile/android/app/src/debug/res/xml/network_security_config_debug.xml`: attached a debug-only `networkSecurityConfig` whose `<base-config cleartextTrafficPermitted="false" />` blocks general cleartext traffic while permitting only `10.0.2.2`, `localhost`, and `127.0.0.1` in debug builds.

## 4. Android Application ID & Entry Point

- Updated `namespace` and `applicationId` in `mobile/android/app/build.gradle.kts` from `com.example.mobile` to `com.codebyruman.learnmateai`.
- Moved `MainActivity.kt` to `mobile/android/app/src/main/kotlin/com/codebyruman/learnmateai/MainActivity.kt` (`package com.codebyruman.learnmateai`) and removed the legacy `com/example/mobile` directory.
- Verified compatibility:
  - `MainActivity` preserves MethodChannel `"com.learnmate.ai/share"` used by `ShareService`.
  - No Firebase, Google OAuth, or deep-link manifest filters referenced `com.example.mobile`.
  - Launcher label (`LearnMate AI`), icon (`@mipmap/ic_launcher`), `LaunchTheme`, and `<queries>` remain intact.

## 5. Secure Release Signing Configuration

- Updated `mobile/android/app/build.gradle.kts` to remove `signingConfigs.getByName("debug")` from `buildTypes.release`.
- Added external credential loading supporting either:
  1. `mobile/android/key.properties` (`storeFile`, `storePassword`, `keyAlias`, `keyPassword`), or
  2. Environment variables (`LEARNMATE_KEYSTORE_PATH`, `LEARNMATE_KEYSTORE_PASSWORD`, `LEARNMATE_KEY_ALIAS`, `LEARNMATE_KEY_PASSWORD`).
- Added a `gradle.taskGraph.whenReady` guard on release packaging/signing tasks (`assemble*Release`, `bundle*Release`, `package*Release`, `validateSigning*Release`) that fails immediately with clear instructions if credentials or the keystore file are absent, without blocking debug builds or unit tests.
- Added `mobile/android/key.properties.example` (placeholders only) and excluded `android/key.properties`, `*.jks`, `*.keystore`, `*.p12`, and `*.pfx` in `mobile/.gitignore`.

## 6. Generating & Supplying a Release Keystore (Developer Guide)

Do **not** store `.jks`/`.keystore` files or passwords in Git.

1. Generate an upload keystore outside the repository (or in a gitignored path):
   ```powershell
   keytool -genkey -v -keystore C:\secure\learnmate-upload-keystore.jks -storetype PKCS12 -keyalg RSA -keysize 2048 -validity 10000 -alias learnmate-upload
   ```
2. Copy `mobile/android/key.properties.example` to `mobile/android/key.properties` (gitignored) and populate `storeFile`, `storePassword`, `keyAlias`, and `keyPassword` — or export `LEARNMATE_KEYSTORE_PATH`, `LEARNMATE_KEYSTORE_PASSWORD`, `LEARNMATE_KEY_ALIAS`, and `LEARNMATE_KEY_PASSWORD` in CI.
3. Build a release APK or App Bundle with compile-time Supabase & backend defines:
   ```powershell
   flutter build apk --release `
     --dart-define=SUPABASE_URL=https://<project-ref>.supabase.co `
     --dart-define=SUPABASE_ANON_KEY=<sb_publishable_...> `
     --dart-define=BACKEND_BASE_URL=https://learnmate-ai-backend-three.vercel.app
   ```
