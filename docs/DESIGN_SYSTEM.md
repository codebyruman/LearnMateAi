# LearnMate AI — Centralized Design System Specification (Option B: Warm Scholar Light)

**Selected Direction:** *Option B — Light White & Vibrant Orange* inspired by [UI Mostofa — AI Study App – My Library Dashboard Mobile UI](https://dribbble.com/shots/27338796-AI-Study-App-My-Library-Dashboard-Mobile-UI).  
**Implementation Rule:** All colors, typography, radii, light surface decorations, button themes, input themes, and shared `Lm*` components live centrally in `mobile/lib/core/app_theme.dart` and `mobile/lib/widgets/`.

---

## 1. Color System (`AppTheme`)

### Core Light Surfaces & Borders
| Token | Hex | Role |
|---|---|---|
| `background` | `#FFFFFF` | Primary scaffold & screen canvas |
| `readerCanvas` | `#F8FAFC` | Soft off-white backdrop behind PDF pages & search inputs |
| `surface` | `#F8FAFC` | Neutral cards, top utility icon buttons, metric containers |
| `surfaceElevated` | `#FFFFFF` | Floating bottom dock, AppBar, dialogs, modal sheets |
| `surfaceMuted` | `#F1F5F9` | Subtle inactive icon/chip fills, divider tracks |
| `border` | `#E2E8F0` | Default `1.0px` hairline border |
| `borderStrong` | `#CBD5E1` | Hover / emphasized outline |

### Brand & Semantic Accents
| Token | Hex | Role |
|---|---|---|
| `primary` | `#F97316` | Primary CTAs, two-tone title accent, active segmented pill, center AI FAB |
| `primarySoft` | `#FFEDD5` | Active bottom-nav pill circle, soft peach badge/tag fill |
| `peachTrack` | `#FFF1E6` | Segmented toggle track & filter chip surface |
| `secondary` | `#0284C7` | Secondary interactive focus ring, Ask AI / Analytics links |
| `success` | `#16A34A` | `Notes Ready` / `Saved` checkmarks, mastered flashcards |
| `warning` | `#D97706` | Quizzes, streaks, pending AI states |
| `danger` | `#DC2626` | PDF icons, destructive confirmations, error states |

### Pastel Card Surface Tokens
| Token | Fill Hex | Border Hex | Foreground Ink |
|---|---|---|---|
| `pastelPeach` | `#FFF7ED` | `#FED7AA` | `#9A3412` / `#1E293B` |
| `pastelMint` | `#ECFDF5` | `#D1FAE5` | `#065F46` / `#1E293B` |
| `pastelLavender` | `#F5F3FF` | `#E9D5FF` | `#5B21B6` / `#1E293B` |
| `pastelSky` | `#EFF6FF` | `#DBEAFE` | `#1E40AF` / `#1E293B` |
| `pastelAmber` | `#FEFCE8` | `#FEF08A` | `#92400E` / `#1E293B` |

### Foreground & Text Hierarchy
| Token | Hex | Contrast on `#FFFFFF` | Role |
|---|---|---|---|
| `textMain` | `#1E293B` | ~14.7:1 (AAA) | Two-tone screen headings, PDF names, stat numerals |
| `textMuted` | `#64748B` | ~4.8:1 (AA) | Subtitles, timestamps, descriptions |
| `textSubtle` | `#94A3B8` | ~3.0:1 (Large/UI) | Hint placeholders, divider captions |

*(Note: `SplashScreen` preserves `splashBackground = #101426` so the dark 3D MP4 intro plays seamlessly without white/black edge bars before fading into `MainNavigation`.)*

---

## 2. Typography Scale (`ThemeData.textTheme`)

Uses Material 3 sans-serif (`Roboto`) with `FontFeature.tabularFigures()` for counters (`12`, `08`, `5d`, page numbers):

| Slot | Size / Weight | Line Height | Tracking | Color | Usage |
|---|---|---|---|---|---|
| `headlineMedium` | `26sp` / `w700` | `1.18` | `-0.5` | `textMain` (+ `primary` accent word) | Main tab titles (`Welcome back`, `My Library`, `Study History`, `My Profile`) |
| `titleLarge` | `18sp` / `w700` | `1.25` | `-0.2` | `textMain` | AppBar titles, sheet titles, section titles |
| `titleMedium` | `15sp` / `w600` | `1.35` | `0.0` | `textMain` | Card headings, document titles, AI block headings |
| `bodyLarge` | `14.5sp` / `w400` | `1.55` | `0.0` | `#334155` | AI summary body copy, explanations |
| `bodyMedium` | `13.5sp` / `w400` | `1.45` | `0.0` | `textMuted` | Subtitles, descriptions, empty-state guidance |
| `labelMedium` | `12sp` / `w600` | `1.2` | `0.1` | `textMain` | Pill CTAs, chips, segmented tabs |
| `labelSmall` | `11sp` / `w600` | `1.2` | `0.4` | `textMuted` | Category pills, timestamps, micro-badges |

---

## 3. Spacing & Corner Radii

### Spacing (`AppSpacing`)
- `xs = 4`, `sm = 8`, `md = 12`, `lg = 16`, `xl = 20`, `xxl = 24`.
- Screen horizontal padding: `20dp`. Section gap: `20–24dp`. Card padding: `16dp`.

### Corner Radii (`AppRadii`)
- `sm = 8dp`: Square stat numeral badges, small icon tiles
- `md = 12dp`: Top utility square buttons, search inputs, inline buttons
- `lg = 20dp`: Primary content & pastel study cards
- `xl = 24dp`: Hero card, modal sheets, dialogs
- `pill = 999dp`: Segmented pill track, pill CTA buttons (`Resume PDF`, `View Notes`), floating bottom dock

---

## 4. Shared Components (`mobile/lib/widgets/lm_components.dart`)

1. **`LmTwoToneTitle`:** Renders crisp two-tone screen headers (`My` in `#1E293B` + `Library` in `#F97316`).
2. **`LmSurfaceCard`:** Uniform rounded card supporting neutral (`#F8FAFC`/`#FFFFFF`) or pastel tinted surfaces (`mint`, `lavender`, `sky`, `peach`, `amber`) with `1px` border, optional `onTap`, scale-on-press (`0.985` respecting `MediaQuery.disableAnimations`), and `#0284C7` / `#F97316` keyboard focus ring.
3. **`LmSegmentedPill`:** Full-width `#FFF1E6` pill track with smooth animated `#F97316` active pill segment.
4. **`LmStatTile`:** Compact summary card pairing a rounded-square tinted numeral badge (`12`, `08`) with a clear label (`PDFs Saved`, `Notes Ready`).
5. **`LmLoadingState` / `LmEmptyState` / `LmErrorState`:** Consistent light-surface loading spinner, friendly empty-state card with pastel icon badge + CTA, and clear retry error block.
6. **`LmFloatingNavDock`:** Floating white pill navigation dock (`Home`, `Library`, center raised orange **AI Sparkle Quick-Launcher FAB**, `History`, `Profile`) that opens a crisp quick-AI PDF tool sheet when the center sparkle button is tapped.
