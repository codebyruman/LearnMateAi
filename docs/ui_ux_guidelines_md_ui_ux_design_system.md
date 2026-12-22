# LearnMate AI — UI/UX Guidelines

## 1. Design Philosophy
LearnMate AI uses a **modern, minimal, premium dark interface** tailored for focused, extended reading and late-night study sessions on Android.

- **Design System:** Material 3 (Dark Mode default).
- **Clarity Over Clutter:** Generous whitespace, restrained accents, and clear visual hierarchy.
- **Tactile & Responsive:** Smooth transitions, subtle surface elevation, and clear feedback on async AI actions.

---

## 2. Color Palette (Suggested Dark Theme Tokens)
- **Background:** Deep charcoal/near-black (e.g., `#0B0F17`)
- **Surface / Cards:** Elevated slate (e.g., `#131A26` and `#1C2536`)
- **Primary Accent:** Calm indigo/blue (e.g., `#6366F1` or `#3B82F6`)
- **Text Primary:** Crisp off-white (e.g., `#F1F5F9`)
- **Text Secondary:** Muted slate (e.g., `#94A3B8`)
- **Border / Divider:** Subtle hairline (`rgba(255, 255, 255, 0.08)`)
- **Semantic States:** Success (`#22C55E`), Warning (`#F59E0B`), Error (`#EF4444`)

---

## 3. Typography & Spacing
- **Font Family:** Clean sans-serif (e.g., Inter or Roboto via Material 3 `TextTheme`).
- **Spacing Grid:** Strict 4dp / 8dp base unit (`8`, `12`, `16`, `24` dp).
- **Corner Radii:** Rounded cards (`16dp`), buttons (`12dp`), chips/inputs (`10–12dp`).
- **Touch Targets:** Minimum `48 x 48 dp` for all interactive icons and buttons.

---

## 4. Core UX Patterns
- **Home Screen:** Quick-resume recent PDF card, clear primary actions, and recent AI notes.
- **PDF Reader:** Minimal floating chrome that gets out of the way while reading; quick access to Search, Bookmarks, and "Ask AI / Summarize".
- **AI Loading States:** Use shimmer skeletons or informative progress text (e.g., *"Extracting text & generating notes..."*) instead of blank spinners.
- **Empty & Error States:** Always provide a friendly message and a clear call-to-action button (e.g., *"Retry"* or *"Upload your first PDF"*).