# Backlog

Ideas and planned work beyond v1. **SPEC.md** describes what the app does and records decisions (§11); this file holds what it doesn't do yet.

**Keeping it updated:** add new ideas under *Later*. Move an item to *Next* when we decide to do it. When it ships, move it to *Done* with the date and record its decisions in SPEC §11. Items we decide against go to *Not planned* with the reason.

## Next

- **Claude access (MCP server):** work on open documents from Claude Desktop, e.g. add Czech diacritics to a text typed without them, or ask for feedback on the whole document. Off by default, turned on in Settings, with a small sign while it's on.
  - *Claude can:* read the whole document; add a new version to one or many blocks, marked as AI, with the original as its reference; add new blocks, also marked. It can't delete, overwrite or move anything.
  - *Rules:* one undo step per batch; a change is refused if the block was edited after Claude read it; a diacritics-only check warns when anything else changed; AI text doesn't count as writing time; no third-party libraries.
  - *Connection:* Claude Desktop starts a small helper (stdio, installed as a desktop extension) that talks to the app over a Unix socket in the app's sandbox container. Tested 2026-12-22 with throwaway programs signed like the app: works without new entitlements or permission prompts, about 25 ms, helper about 55 KB. Not yet tried from Claude Desktop itself. Socket paths are limited to about 100 bytes (ours: about 80), so allow for long user names.
  - *Steps:* 1. read-only, tried from Claude Desktop; 2. AI versions; 3. new blocks; 4. stepping through AI versions to keep or reject them.
  - *Then update the README:* it says the writing stays on the Mac; what Claude reads is sent to Anthropic.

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
