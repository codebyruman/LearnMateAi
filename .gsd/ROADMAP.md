# ROADMAP.md

> **Current Phase**: Phase 3 — Active Learning & Live Dashboard
> **Milestone**: v1.0 (Portfolio-Ready)

## Must-Haves (from SPEC)
- [x] Complete and approve `docs/PROJECT_AUDIT.md` before modifying application code
- [ ] Keep `backend/.env` untracked/ignored and verify Git security before every commit
- [ ] Maintain Material 3 dark theme (`#0B0D17`, `#151827`, `#8B5CF6`, `#38BDF8`)
- [x] Ship complete, persistent AI Study Notes linked to source PDFs
- [ ] Verify every feature with `flutter analyze`, `flutter test`, and backend checks before committing

## Phases

### Phase 1: Project Audit & Foundation Stabilization
**Status**: ✅ Complete
**Objective**: Produce `docs/PROJECT_AUDIT.md`, align documentation vs implementation, and resolve critical baseline defects (`widget_test.dart`, `requirements.txt`, `.env.example`, multi-PDF picker flag, API contract clarity) without breaking working features.
**Requirements**: REQ-01, REQ-02

### Phase 2: AI Study Notes Experience
**Status**: ✅ Complete
**Objective**: Transform the temporary AI summary dialog into a dedicated, persistent AI Study Notes screen linked to each PDF (`documentId`), supporting reopen, regenerate, copy, share, and full loading/error/empty states.
**Requirements**: REQ-03

### Phase 3: Active Learning & Live Dashboard
**Status**: 🔄 In Progress
**Status**: ⬜ Not Started
**Objective**: Implement Chat with PDF, AI Quiz Generator, AI Flashcards, real persisted Study History, and wire Home screen quick actions/recent activity to live data.
**Requirements**: REQ-04, REQ-05, REQ-06, REQ-07

### Phase 4: Study Planner, Analytics & Profile
**Status**: ⬜ Not Started
**Objective**: Implement Study Planner & scheduling, Learning Analytics, and functional My Profile settings/storage management.
**Requirements**: REQ-08, REQ-09

### Phase 5: Production Deployment & Hardening
**Status**: ⬜ Not Started
**Objective**: Prepare and deploy FastAPI + managed database/cloud storage with HTTPS, authentication, rate limiting, and Google Play Store compliance.
**Requirements**: REQ-10
