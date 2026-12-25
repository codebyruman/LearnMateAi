# Phase 4, Plan 1: Study Planner, Learning Analytics & My Profile (`REQ-08`, `REQ-09`)

## Goal
Implement persisted Study Planner scheduling, real Learning Analytics aggregated from existing local stores, and a functional My Profile screen with configurable backend URL and storage overview.

## File Plan
- Modify `mobile/lib/core/constants/api_constants.dart` (mutable runtime `baseUrl` with emulator default)
- Create `mobile/lib/services/profile_storage_service.dart`
- Modify `mobile/lib/main.dart` (load saved profile/backend URL on startup)
- Create `mobile/lib/models/study_task.dart`
- Create `mobile/lib/services/study_planner_storage_service.dart`
- Create `mobile/lib/services/analytics_service.dart`
- Create `mobile/lib/screens/planner/study_planner_screen.dart`
- Create `mobile/lib/screens/analytics/learning_analytics_screen.dart`
- Modify `mobile/lib/screens/profile/profile_screen.dart`
- Modify `mobile/lib/screens/home/home_screen.dart` (shortcuts to Planner & Analytics)
- Create `mobile/test/phase4_planner_analytics_profile_test.dart`
