# Backlog

Ideas and planned work beyond v1. **SPEC.md** describes what the app does and records decisions (§11); this file holds what it doesn't do yet.

**Keeping it updated:** add new ideas under *Later*. Move an item to *Next* when we decide to do it. When it ships, move it to *Done* with the date and record its decisions in SPEC §11. Items we decide against go to *Not planned* with the reason.

## Next

### Chapters, step 2
- **Floating chapter title:** in the left margin near the top of the window, small and faint. Fades in once the chapter's heading has scrolled out of view, stays while its text moves past, stops at the chapter's last block and scrolls away with it. Click = back to the start of the chapter. Follows what is on screen, not the cursor. The margin is always kept wide enough for it; long titles wrap.
- **Focus on one chapter:** a button on the heading hides everything else on the canvas until turned off.

## Later

### Writing & statistics
- **Daily stats:** words written today / daily stats view. The data is already collected in `dailyLog`.
- **Word-count goal** per document

### Versions & search
- **Visual diff** between versions
- **Search in non-current versions**

### Text
- **Spell check**, with per-block or per-document language
- **Typographic quotes** per language (Czech „…“ vs English "…")

### Organisation
- **Named labels, tags, block status**
- **Library view** across documents

### Export
- **PDF / DOCX / RTF export**

### Platforms & sync
- **iCloud sync**
- **iPad / iPhone apps**

## Not planned

Nothing yet.

## Done

- **Chapters** (2026-12-22): headings on the page, collapsible outline, read mode, export and import (SPEC §11, Chapters).
- **Backspace deletes the selected block** (2026-12-22), replacing ⇧⌘⌫.
- **Duplicate block** with ⌘D (2026-12-22): the current text as a fresh v1 (SPEC §11, Shortcuts).
- **Block width Extra Wide** (2026-12-22): a step of ~100 characters between Wide and Full.
- **Fixes from testing 1.0** (2026-12-22), decisions in SPEC §11:
  - A block moved step by step stays in view.
  - Parking keeps your place instead of scrolling to the shelf.
  - Parking leaves a collapsed Parked section collapsed.
  - ↑ / ↓ resume at the last focused block after the focus was cleared.
  - Blank lines are allowed inside a block.
- **Dark mode** (2026-12-11): was "deliberately not planned" for v1, then added with the Warm and Neutral themes (SPEC §11, Settings window ▸ Appearance).
