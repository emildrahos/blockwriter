# Backlog

Ideas and planned work beyond v1. **SPEC.md** describes what the app does and records decisions (§11); this file holds what it doesn't do yet.

**Keeping it updated:** add new ideas under *Later*. Move an item to *Next* when we decide to do it. When it ships, move it to *Done* with the date and record its decisions in SPEC §11. Items we decide against go to *Not planned* with the reason.

## Next

- **AI access, new blocks:** build on AI versions (SPEC §11, AI access) so Claude or another AI app can also add new blocks.
  - New blocks are marked as AI too. The AI app still can't delete, overwrite or move anything.
  - *Rules:* one undo step per batch; a change is refused if the block was edited after it was read; a diacritics-only check warns when anything else changed; AI text doesn't count as writing time; no third-party libraries. A separate setting from reading.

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

### Speed
- **Very large blocks:** the whole block is restyled and measured on every key, so typing slows down from about 5,000 words in one block (20–30 ms per key; 20,000 words: 85–120 ms). Restyle and measure only the edited paragraph; needs care, it touches cursor handling.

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

- **Review of AI versions:** go through them one by one with the changed words marked; keep, reject or keep all (2026-12-22; SPEC §11, AI access).
- **Versions of chapter titles**, also for AI apps, and **AI apps see the selected block** and the text marked in it (2026-12-22; SPEC §11).
- **No stray cursor on opening** (2026-12-22): when a file loaded late, the cursor could stay in the empty placeholder block.
- **AI versions:** a connected AI app can add new versions of blocks, marked AI, with the user's text kept; its own setting, off by default (2026-12-22; SPEC §11).
- **AI access:** Claude Desktop, or another app with local MCP servers, can read open documents; off by default (2026-12-22; SPEC §11).
- **Missing icon after an update** (2026-12-22): built apps kept an old folder date, so macOS showed a wrong cached icon.
- **New app icon**: a pencil made of three blocks, in moss and paper colours (2026-12-22; SPEC §11).
- **Opening a document** starts at the top with nothing selected (2026-12-22; SPEC §11).
- **Window size** (2026-12-22): documents open in a comfortable window that remembers your last size (SPEC §11).
- **Shortcuts for a selected block** (2026-12-22): ⌘← / ⌘→ switch versions, ⌘↑ / ⌘↓ move it; the footer says how to show the shortcuts panel while it is hidden (SPEC §11).
- **Fixes** (2026-12-22): find highlights appear while searching, not only after closing the find bar; the outline no longer keeps a deselected block dark.
- **Review fixes** (2026-12-22): text typed right after a save is always saved, failed saves are shown, damaged files no longer crash, faster typing in long documents and font changes in huge blocks (SPEC §11).
- **Available shortcuts** in a floating panel in the bottom right corner (⇧⌘K), depending on what you're doing (2026-12-22; SPEC §11).
- **Floating chapter title** in the left margin and **showing only one chapter** (⌥⌘F) (2026-12-22; SPEC §11, Chapters).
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
