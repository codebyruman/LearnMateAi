# LearnMate AI — Flutter Supabase & Backend Configuration Guide

> **Scope (Phase 3, Step 3.1):** Centralized `--dart-define` configuration, safe Supabase SDK initialization, and local vs. Vercel backend URL selection. Authentication screens and PDF cloud uploads are implemented in later steps.

---

## 1. Configuration Architecture

All runtime configuration is read in one place (`mobile/lib/core/config/app_config.dart`) using compile-time `String.fromEnvironment(...)`:

| Flag Name | Required for Cloud | Purpose & Validation Rules |
| :--- | :---: | :--- |
| `SUPABASE_URL` | **Yes** | HTTPS Supabase Project URL (for example `https://your-project-ref.supabase.co`). Rejects empty partial config, non-HTTPS URLs, and placeholders. |
| `SUPABASE_ANON_KEY` | **Yes** | Supabase **Publishable key** (`sb_publishable_...`). Explicitly rejects `sb_secret_...`, `service_role` tokens, malformed strings, and placeholders. |
| `BACKEND_BASE_URL` | Optional | Active FastAPI server URL. Defaults to `http://10.0.2.2:8000` (Android emulator local dev); cloud deployments must use `https://...` (such as `https://learnmate-ai-backend-three.vercel.app`). |

### Why Use the Publishable Key (`sb_publishable_...`) in Flutter?
- Mobile applications bundle client configuration inside the compiled APK, so any embedded client key can be inspected by users.
- The Supabase **Publishable key** (`sb_publishable_...`) is designed specifically for public client apps and only permits access allowed by your database **Row Level Security (RLS)** policies (`auth.uid() = user_id`) and authenticated user JWTs.
- **Secret keys (`sb_secret_...`) and legacy `service_role` JWTs bypass RLS completely** and must **never** be passed to `--dart-define` or placed anywhere in Flutter code.

---

## 2. Where to Find Your Supabase Project URL & Publishable Key

1. Sign in to the Supabase Dashboard and open project **`learnmate-ai-app`** (`South Asia / Mumbai`).
2. **Project URL:** Go to **Project Settings -> Data API** (or **General**) and copy the HTTPS URL (`https://<project-ref>.supabase.co`).
3. **Publishable Key:** Go to **Project Settings -> API Keys** and copy the **Publishable key** (`sb_publishable_...`). Do **not** copy any Secret key or Service Role key.

---

## 3. Startup Initialization Flow

1. `main()` ([mobile/lib/main.dart](../../../mobile/lib/main.dart)) reads `AppConfig.fromEnvironment()`.
2. `ApiConstants.configureFromAppConfig(config)` applies a validated `BACKEND_BASE_URL` (or keeps `http://10.0.2.2:8000`).
3. `SupabaseService.initialize(config: config)` ([mobile/lib/services/supabase_service.dart](../../../mobile/lib/services/supabase_service.dart)):
   - Validates URL and Publishable key format before invoking `Supabase.initialize(...)`.
   - Guarantees initialization executes **at most once** (`SupabaseInitStatus.initialized`).
   - Leaves `SupabaseService.isReady == false` (`unconfigured`, `invalidConfig`, or `failed`) if credentials are absent, malformed, or fail initialization — never silently faking cloud readiness, while allowing offline local dev and widget tests to run cleanly.
4. `ProfileStorageService.getProfile()` loads local preferences and respects any valid compile-time `BACKEND_BASE_URL` override when set.

---

## 4. Exact Run & Build Commands (Placeholders Only)

> Never commit real keys or run commands with hardcoded credentials in tracked files.

### Option A — Android Emulator + Local FastAPI Backend
```powershell
cd mobile
flutter run --dart-define=SUPABASE_URL=https://YOUR_PROJECT_REF.supabase.co --dart-define=SUPABASE_ANON_KEY=sb_publishable_YOUR_KEY_HERE --dart-define=BACKEND_BASE_URL=http://10.0.2.2:8000
```

### Option B — Android Emulator / Device + Cloud Vercel FastAPI Backend (HTTPS)
```powershell
cd mobile
flutter run --dart-define=SUPABASE_URL=https://YOUR_PROJECT_REF.supabase.co --dart-define=SUPABASE_ANON_KEY=sb_publishable_YOUR_KEY_HERE --dart-define=BACKEND_BASE_URL=https://learnmate-ai-backend-three.vercel.app
```

### Option C — Offline Local Emulator Mode (Existing Local Features Only)
```powershell
cd mobile
flutter run
```
*(Note: Without `SUPABASE_URL` and `SUPABASE_ANON_KEY`, `SupabaseService.isReady` remains `false` cleanly.)*
