# Phase 3 — Production Startup Blank Screen Fix

**Branch:** `feature/flutter-supabase-foundation`

## 1. Root Cause Summary

Cold-start diagnostics on `com.codebyruman.learnmateai` (`emulator-5554`, Android 16 / API 36) identified four interacting startup bottlenecks causing `Skipped 175/174 frames` (`HWUI Davey! duration=3010ms`), an opaque/hidden `MainActivity` surface behind Android 16's native `Splash Screen` reveal transition, and blank UI stalls after `SplashScreen`:

1. **System UI Inset Churn During Splash (`SplashScreen.initState`):** `SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge)` ran after the splash widget mounted, firing `WindowInsets changed` and `FlutterRenderer: Width is zero. 0,0` twice during initial frame setup.
2. **Opacity-Zero Route Crossfade (`SplashScreen._navigateToHome`):** Pushing `AuthSessionGate` with `FadeTransition(opacity: animation)` started the incoming `MainNavigation` tree at `opacity = 0.0` over a `#FFFFFF` canvas across frame drops.
3. **Eager 4-Tab `IndexedStack` + Immediate `CloudSyncService` Contention on Frame 1:** `AuthSessionGate.initState()` synchronously started `CloudSyncService.bindAuthLifecycle()` (`syncIfNeeded()`), while `MainNavigation` simultaneously built `HomeScreen`, `LibraryScreen`, `HistoryScreen`, and `ProfileScreen` (`AnalyticsService.computeSummary()`, per-document SharedPreferences & `File.existsSync()` loops) on the exact first frame.
4. **Offline `AuthRetryableFetchException` Session Vulnerability (`AuthService`):** Background GoTrue `onAuthStateChange` stream errors had no `onError` listener, and expired offline session restores wiped the local session on transient DNS/`SocketException` failures.

## 2. Implemented Changes

- **[main.dart](file:///c:/flutterDev/Projects/Own/LearnMateAI/mobile/lib/main.dart):** Configure `SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge)` and `SystemChrome.setSystemUIOverlayStyle` once before `runApp`, and install a transient offline `PlatformDispatcher.instance.onError` guard.
- **[splash_screen.dart](file:///c:/flutterDev/Projects/Own/LearnMateAI/mobile/lib/screens/splash/splash_screen.dart):** Removed redundant inset mutation from `initState()`, retained single-navigation guard, and replaced the `opacity: 0.0` `FadeTransition` with an immediate opaque swap (`Duration.zero`).
- **[auth_session_gate.dart](file:///c:/flutterDev/Projects/Own/LearnMateAI/mobile/lib/widgets/auth_session_gate.dart):** Deferred `CloudSyncService.bindAuthLifecycle()` cleanly via `WidgetsBinding.instance.addPostFrameCallback` after Frame 1 renders.
- **[main_navigation.dart](file:///c:/flutterDev/Projects/Own/LearnMateAI/mobile/lib/widgets/main_navigation.dart):** Refactored `IndexedStack` to lazy-initialize tabs so only `HomeScreen` mounts on launch; `LibraryScreen`, `HistoryScreen`, and `ProfileScreen` instantiate on first tap and retain state thereafter.
- **[cloud_sync_service.dart](file:///c:/flutterDev/Projects/Own/LearnMateAI/mobile/lib/services/cloud_sync_service.dart):** Guarded background sync triggers (`_launchBackgroundSync`) against unhandled async rejections.
- **[auth_service.dart](file:///c:/flutterDev/Projects/Own/LearnMateAI/mobile/lib/services/auth_service.dart):** Added `AuthService.isTransientNetworkError`, stream `onError` handling, and offline session preservation on transient network failures in `restoreSession()`, `getAccessToken()`, and `refreshAccessToken()`.

## 3. Automated Verification

- `flutter analyze --no-pub --suppress-analytics`: `No issues found!`
- `flutter test --no-pub --timeout 30s --suppress-analytics`: Verified all tests including [startup_blank_screen_fix_test.dart](file:///c:/flutterDev/Projects/Own/LearnMateAI/mobile/test/startup_blank_screen_fix_test.dart).

