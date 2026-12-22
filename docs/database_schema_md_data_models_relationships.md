# LearnMate AI — Database Schema & Logical Data Model

The schema is designed to work cleanly with local persistence during the portfolio phase and migrate seamlessly to a relational/cloud database (e.g., PostgreSQL) in production.

---

## 1. Entity Relationship Overview

- A **User** owns many **Documents**, **StudyNotes**, **StudyActivities**, and **QuizAttempts**.
- A **Document** has many **Bookmarks**, **StudyNotes**, **Quizzes**, **Flashcards**, and **StudyActivities**.
- A **Quiz** has many **QuizAttempts**.

---

## 2. Logical Entities

### 2.1 `User` (Production)
| Field | Type | Notes |
| :--- | :--- | :--- |
| `id` | String (UUID) | Primary Key |
| `email` | String | Unique |
| `display_name` | String | Optional |
| `created_at` | DateTime | UTC timestamp |

### 2.2 `Document`
| Field | Type | Notes |
| :--- | :--- | :--- |
| `id` | String (UUID) | Primary Key |
| `user_id` | String (UUID) | Foreign Key → `User.id` (nullable in local mode) |
| `title` | String | Display name / filename |
| `file_path` | String | Local path or cloud storage URI |
| `page_count` | Integer | Total pages in PDF |
| `last_opened_page` | Integer | Resume reading position |
| `created_at` | DateTime | Upload timestamp |

### 2.3 `Bookmark`
| Field | Type | Notes |
| :--- | :--- | :--- |
| `id` | String (UUID) | Primary Key |
| `document_id` | String (UUID) | Foreign Key → `Document.id` |
| `page_number` | Integer | 1-indexed page number |
| `label` | String | Optional note/title |
| `created_at` | DateTime | UTC timestamp |

### 2.4 `StudyNote`
| Field | Type | Notes |
| :--- | :--- | :--- |
| `id` | String (UUID) | Primary Key |
| `document_id` | String (UUID) | Foreign Key → `Document.id` |
| `user_id` | String (UUID) | Foreign Key → `User.id` |
| `title` | String | Note heading |
| `content_markdown` | Text | Structured AI-generated notes |
| `created_at` | DateTime | UTC timestamp |

### 2.5 `StudyActivity`
| Field | Type | Notes |
| :--- | :--- | :--- |
| `id` | String (UUID) | Primary Key |
| `user_id` | String (UUID) | Foreign Key → `User.id` |
| `document_id` | String (UUID) | Foreign Key → `Document.id` |
| `activity_type` | String | `read` \| `summary` \| `chat` \| `quiz` \| `flashcards` |
| `created_at` | DateTime | UTC timestamp |

### 2.6 `Quiz`
| Field | Type | Notes |
| :--- | :--- | :--- |
| `id` | String (UUID) | Primary Key |
| `document_id` | String (UUID) | Foreign Key → `Document.id` |
| `title` | String | Quiz title |
| `questions_json` | JSON / Text | Serialized list of questions, options, answers |
| `created_at` | DateTime | UTC timestamp |

### 2.7 `QuizAttempt`
| Field | Type | Notes |
| :--- | :--- | :--- |
| `id` | String (UUID) | Primary Key |
| `quiz_id` | String (UUID) | Foreign Key → `Quiz.id` |
| `user_id` | String (UUID) | Foreign Key → `User.id` |
| `score` | Integer | Correct answers count |
| `total_questions` | Integer | Total questions |
| `completed_at` | DateTime | UTC timestamp |

### 2.8 `Flashcard`
| Field | Type | Notes |
| :--- | :--- | :--- |
| `id` | String (UUID) | Primary Key |
| `document_id` | String (UUID) | Foreign Key → `Document.id` |
| `front` | Text | Question / term |
| `back` | Text | Answer / explanation |
| `created_at` | DateTime | UTC timestamp |