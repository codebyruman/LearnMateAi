# LearnMate AI — Development Roadmap

Development follows a **Portfolio-first, Production-later** strategy to deliver a polished, functional Android app early while maintaining a clean path to public launch.

---

## Phase 1: Core Foundation (Completed / Core)
- [x] Flutter Android project setup with Material 3 dark theme.
- [x] Home screen layout and navigation architecture.
- [x] PDF Library for uploading and managing study documents.
- [x] PDF Reader with smooth navigation and zoom.
- [x] In-document PDF search.
- [x] Persistent bookmarks across app restarts.

## Phase 2: AI Backend Integration (Working)
- [x] Python / FastAPI backend scaffold.
- [x] PyMuPDF (`fitz`) text extraction service.
- [x] Google Gemini API integration service (backend-only key).
- [ ] Harden AI Study Notes Generator endpoint with chunking and error handling.
- [x] Connect Flutter UI cleanly to live summarization endpoint with dedicated persistent AI Study Notes screen, loading/retry states, copy, and share.

## Phase 3: Active Learning Features (Planned)
- [x] **Chat with PDF:** Interactive Q&A grounded in document text.
- [x] **AI Quiz Generator:** Multiple-choice quiz generation, scoring, and review.
- [x] **AI Flashcards:** Flip-card revision UI powered by Gemini.
- [x] **Study History:** Chronological log of reading, summaries, and quizzes.

## Phase 4: Planning & Analytics (Completed)
- [x] **Study Planner:** Schedule revision sessions and track exam deadlines.
- [x] **Learning Analytics:** Visual progress charts and quiz performance trends.
- [x] **My Profile:** App preferences, storage management, and backend URL settings.

## Phase 5: Production Deployment & Play Store (Planned)
- [ ] Deploy FastAPI backend to cloud hosting with HTTPS/TLS.
- [ ] Implement User Authentication & Authorization.
- [ ] Configure cloud storage for PDFs and managed database for entities.
- [ ] Add API rate limiting and abuse protection.
- [ ] Publish Privacy Policy and complete Google Play Store compliance & release.