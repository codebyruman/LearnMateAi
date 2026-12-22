# LearnMate AI — Instructions for Antigravity (AI Coding Agent)

Follow these rules strictly whenever modifying, refactoring, or extending this codebase:

1. **Read the Docs First:** Treat `docs/PRD.md`, `docs/SYSTEM_ARCHITECTURE.md`, `docs/API_DOCUMENTATION.md`, and `docs/DATABASE_SCHEMA.md` as the source of truth.
2. **Strict Layer Separation:**
   - **Flutter:** Keep UI widgets cleanly separated from API services, models, and state management. Do not place HTTP calls directly inside `build()` methods.
   - **FastAPI:** Keep route handlers thin. Put PDF extraction in `services/pdf_service.py` and Gemini calls in `services/gemini_service.py`.
3. **API Key Security:** NEVER hardcode `GEMINI_API_KEY` or any secret in Dart code, Python code, or Git-tracked files. Always load secrets from backend environment variables (`.env`).
4. **Preserve UI/UX Consistency:** Follow `docs/UI_UX_GUIDELINES.md` — Material 3 dark theme, consistent spacing, rounded corners, and smooth loading/empty/error states.
5. **Minimal, Focused Changes:** Do not rewrite working Phase 1 features (PDF Library, Reader, Search, Persistent Bookmarks) unless explicitly asked.
6. **Error Handling:** Every network call in Flutter and every external API/PDF call in FastAPI must handle failures gracefully with clear user-facing messages.
7. **Cloud-Ready Data Models:** Keep `document_id` (and nullable `user_id` where relevant) on new models to preserve future cloud migration compatibility.
8. **Update Documentation:** Whenever you add a new endpoint, entity, or complete a roadmap item, update the corresponding Markdown file in `docs/`.