# LearnMate AI — Screen-by-Screen Redesign Plan (Option B: Warm Scholar Light)

**Selected Direction:** *Option B — Light White & Vibrant Orange* across the app, preserving 100% of existing features, storage services, FastAPI + Gemini backend endpoints, accessibility/keyboard shortcuts, and the dark 3D cold-launch MP4 splash (`SplashScreen`).

---

## Screen-by-Screen Blueprint

### Step 1 — Design System Core & Floating AI Navigation (`app_theme.dart`, `lm_components.dart`, `action_card.dart`, `activity_card.dart`, `main_navigation.dart`)
- Centralize light Material 3 theme (`ThemeData.light()`, `#FFFFFF` scaffold, `#F97316` primary, `#0284C7` secondary, `#1E293B` ink, `#64748B` muted, pastel tokens, `InputDecorationTheme`, `ElevatedButtonTheme`, `OutlinedButtonTheme`, `TextButtonTheme`, `ChipTheme`, `DialogTheme`, `SnackBarTheme`).
- Create `mobile/lib/widgets/lm_components.dart` (`LmTwoToneTitle`, `LmSurfaceCard`, `LmSegmentedPill`, `LmStatTile`, `LmEmptyState`, `LmErrorState`, `LmLoadingState`).
- Update `ActionCard` and `ActivityCard` to consume central theme + optional pastel styling while preserving semantic labels, scale-on-press, reduced-motion, and focus borders.
- Upgrade `MainNavigation` to a floating white pill navigation dock with 4 core tabs (`Home`, `Library`, `History`, `Profile`) flanking a raised center `#F97316` **AI Quick-Launch Sparkle FAB** (tapping opens a quick-pick sheet for Study Notes, Ask AI, Quiz, or Flashcards without breaking tab navigation tests).

### Step 2 — Home (`home_screen.dart`)
- Pure white `#FFFFFF` canvas with crisp utility top row (Library grid shortcut + Profile button).
- Two-tone heading (`Welcome back`) + PDF readiness subtitle.
- Soft warm peach Hero Workspace card (`#FFF7ED` / border `#FED7AA`) with `AI WORKSPACE` `#F97316` pill, latest PDF filename, bookmark/status cue, and `#F97316` `Resume PDF →` pill CTA.
- 2×2 **Study Tools** grid using soft pastel cards (Lavender `Study Notes`, Sky `Ask AI`, Warm Amber `Generate Quiz`, Mint `Flashcards`) + compact `Study Planner` & `Analytics` strip.
- **Recent Activity** preview (`See All →`) using refreshed `ActivityCard` rows or `LmEmptyState`.

### Step 3 — Library (`library_screen.dart`)
- Two-tone `My Library` header + `+ Add PDF` solid orange pill CTA (`48dp` target).
- **2-column Bento Summary Metric Row:** `N PDFs Saved` (sky badge) + `N Notes Ready` (warm cream badge), dynamically computed from saved documents and `StudyNotesStorageService`.
- Full-width `LmSegmentedPill` (`All PDFs` | `Bookmarked`), plus clean search `TextField` (`Filter your PDFs...`).
- 3-tier subject/readiness pastel cards (`Mint` when AI notes ready, `Lavender` when bookmarked, `Sky` default) showing category/status badge (`Notes Ready` / `Saved` / `Open`), title, file size & bookmark count (`N bookmarks`), and crisp white pill `View Notes` / `Open PDF` CTA + `⋮` actions sheet trigger (preserving long-press, delete confirmation, and all AI actions).

### Step 4 — PDF Preview (`pdf_preview_screen.dart`)
- Clean `#F8FAFC` daylight reading canvas behind `PdfViewPinch`.
- Crisp white `AppBar` with single-line filename, `Search`, `Focus Mode`, `✦ AI` Companion pill, and `⋮` AI tools menu.
- Warm cream search highlight banner (`Highlighted N matches · Clear`).
- Floating white rounded pill dock at bottom (`◀ Page X / Y ▶`, `100%` zoom, `#F97316` bookmark toggle + bookmark sheet, and soft peach `Notes` shortcut), hiding cleanly in Focus Mode with a compact `Exit Focus` pill and retaining all keyboard shortcuts.

### Step 5 — AI Study Companion (`ai_study_companion_screen.dart`)
- White `#FFFFFF` canvas, clean AppBar (`Study Companion` two-tone + Copy / Share / Regenerate actions).
- Pastel lavender Source Header card showing document title, source PDF name, and updated date.
- Full-width orange `LmSegmentedPill` (`Understand` | `Watch & Learn (N)`).
- Soft pastel cards (`Mint` Overview, `Sky` Key Concepts, `Peach` Key Points, `Lavender` Definitions/Examples/Formulas, `Mint` Revision Points) with high-contrast `#1E293B` / `#334155` text for crisp long-session readability.
- `Watch & Learn` topic cards in warm peach/cream cards with emerald difficulty badge, search-query pill, and crisp `#F97316` outlined `Search on YouTube →` CTA.

### Step 6 — Study History & My Profile (`history_screen.dart`, `profile_screen.dart`)
- **History:** Two-tone `Study History` header + `Clear` pill, search field, warm peach/orange filter chips (`All`, `Notes`, `Chat`, `Quiz`, `Flashcards`, `Reader`), grouped `TODAY` / `YESTERDAY` / `EARLIER` sections with pastel-tinted `ActivityCard` rows.
- **Profile:** Two-tone `My Profile` header, warm peach Student Identity card with orange-ringed avatar + `Goal: 45 min/day` pill + quick edit button, 3-column pastel Bento telemetry cards (`PDFs`, `Quizzes`, `Day Streak`), and clean white grouped list cards for **Study Tools** (`Study Planner`, `Learning Analytics`) and **Preferences & Server** (`Edit Profile`, `Backend Server URL`, `About`).

### Step 7 — Secondary Tool Alignment & Final Verification (`chat_pdf_screen.dart`, `quiz_pdf_screen.dart`, `flashcards_pdf_screen.dart`, `study_planner_screen.dart`, `learning_analytics_screen.dart`, `study_notes_screen.dart`)
- Align all secondary AI/tool screens to Option B's light `#FFFFFF` / `#F8FAFC` surfaces, `#F97316` primary actions, `#1E293B` text contrast, and pastel accents.
- Update widget tests where theme color constants or legacy button labels changed (while keeping every functional test assertion intact), run full `flutter analyze`, full `flutter test`, and verify visually on `emulator-5554`.
