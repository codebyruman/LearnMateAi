# LearnMate AI

An AI-powered mobile learning assistant that helps students organize, read, search, bookmark, and revise study PDFs.

## Tech Stack

- **Mobile:** Flutter and Dart
- **Backend:** Python and FastAPI
- **PDF Processing:** PyMuPDF
- **AI:** Google Gemini API

## Project Structure

```text
LearnMateAI/
├── mobile/                  # Flutter mobile application
├── backend/                 # FastAPI backend
├── docs/                    # Project documentation
├── .gitignore
└── README.md
```

## Features

- Import and manage multiple PDF documents.
- Read PDFs with pinch-to-zoom and page navigation.
- Bookmark pages and retain bookmarks across app restarts.
- Search PDF content.
- Delete saved documents.
- Generate AI-powered PDF summaries using Gemini.

## Setup Instructions

### 1. Backend Setup

Open PowerShell in the project root:

```powershell
cd backend
python -m venv venv
.\venv\Scripts\Activate.ps1
pip install -r requirements.txt
```

Create a `.env` file inside `backend/` and add:

```env
GEMINI_API_KEY=your_api_key_here
```

Never commit your actual API key to GitHub.

Start the backend:

```powershell
uvicorn main:app --host 0.0.0.0 --port 8000 --reload
```

Backend API documentation:

`http://127.0.0.1:8000/docs`

### 2. Flutter Mobile Setup

Open another PowerShell terminal:

```powershell
cd mobile
flutter pub get
flutter run
```

For an Android emulator, the backend base URL should be:

```text
http://10.0.2.2:8000
```
### 3. Environment Variables

Keep API keys and other secrets in environment files. Never hardcode them in the Flutter application or commit them to Git.

## Documentation

Detailed project documentation is available in `docs/`:

1. Product Requirements Document
2. System Architecture
3. Technical Documentation
4. API Documentation
5. Database Schema
6. Development Roadmap
7. UI/UX Guidelines
8. Gemini AI Integration
9. Antigravity Instructions

## Project Status

- **Version:** 1.0
- **Project type:** Flutter mobile application
- **Development approach:** Portfolio-first, with production readiness as a future goal.
