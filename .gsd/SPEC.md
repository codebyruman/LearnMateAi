# SPEC.md — Project Specification

> **Status**: `FINALIZED`

## Vision
LearnMate AI is an intelligent, mobile-first personal study assistant for Android built with Flutter (Material 3 dark UI) and a Python FastAPI backend powered by PyMuPDF and the Google Gemini API. Starting from an existing brownfield foundation (PDF library, reader, search, persistent bookmarks, and initial AI summarization), the project will be audited, stabilized, and incrementally extended into a polished, portfolio-ready learning application with clean modular architecture ready for future public production.

## Goals
1. Audit the existing codebase, documentation, dependencies, and Git/secret security (`docs/PROJECT_AUDIT.md`), and stabilize the foundation without breaking working features.
2. Transform the existing AI summary dialog into a dedicated, persistent **AI Study Notes** experience linked to source PDFs (reopen, regenerate, copy, share, full UI states).
3. Deliver active learning capabilities: **Chat with PDF**, **AI Quiz Generator**, **AI Flashcards**, and real **Study History** + **Home Dashboard** integration.
4. Implement **Study Planner**, **Learning Analytics**, and **My Profile**, followed by production hardening (authentication, cloud persistence, HTTPS, rate limiting).

## Non-Goals (Out of Scope)
- No web frontend (no Next.js, React, or web app rewrite); mobile-first Flutter Android only.
- Do not rewrite or remove working Phase 1 PDF features (library, reader, search, persistent bookmarks) unless fixing verified bugs.
- Never store or call `GEMINI_API_KEY` on the Flutter client or expose secrets in Git, logs, or docs.

## Users
College/university students and self-learners on Android who manage dense academic PDFs, lecture slides, and textbooks and need faster comprehension, structured revision notes, and active recall tools.

## Constraints
- **Tech Stack:** Flutter/Dart (Material 3 dark theme: `#0B0D17` background, `#151827` surface, `#8B5CF6` primary, `#38BDF8` secondary) + Python FastAPI + PyMuPDF + `google-genai`.
- **Security:** `GEMINI_API_KEY` must remain exclusively in `backend/.env` (gitignored); security checks required before every commit/push.
- **Process:** Follow GSD workflow, Gravitas verification, Ponytail minimalism, and feature-by-feature GitHub synchronization after verification.
- **Mentorship:** Explain architectural choices, file roles, and commands clearly as development progresses.

## Success Criteria
- [ ] Complete project audit saved in `docs/PROJECT_AUDIT.md` and approved before feature implementation.
- [ ] Dedicated AI Study Notes feature works end-to-end with persistent per-PDF storage, reopen, regenerate, copy, share, and proper loading/error/empty states.
- [ ] Active learning features (Chat with PDF, Quiz, Flashcards, real Study History) work reliably against the FastAPI + Gemini backend.
- [ ] `flutter analyze` and `flutter test` pass cleanly, and GitHub stays synced with verified, secret-free commits.
