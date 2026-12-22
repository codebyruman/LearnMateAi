# DECISIONS.md

Architectural and project decisions log (ADRs).

| Date | Decision | Rationale | Impact |
|------|----------|-----------|--------|
| 2026-12-22 | Map codebase before planning | Brownfield project with existing Flutter + FastAPI code | `.gsd/ARCHITECTURE.md`, `.gsd/STACK.md` |
| 2026-12-22 | Audit first before code edits | Master onboarding requires `docs/PROJECT_AUDIT.md` and approval prior to changing app code | Phase 1 blocks feature edits until audit is reviewed |
| 2026-12-22 | Keep Gemini API key backend-only | Prevent secret exposure in Flutter APK/source/Git | All AI endpoints live in `backend/` |
