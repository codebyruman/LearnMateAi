# LearnMate AI — Technical Documentation

## 1. Technology Stack

| Layer | Technology | Purpose |
| :--- | :--- | :--- |
| **Mobile Frontend** | Flutter / Dart | Android mobile app with Material 3 dark UI |
| **Backend Framework** | Python / FastAPI | High-performance async REST API |
| **ASGI Server** | Uvicorn | Local and production ASGI serving |
| **PDF Text Extraction** | PyMuPDF (`fitz`) | Fast, reliable PDF text extraction |
| **AI Provider** | Google Gemini API | Summarization, Q&A, quizzes, flashcards |
| **Data Validation** | Pydantic | Request/response schemas and settings |
| **Database** | Local (SQLite/Hive/Prefs) → Cloud DB (TBD) | Persistent entities across sessions |
| **Platform Target** | Android | Portfolio APK and future Play Store release |

---

## 2. Recommended Repository Structure

```text
learnmate-ai/
├── mobile_app/                  # Flutter / Dart application
│   ├── lib/
│   │   ├── main.dart
│   │   ├── core/                # Theme, constants, network client, utils
│   │   │   ├── theme/           # Material 3 dark theme definitions
│   │   │   ├── constants/       # API URLs, app strings, sizing tokens
│   │   │   └── services/        # HTTP/API client wrapper
│   │   ├── models/              # Document, Bookmark, StudyNote, Quiz, Flashcard
│   │   ├── providers/           # State management (Provider / Riverpod)
│   │   ├── screens/             # Home, Library, Reader, Notes, Chat, Quiz, Profile
│   │   └── widgets/             # Reusable cards, loaders, empty/error states
│   └── pubspec.yaml
│
├── backend/                     # Python / FastAPI application
│   ├── app/
│   │   ├── main.py              # FastAPI entry point & middleware
│   │   ├── core/                # Config, environment variables, logging
│   │   ├── api/                 # Route handlers (summarize, chat, quiz, flashcards)
│   │   ├── schemas/             # Pydantic request/response models
│   │   ├── services/            # pdf_service.py (PyMuPDF), gemini_service.py
│   │   └── models/              # Database / ORM models (cloud-ready)
│   ├── .env.example
│   └── requirements.txt
│
└── docs/                        # Project documentation package
    ├── PRD.md
    ├── SYSTEM_ARCHITECTURE.md
    ├── TECHNICAL_DOCUMENTATION.md
    ├── API_DOCUMENTATION.md
    ├── DATABASE_SCHEMA.md
    ├── DEVELOPMENT_ROADMAP.md
    ├── UI_UX_GUIDELINES.md
    ├── GEMINI_AI_INTEGRATION.md
    ├── ANTIGRAVITY_INSTRUCTIONS.md
    └── README.md
```

---

## 3. Environment Configuration

### Backend (`.env`)
```env
GEMINI_API_KEY=your_google_gemini_api_key_here
APP_ENV=development
ALLOWED_ORIGINS=*
MAX_UPLOAD_SIZE_MB=20
```

### Mobile App
- Configure the backend base URL cleanly in `lib/core/constants/api_constants.dart`:
  - **Android Emulator:** `http://10.0.2.2:8000`
  - **Physical Android Device (LAN):** `http://<YOUR_PC_IP>:8000`
  - **Production:** `https://<YOUR_CLOUD_DOMAIN>`

---

## 4. Key Technical Flows

1. **Upload & Read PDF:** User selects a PDF on Android → registered in Library → rendered in Reader with in-document search and persistent page bookmarks.
2. **Generate AI Study Notes:** Mobile app sends PDF (or extracted text) to FastAPI → PyMuPDF extracts text → `gemini_service` calls Gemini API → structured notes returned and saved locally linked to `document_id`.
3. **Chat with PDF (Planned/Working):** User asks a question → backend pairs question with relevant document text → Gemini returns a grounded, concise explanation.