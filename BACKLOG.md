# Backlog

Ideas and planned work beyond v1. **SPEC.md** describes what the app does and records decisions (§11); this file holds what it doesn't do yet.

**Keeping it updated:** add new ideas under *Later*. Move an item to *Next* when we decide to do it. When it ships, move it to *Done* with the date and record its decisions in SPEC §11. Items we decide against go to *Not planned* with the reason.

## Next

Nothing decided yet.

## Later

### Fixes & behaviour changes (from testing 1.0, 2026-12-22)
- **Keep a moved block in view:** when a block is moved step by step through the document, the canvas should follow it. Now it runs off screen.
- **Parking must not scroll:** parking a block scrolls down to it on the shelf, which interrupts the writing. Stay where you were. (Changes SPEC §11 M5: focus stays on the parked block.)
- **Parking must not expand a collapsed Parked section:** if it is collapsed, leave it collapsed. (Changes SPEC §11 M5: parking opens the shelf.)
- **Arrow keys resume where you left off:** after the focus is cleared, ↑ / ↓ should continue from the last focused block and scroll position. Now they jump to the first / last block, which only works in short documents. (Changes SPEC §11 M2.)
- **Allow blank lines inside a block:** remove "Return on an empty line creates a new block", so a block can contain an empty line. ⌘Return at the end of a block still makes a new one. (Changes SPEC §11, Blocks.)

### Blocks
- **Duplicate block** with ⌘D

### Chapters
- **Chapters in the outline:** group blocks into chapters and organise the left sidebar better; the current outline isn't much help.
- **Focus on one chapter:** a button that shows only the selected chapter.
- **Current chapter beside the block:** show in the left margin which chapter a block belongs to, for orientation.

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

- **Dark mode** (2026-12-11): was "deliberately not planned" for v1, then added with the Warm and Neutral themes (SPEC §11, Settings window ▸ Appearance).
