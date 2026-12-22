# Writing App — Product & Design Specification

> Name: **Blockwriter** (was the placeholder WritingApp). Document extension: `.blockwriter`.
> Platform: native macOS, SwiftUI, latest macOS only. Personal use, distributed outside the App Store.
> Status: v1 spec, ready for implementation.

---

## 1. Vision

A calm, native Mac writing tool for writers who think in pieces. You write in **blocks**: each block is one thought. You can rearrange the order of thoughts freely, and each thought can be **rewritten in versions**. Every version is kept, so nothing you ever wrote is lost. The finished text (the **final copy**) is composed from the version currently shown in each block, read top to bottom.

The app should feel like a warm sheet of paper, not a database. Structure (blocks, versions, stats) is always available but never loud.

### Principles

1. **Nothing is lost.** Every version of every block is saved permanently. Removing things is soft (parking, trash). The one exception is empty, never-typed-in content (see §5.9).
2. **What you see is what you ship.** The version shown in each block is the version that goes into the final copy.
3. **Calm by default.** Light mode only, warm paper tones, quiet chrome. Metadata appears on hover, in the inspector, or in the footer.
4. **Thoughts are movable.** Reordering, splitting, merging and parking blocks must be fast and fully keyboard-driven.
5. **Plain text at heart.** Plain text with light Markdown (bold and italics only). Files are readable JSON.

---

## 2. Glossary

| Term | Meaning |
|---|---|
| **Document** | One writing piece, stored as one file (a package) in Finder. |
| **Block** | One unit of thought inside a document. It has an ordered list of versions. A block can be any length and contain multiple paragraphs. |
| **Version** | One rewrite of a block (v1, v2, v3…). Numbers are never reused. |
| **Current version** | The version shown in the block right now. It is the one included in the final copy, stats and export. |
| **Reference version** | An older version shown dimmed *below* the current text inside the same block, for orientation while rewriting. It is read-only. |
| **Final copy** | The current versions of all *active* blocks (not parked, not trashed), in order. |
| **Parked block** | A block kept in the document but excluded from the final copy (an "ideas shelf"). |
| **Trash** | Blocks removed from the document. They can be restored and are kept with all their versions. |

---

## 3. Data model

The model is pure Swift value types (`Codable`, `Sendable`), independent of the UI and fully unit-testable. Every operation that touches time takes an injectable clock.

```swift
struct WritingDocument: Codable {
    var schemaVersion: Int              // starts at 1; used for migrations
    var id: UUID
    var title: String                   // defaults to file name
    var blocks: [Block]                 // active blocks, in order (final copy order)
    var parked: [Block]                 // parked shelf, in order
    var trash: [TrashedBlock]           // removed blocks, newest first
    var createdAt: Date
    var firstEditedAt: Date?            // first content or structural change
    var lastEditedAt: Date?             // latest content or structural change
    var activeWritingSeconds: Double    // see §5.10
    var dailyLog: [DayLog]              // per-day writing time + words added (for later features)
    var settings: DocumentSettings      // e.g. reference visibility, focus mode, typeface
}

struct Block: Codable, Identifiable {
    var id: UUID
    var versions: [Version]             // ordered by number
    var currentVersionID: UUID          // version shown and used in the final copy
    var referenceVersionID: UUID?       // nil = automatic (see §5.3)
    var showsReference: Bool            // per-block toggle (overridden by global hide)
    var note: String                    // private margin note, never exported
    var label: BlockLabel?              // optional colour label
    var createdAt: Date
    var origin: BlockOrigin?            // e.g. .splitFrom(blockID), .imported
}

struct Version: Codable, Identifiable {
    var id: UUID
    var number: Int                     // 1, 2, 3… never reused within a block
    var text: String                    // plain text with light Markdown
    var basedOnVersionID: UUID?         // which version it was created from (if any)
    var creation: VersionCreation       // .blank, .duplicate
    var createdAt: Date
    var firstEditedAt: Date?            // nil until the first text change
    var lastEditedAt: Date?
    var activeWritingSeconds: Double
}

struct TrashedBlock: Codable {
    var block: Block
    var trashedAt: Date
    var formerIndex: Int                // for restoring to the original position
    var wasParked: Bool
}

struct DayLog: Codable { var day: String /* yyyy-MM-dd, local */; var seconds: Double; var wordsAdded: Int }

enum BlockLabel: String, Codable, CaseIterable { case sage, clay, ochre, slate, plum, sand }
```

Derived values (computed, not stored):

- **Block** first edited is the earliest `firstEditedAt` of its versions. Block last edited is the latest `lastEditedAt`.
- **Final copy** is `blocks.map { $0.currentVersion.text }`, joined with one blank line between blocks.

### File format

- The document is a **package** (a directory that looks like a file in Finder) with extension `.writing` and an exported `UTType` (e.g. `com.placeholder.writingapp.document`).
- Contents: `document.json` (pretty-printed, sorted keys, ISO-8601 UTC dates). Leave room for future files (e.g. `assets/`).
- `schemaVersion` must be checked on load. Unknown newer versions open read-only with a message.
- Autosave in place: 2 s after editing pauses, with the save status in the footer (§11, "Autosave and save status"). Saving must never drop versions.

---

## 4. Window & layout

```
┌──────────────────────────────────────────────────────────────────────────┐
│  toolbar (minimal): sidebar toggle · title · read mode · focus · inspector│
├────────────┬─────────────────────────────────────────────┬───────────────┤
│  SIDEBAR   │                 CANVAS                       │  INSPECTOR    │
│  outline   │   ┌─ block ─────────────────────────────┐   │  (collapsible)│
│            │   │ current text…                        │   │               │
│  • first   │   │ ┄┄┄┄┄┄┄┄ v1 · reference ┄┄┄┄┄┄┄┄┄┄┄  │   │  Block        │
│    line…   │   │ dimmed previous version…             │   │   versions    │
│  • …       │   └─────────────────────────────────────┘   │   timestamps  │
│            │   ┌─ block ─────────────────────────────┐   │   note, label │
│  Parked (3)│   │ …                                    │   │               │
│  Trash (2) │   └─────────────────────────────────────┘   │  Document     │
│            │   ── Parked ──  (collapsible shelf)         │   stats       │
├────────────┴─────────────────────────────────────────────┴───────────────┤
│  footer: 12 blocks · 3 402 words · 19 110 characters · Started 14 Nov ·   │
│          26 days · 7 h 40 min writing · last edit 2 h ago                 │
└──────────────────────────────────────────────────────────────────────────┘
```

- **Sidebar (outline):** one row per active block showing the first line of its current version (truncated), the label dot if any, and a quiet version badge ("v3") when the block has more than one version. Below are collapsible **Parked** and **Trash** sections. Rows support drag and drop reordering, including dragging between Active and Parked. Clicking a row scrolls to the block and puts the cursor in it.
- **Canvas:** blocks stacked vertically in a single centred text column (max line length about 66 characters). Blocks are separated by generous spacing, not heavy boxes. Every block has a subtle warm background; the block holding the cursor is white with a light outline (see §11). On hover, a drag handle and a small version control fade in at the block's left margin.
- **Parked shelf:** sits below the active blocks on the canvas, behind a quiet divider labelled "Parked". It is collapsible, and parked blocks are rendered slightly dimmed.
- **Inspector (collapsible, ⌥⌘I):**
  - *Block section:* version list with number, created, first edited, last edited, active time, word count, "based on vN", and a marker for the current version. Clicking a version makes it current. Also the block note editor and the label picker.
  - *Document section:* full statistics (§5.11).
- **Footer:** one quiet line of statistics. Clicking the character count toggles between with and without spaces.

### Version control on a block

A small, low-contrast control at the block's right margin (see §11) shows `‹ v2 / 3 ›`. The arrows switch versions, and clicking the number opens a menu with:

- the list of versions
- New blank version
- Duplicate as new version
- Show/hide reference
- Choose reference version…

---

## 5. Features (v1)

### 5.1 Blocks

- Create a new block: split at the end of a block (§5.5), use the "+" affordance between blocks on hover, or duplicate a block (⌘D, see §11).
- Blocks are free-length and may contain multiple paragraphs (Return inserts a newline inside the block).
- Any block can be focused by mouse or the block navigation shortcuts.

### 5.2 Versions

- **New blank version** (⌥⌘N): creates `v(n+1)` with empty text, `basedOn` set to the current version, and makes it current. The cursor goes into it. The version it was based on becomes the reference (§5.3).
- **Duplicate as new version** (⇧⌥⌘N, see §11): same as above, but the text is copied from the current version.
- **Branching:** both actions work from whatever version is current. You can switch to v1 and create v4 "based on v1". Numbering stays linear, and `basedOn` records the lineage.
- **Switching versions** (⌥⌘[ and ⌥⌘], or the block control/inspector) makes that version current. That means it is shown, edited, counted and exported. Switching is undoable.
- Any version can be edited after the fact. Editing updates its `lastEditedAt`.
- Versions are never deleted. The only exception is the empty-version rule in §5.9.
- Comparing versions with highlighted changes is **later** (§9).

### 5.3 Reference version

- Shown **inside the block, below the current text**. It is separated by a dashed hairline with a tiny label ("v2 · reference"), set in the same typeface in the reference ink colour (§6). It is read-only but selectable and copyable.
- Which version is shown: by default, the current version's `basedOn` version, or else the previous number. The user can pin a different one ("Choose reference version…"), which is stored in `referenceVersionID`.
- Visibility:
  - per-block toggle (⌥⌘R)
  - global "Hide all references" (⇧⌥⌘R, View menu), which overrides per-block settings while on
  - hidden automatically when a block has only one version
- References are never included in the final copy, stats, search results or export.

### 5.4 Reordering

- Drag and drop on the canvas (via the hover handle) and in the sidebar.
- Keyboard: move the focused block up or down with ⇧⌥⌘↑ / ⇧⌥⌘↓.
- Reordering updates the document's `lastEditedAt` but not any version timestamps.

### 5.5 Split & merge

- **Split at cursor** (⌘Return, plus a Split button in the window toolbar; see §11):
  - Text after the cursor is removed from the current version, which is a normal edit of that version.
  - The removed text becomes v1 of a **new block inserted directly below** (`origin = .splitFrom`). Its `createdAt`, `firstEditedAt` and `lastEditedAt` are now.
  - Other versions of the original block are untouched.
  - Leading and trailing whitespace at the split point is trimmed.
  - If the cursor is at the very end, this simply creates a new empty block below.
- **Merge with next block** (⇧⌘J) and **Merge with previous block** (menu only):
  - The current version text of the lower block is appended to the current version of the upper block, separated by a blank line. This is an edit of the upper block's current version.
  - The lower block moves to the **Trash** with all its versions, so nothing is lost.
  - The cursor lands at the join point.
- Both operations are undoable as a single step.

### 5.6 Parking

- **Park / unpark** (⇧⌘P, block menu, or drag to/from the Parked section).
- Parked blocks keep all their versions, notes and labels. They are excluded from the final copy, statistics counts, read mode and export.
- Unparking returns the block to its original position among the active blocks (see §11), or to the drop position when dragged.

### 5.7 Trash

- **Move to Trash** (Backspace on a selected block, or block menu; see §11) removes a block from the active or parked list into the Trash.
- **Restore** puts it back at its former index (clamped) and in its former list (active or parked).
- **Empty Trash** is a separate menu command with a confirmation dialog stating that it cannot be undone. Nothing is ever deleted permanently without this explicit step.

### 5.8 Notes & labels

- **Note:** a private plain-text margin note per block, edited in the inspector. Blocks with a note show a tiny note glyph in the left margin. Notes are never exported or counted.
- **Label:** an optional colour from a fixed muted palette (sage, clay, ochre, slate, plum, sand). It shows as a small dot in the block margin and in the sidebar. Labels have no names in v1.

### 5.9 Empty content rule ("save everything except empty")

- A version that is **empty and has never been edited** (`firstEditedAt == nil`) is discarded automatically when the user switches away from it or the document closes.
- A block whose only version is empty and never edited is removed when focus leaves it.
- A version the user typed into and later cleared **is kept**, because it has history.

### 5.10 Time tracking

- Each version stores `createdAt`, `firstEditedAt` and `lastEditedAt`. Only text changes count as edits. Switching, reordering, parking and labels do not touch version timestamps.
- The document stores `firstEditedAt` and `lastEditedAt` across all content *and* structural changes.
- **Active writing time:** on each text edit, if the time since the previous edit is ≤ 5 minutes, add that gap to `activeWritingSeconds` of the document, the edited version, and today's `DayLog`. Otherwise a new session starts and nothing is added. The idle threshold is a constant, 300 s.
- All dates are stored in UTC and displayed in local time. Recent ones are shown relatively ("2 h ago").

### 5.11 Statistics

Counted on the **final copy** (current versions of active blocks only, Markdown markers excluded):

- number of blocks
- words, counted with a Unicode-aware tokenizer (`NLTokenizer(unit: .word)` or `enumerateSubstrings(.byWords)`) so Czech diacritics and English both count correctly
- characters with spaces and without spaces

Time:

- **Started:** document `firstEditedAt` (date)
- **Elapsed:** from `firstEditedAt` until now (e.g. "26 days")
- **Last edit:** relative time since `lastEditedAt`
- **Writing time:** `activeWritingSeconds` (e.g. "7 h 40 min")

Secondary (inspector only):

- **Written in total:** words summed across *all* versions of all blocks (active, parked, trashed). This is a measure of effort.
- Number of versions in the document.

### 5.12 Text & light Markdown

- Plain text editing. Supported Markdown: `**bold**` and `*italic*` (also `_italic_`). Nothing else is interpreted.
- Live styling while typing: the text renders bold or italic, and the markers stay visible but drawn in the faint ink colour (iA Writer style).
- ⌘B and ⌘I wrap or unwrap the selection with markers.
- **Spell check, grammar check, autocorrect, smart quotes, smart dashes and text replacement are all OFF** in v1. The user writes in Czech and English, and the system's guesses get in the way.
- Paste is always plain text (formatting is stripped).

### 5.13 Read mode

- **Read mode** (⇧⌘E) shows the final copy as one seamless, non-editable text. Block chrome, references and margins are hidden, and Markdown is rendered with markers hidden.
- It uses the same typography and column as writing mode. A quiet way back, via the same shortcut or Esc.
- Select All and Copy are available.

### 5.14 Export

- **File ▸ Export ▸ Markdown (.md):** the final copy with markers kept, blocks separated by one blank line.
- **File ▸ Export ▸ Plain Text (.txt):** the same, with markers stripped.
- **Edit ▸ Copy Final Copy** (⇧⌥⌘C): copies the Markdown final copy to the clipboard.
- The export file name defaults to the document title.

### 5.15 Import

- **File ▸ Import…** takes a `.txt` or `.md` file and creates a new document. The text is split into blocks on blank lines (one or more empty lines = block boundary). Each block gets v1 with `origin = .imported`. Timestamps are set to the import time.
- **Edit ▸ Paste as Blocks** (⇧⌥⌘V): pastes clipboard text split the same way, inserting the new blocks after the focused block.

### 5.16 Focus mode

- **Focus mode** (⇧⌘F) dims every block except the focused one to about 30% opacity. Sidebar and inspector auto-hide (and come back on hover at the edge).
- **Typewriter scrolling** (View menu, separate toggle) keeps the line with the cursor vertically centred.

### 5.17 Find

- **Find** (⌘F) opens a find bar that searches the current versions of active and parked blocks. Matches are highlighted, and Next/Previous (⌘G / ⇧⌘G) move across blocks, scrolling as needed.
- Searching inside non-current versions is **later**.

### 5.18 Undo / redo

- One `UndoManager` per document.
- Typing is coalesced into natural undo groups per block.
- Structural actions are each one undo step: new version, duplicate version, switch version, split, merge, move, park/unpark, trash/restore, label change.

### 5.19 Navigation between blocks

- **Arrow keys do not cross block boundaries.** At the top or bottom of a block, ↑ and ↓ stop there (standard text behaviour).
- Move focus to the previous or next block with ⌥⌘↑ / ⌥⌘↓, or by mouse click.
- The cursor lands at the end of the target block's text. Esc leaves block editing, and the focused block stays selected for block-level shortcuts.

---

## 6. Visual design

**Light mode only.** Force the light (Aqua) appearance app-wide. There is no dark mode.

### Colour tokens

| Token | Value | Use |
|---|---|---|
| `paper` | `#FAF6EE` | window/canvas background |
| `paperRaised` | `#FDFBF6` | popovers, find bar |
| `paperSunken` | `#F3EDE2` | sidebar, inspector background |
| `activeBlockTint` | `#F5EFE3` | focused row in the sidebar |
| `blockFill` | `#F3EDE2` | background of every block |
| `activeBlockFill` / `activeBlockStroke` | `#FFFFFF` / `#E2D8C7` | block holding the cursor: background and outline |
| `ink` | `#2A2723` | body text |
| `inkSecondary` | `#6F675C` | UI labels, footer, reference text |
| `inkFaint` | `#A39A8C` | Markdown markers, timestamps |
| `hairline` | `#E8E0D2` | dividers, reference separator |
| `accent` | `#B0703F` | current-version marker, selection accent (muted terracotta) |
| `selection` | `#EBDCC6` | text selection background |
| Labels | sage `#8FA382`, clay `#C08A6E`, ochre `#C7A25A`, slate `#7F8C99`, plum `#9A7C92`, sand `#C9B99A` | block labels |

Values are starting points; tune by eye. Contrast for `ink` on `paper` must meet WCAG AA. `inkFaint` is decorative and secondary only.

### Typography

- Body typeface, user-selectable in a View menu or Settings:
  - **Serif:** New York
  - **Sans:** SF Pro (default; see §11)
  - **Mono:** SF Mono (typewriter feel)
- Size adjustable with ⌘+ / ⌘− from 12 to 24 pt (default 15; see §11). Body weight Light, bold Semibold. Line height about 1.5×. Column max width about 66 characters, centred.
- UI chrome (sidebar, footer, inspector) uses SF Pro at small sizes in `inkSecondary`.

### Chrome & motion

- Minimal toolbar. Keep the newer translucent "glass" system chrome to a minimum, so the sidebar, inspector and toolbar read as warm paper rather than glass.
- Block controls fade in on hover (about 150 ms). Reordering animates with a gentle spring. Nothing bounces or flashes.
- No badges, counters or colours competing with the text.

---

## 7. Keyboard shortcuts

| Action | Shortcut |
|---|---|
| New document | ⌘N |
| Previous / next block (move focus) | ⌥⌘↑ / ⌥⌘↓ |
| Move block up / down | ⌘↑ / ⌘↓ on a selected block; ⇧⌥⌘↑ / ⇧⌥⌘↓ also while editing |
| Split block at cursor (or new block at end) | ⌘Return |
| Merge with next block | ⇧⌘J |
| Duplicate block | ⌘D |
| New chapter | ⇧⌘Return |
| Show only this chapter / whole document | ⌥⌘F |
| New blank version | ⌥⌘N |
| Duplicate as new version | ⇧⌥⌘N (was ⌥⌘D, see §11) |
| Previous / next version | ⌘← / ⌘→ on a selected block; ⌥⌘[ / ⌥⌘] also while editing |
| Next / previous AI change to check | ⌥⌘→ / ⌥⌘← |
| Keep / reject AI change | ⌥⌘K / ⌥⌘⌫ |
| Toggle reference (block) | ⌥⌘R |
| Hide all references | ⇧⌥⌘R |
| Park / unpark block | ⇧⌘P (Page Setup/Print removed, see §11) |
| Move block to Trash | ⌫ on a selected block (was ⇧⌘⌫, see §11) |
| Bold / italic | ⌘B / ⌘I |
| Read mode | ⇧⌘E |
| Focus mode | ⇧⌘F |
| Show / hide the available shortcuts | ⇧⌘K |
| Toggle sidebar | ⌃⌘S |
| Toggle inspector | ⌥⌘I |
| Find / next / previous | ⌘F / ⌘G / ⇧⌘G |
| Copy final copy | ⇧⌥⌘C |
| Paste as blocks | ⇧⌥⌘V (replaces system "Paste and Match Style", see §11) |
| Text size | ⌘+ / ⌘− / ⌘0 |

All actions must also be in the menu bar (Block, Version and View menus) so the shortcuts can be discovered. Check for conflicts with system shortcuts and adjust if needed. Document any changes.

---

## 8. Technical requirements

- **Language/UI:** Swift 6 (strict concurrency), SwiftUI, latest macOS only. No third-party dependencies unless clearly justified.
- **App structure:** `DocumentGroup` with a `ReferenceFileDocument` (or equivalent) backed by an `@Observable` document model, a custom `UTType`, and a package `FileWrapper`.
- **Architecture:** three layers:
  1. **Model:** pure value types plus all operations (split, merge, versioning, parking, stats, active time, export, import) as testable functions.
  2. **Store:** an observable document object that applies operations, registers undo and marks the document dirty.
  3. **Views.**
- **Text editing:** each block needs:
  - auto-growing height
  - precise cursor and selection control
  - live Markdown attribute styling with dimmed markers
  - disabled spell check, autocorrect and smart substitutions
  - custom key handling (⌘Return, block navigation)
  - the reference text rendered below the editable text inside the same block

  Wrap `NSTextView` (TextKit 2) in `NSViewRepresentable` for this. SwiftUI's `TextEditor` may be evaluated in the first spike, but the `NSTextView` wrapper is the expected outcome.
- **Performance target:** smooth typing and scrolling with 300 blocks / 80 000 words in the final copy and 1 000+ versions in total. Use lazy rendering where possible. Never re-layout all blocks on a single keystroke.
- **Persistence:** autosave in place (§11). JSON encoding must be deterministic (sorted keys). Old schema versions must load via migrations.
- **Sandboxing:** App Sandbox on, with user-selected file read/write. No network access, no analytics.
- **Testing:** unit tests for every model operation:
  - version creation, branching and switching
  - the empty-version discard rule
  - split and merge (including timestamps and trash)
  - park and trash/restore
  - word and character counting (Czech and English samples, Markdown markers excluded)
  - the active-time algorithm (with an injected clock)
  - import splitting
  - export output
  - JSON round-trip
- **Project setup:** reproducible from the command line (e.g. XcodeGen `project.yml`), buildable and testable with `xcodebuild`.

---

## 9. Out of scope for v1 (later)

Moved to [BACKLOG.md](BACKLOG.md), which is kept up to date with everything planned or considered beyond v1.

---

## 10. Milestones & acceptance

Each milestone must build, pass its tests, and be runnable before the next starts.

**M0 — Spike & foundation**
- Project generated, app launches, a new document opens, saves and reloads as a `.writing` package.
- One auto-growing `NSTextView`-based block editor with dimmed Markdown markers.
- Spell check and autocorrect are off.

**M1 — Blocks**
- Create, edit and delete (to Trash) blocks.
- Reorder by drag and drop and by keyboard.
- Split and merge with correct rules.
- Block navigation shortcuts. The sidebar outline works.
- Undo/redo for all of the above.

**M2 — Versions**
- New blank and duplicate versions, branching, switching.
- Reference rendered below the current text with per-block and global toggles.
- Version control on the block and in the inspector.
- Empty-version rule. Timestamps per version.

**M3 — Time & statistics**
- Footer and inspector stats, active writing time with idle threshold, daily log.
- Correct counting for Czech and English.

**M4 — Final copy**
- Read mode, Markdown and plain text export, copy final copy, import, paste as blocks.

**M5 — Shelf, metadata & polish**
- Parking (shelf and sidebar), Trash restore and empty, notes, labels.
- Focus mode and typewriter scrolling. Find.
- Full visual design pass against §6. Menus and shortcuts complete.

**Definition of done for v1:**

A writer can start a document and write a dozen blocks. They can rewrite several blocks over multiple versions while seeing the previous one below, split and merge thoughts, reorder them, park a few, and read the final copy in read mode. They can export it to Markdown, quit, reopen, and find every version and timestamp intact. All of this works without touching the mouse, except for drag and drop.

---

## 11. Decisions & deviations (agreed before implementation)

These resolve ambiguities in §1–§10 and take precedence over them.

### Shortcuts
- **Duplicate as new version is ⇧⌥⌘N**, not ⌥⌘D: ⌥⌘D is the system-wide "Hide/Show Dock" and never reaches the app.
- **⇧⌥⌘V (Paste as Blocks)** takes over the standard Edit ▸ "Paste and Match Style" shortcut. That item is removed, because paste is always plain text anyway.
- **⇧⌘P (Park)**: the default File ▸ Page Setup… (⇧⌘P) and Print… (⌘P) items are removed. v1 has no printing.
- **Esc** is taken over from the text view's word completion to mean "leave block editing" (§5.19). **Return** on a selected (not editing) block re-enters editing, **↑ / ↓** move the block selection without entering editing, **⌘← / ⌘→** switch to the previous / next version of the selected block, and **⌘↑ / ⌘↓** move it up / down (user request, 2026-12-22; plain ← / → did the versions before and now do nothing). While editing, these keys keep their usual text meaning.
- **Backspace** moves the selected (not editing) block to the Trash (user request, 2026-12-22; replaces ⇧⌘⌫). While editing it only deletes text; press Esc first to delete the block. Holding the key deletes one block, not several. The menu item shows no shortcut, because a plain-key menu shortcut would take Backspace away from text fields.
- **Duplicate Block** (⌘D, Block menu; user request, 2026-12-22) copies the focused block directly below itself, in the same list. The copy starts at v1 with only the current text, plus the label, note and reference setting; the other versions stay with the original. The focus moves to the copy (cursor at the same place when editing). Like split it adds no writing time and no `wordsAdded`, but the copied text counts in the totals. An empty block can't be duplicated.
- **New Block Below** is in the Block menu without a shortcut (⌘Return at the end of a block does the same).

### Blocks, split & merge
- Return always inserts a newline inside the block, so a block can contain blank lines (user request, 2026-12-22; replaces "Return on an empty trailing line creates a new block"). ⌘Return makes a new block. Pasted text with blank lines stays in the block as is. Import and Paste as Blocks still split on blank lines, so such a block comes back as several blocks after an export and re-import.
- A **new empty block** (split at end, "+") has `firstEditedAt == nil`, so the empty-content rule (§5.9) can remove it. Only a split that carries text sets the new block's timestamps to now.
- The **last remaining active block** is never removed by the empty-content rule.
- Split with a selection splits at the selection start. Split at the very start of a block leaves the upper version empty; that counts as an edit, so the version is kept.
- Merging with an empty side adds no blank-line separator. Merging or trashing a pristine-empty block discards it instead of putting it in the Trash.
- Moving the last active block to the Trash leaves a fresh empty block, so there is always somewhere to write.
- The automatic empty-block removal (§5.9) is not an undo step.
- Split and merge edits update version `lastEditedAt` (and `firstEditedAt` if nil) but add no active writing time and no `wordsAdded`. Only typing counts.

### Versions & references
- Version numbers are `max(existing) + 1`. A discarded empty, never-edited version therefore frees its number (it never really existed).
- Creating a new version clears a pinned reference (`referenceVersionID = nil`), so the based-on version becomes the reference. A pinned reference equal to the current version falls back to the automatic rule.
- Version switching with ⌥⌘[ / ⌥⌘] stops at the first/last version (no wrap-around).
- The empty-content rule is also applied **on save**: empty never-edited versions and blocks are left out of the written file (current falls back to `basedOn`, else the highest remaining number). This implements "discarded when the document closes" deterministically.

### Time & stats
- Document `lastEditedAt`/`firstEditedAt` are updated by: text edits, reorder, split, merge, park/unpark, trash/restore, new version, version switch, import/paste as blocks. Not by labels, notes, reference toggles or view settings (these still save).
- The active-time gap (≤ 300 s) is added to the document, the edited version and today's `DayLog` (local date of the edit).
- `DayLog.wordsAdded` increases by `max(0, wordsAfter − wordsBefore)` of the edited version per text edit.
- "Written in total" counts trashed blocks too, so text merged away into the Trash is counted twice. This is intended (it measures effort).

### Markdown
- `**bold**`, `*italic*`, `_italic_`, `***bold italic***`, following simplified CommonMark flanking rules. Intraword `_` (e.g. `snake_case`) is not emphasis. Unmatched markers are plain text and are counted. Emphasis never crosses a line break.

### Final copy
- Each block's text is trimmed of leading/trailing whitespace and newlines. Empty blocks are skipped, so there are never double blank lines.

### Settings & title
- App-wide preferences: typeface, text size, typewriter scrolling. Per document (`DocumentSettings`): hide all references, focus mode.
- The title always follows the file name; export uses it. The stored `title` field mirrors the file name on save.

### Layout & misc
- **Sidebar rows** (user request): 13 pt titles, 11 pt version badge, 12 pt section headers; the focused row is white with the light block outline (no left rule), a hovered row gets a `hairline`-coloured tint.
- The sidebar and inspector backgrounds and their hairlines run up under the (backdrop-less) toolbar to the top of the window (user request), like Notes/Mail.
- The window uses a custom three-pane layout (sidebar · canvas · inspector) with paper-coloured panes, not `NavigationSplitView`, to avoid glass chrome and to support focus-mode edge-hover.
- Paste as Blocks with no focused block appends at the end of the active blocks. Find expands the Parked shelf when a match is in a parked block.
- Identifiers: bundle `com.placeholder.writingapp`, UTType `com.placeholder.writingapp.document`. Ad-hoc signing ("Sign to Run Locally").
- **Document API:** the app uses SwiftUI's macOS 27 `Document` protocol (an `@Observable` class with a `FileWrapperDocumentReader`/`Writer`) instead of `ReferenceFileDocument`, which is deprecated in the macOS 27 SDK. This is the "or equivalent" allowed by §8.
- Dates are stored with millisecond precision (`2027-01-15T08:00:00.123Z`); the model normalises all dates to whole milliseconds.
- Typing undo is owned by the store (text views have `allowsUndo = false`); structural undo uses document snapshots.
- **Block backgrounds** (user request, replaces the tint + left rule): every block has a warm background (`blockFill` `#F3EDE2`); the block holding the cursor is white (`activeBlockFill`) with a 1 pt light outline (`activeBlockStroke` `#E2D8C7`) all around; a selected block without a cursor (after Esc) is white with a faint accent outline. No left rule.
- **Default typeface is Sans (SF Pro, the regular macOS system font)** instead of Serif (user request). Serif and Mono remain selectable.
- **Body text size and weight** (user request: too big, too heavy): default size 15 pt (was 18), range 12–24 pt (was 14–24); body weight Light, `**bold**` rendered Semibold.
- **Block toolbar** (user request): the split button moved out of the block's hover controls into the window toolbar, which holds New Block, Split, Merge (with next) and Move to Trash, acting on the focused block. On hover the block shows only the drag handle.

### Versions (M2)
- **Version control placement:** `‹ v2 / 3 ›` sits in the block's **right** margin, aligned with the first line (the left margin holds only the drag handle). It fades in on hover and stays visible while the block is focused. With a single version it shows just `v1` (its menu still offers New Blank / Duplicate).
- **New version of an empty, never-edited version does nothing** (it would be discarded at once); the menu items are disabled then.
- **Automatic reference fallback:** pinned (if not current) → `basedOn` → nearest lower number → nearest higher number (so v1 still shows v2 after switching back).
- **Pinning a reference** turns that block's reference on. Choosing "Automatic" clears the pin.
- **Discarding a pristine version** (on switch-away or save) repairs lineage: versions based on it point to its own `basedOn`; a pin to it is cleared.
- A block that loses focus drops its text selection (the cursor position is kept), so no grey selection lingers (user request).
- **Opening a document** with text starts at the top with no block selected; ↓ selects the first block. A new, empty document has the cursor in its block (user request, 2026-12-22; before, the cursor went to the end of the last block).
- **Clicking outside every block** (empty canvas or the margins beside a block) removes the focus: no block is edited or selected (user request). Clicking a block's padding edits that block with the cursor at the end. With no focus, ↑ / ↓ first select the block that was focused last and scroll to it (user request, 2026-12-22); if it is gone, the block now in its place; if nothing was focused yet, the first / last block.
- **The reference text is readable** (issue #1, 2026-12-22): it uses `inkSecondary` instead of `inkFaint`, at least 4.5:1 (WCAG AA) on the block in all four themes and still quieter than the current text. The line through removed words is in `ink`, so it stands out from them. A test checks the contrast. The marks in the margins (version control, AI labels) stay in the low-contrast `inkFaint` on purpose (user decision).
- **The reference is shown only while its block is being edited** (cursor in the block; user request). Other blocks, and a block selected with Esc, never show their reference. The per-block and global toggles still apply on top.
- Reference toggles, pins and "Hide all references" are undo steps (that is also what marks the document for saving); they do not change edit dates.
- **Toolbar** additionally has a Versions menu (new blank, duplicate, previous, next) and an Inspector toggle. The inspector is hidden by default in each new window.
- The sidebar badge shows the **current** version number (`v3`) when a block has more than one version.
- The inspector's per-version "writing time" shows "—" until active time is tracked in M3.

### Time & statistics (M3)
- **"Previous edit" for active time** is the document's `lastEditedAt` (any content or structural change). Reorganising between bursts of typing therefore counts once typing resumes within 5 minutes; split/merge/move themselves add no time. The very first edit adds nothing.
- An edit after an idle gap adds no seconds but still adds its `wordsAdded` to that day's `DayLog`. Days are local calendar days (`yyyy-MM-dd`) of the edit time.
- **Characters** are grapheme clusters (a decomposed "č" counts once). Line breaks are not counted; "with spaces" counts spaces and tabs; "without spaces" excludes all whitespace. Each final-copy block is trimmed first.
- **Elapsed** counts calendar days since the first edit ("first day", "1 day", "26 days").
- The footer shows only counts until the document's first edit; "writing" time appears from one minute. The with/without spaces choice is remembered app-wide.
- Statistics are cached per version text in the store, so a keystroke recounts only the edited version.

### Final copy (M4)
- **Read mode** is a window state (not saved). The canvas stays alive underneath, so leaving read mode is instant and puts the cursor back where it was. Block and version actions (menus and toolbar) are disabled while reading. A Read Mode toggle is in the toolbar.
- **Export** files end with one newline; an empty final copy exports an empty file. **Copy Final Copy** has no trailing newline. Export panels default to "<title>.md" / "<title>.txt"; an unsaved document is "Untitled".
- **Import** treats whitespace-only lines as blank, normalises CRLF/CR line endings, trims each block and drops empty ones; an empty file gives a document with one empty block. Files are read as UTF-8, else in the encoding macOS detects. The new document opens as an untitled window (it gets its name when first saved).
- **Paste as Blocks** inserts into the focused block's list (active or parked), puts the cursor at the end of the last new block, and is one undo step. Like split and merge it adds no writing time and no `wordsAdded`. Blank clipboard text does nothing.
- The Edit menu's pasteboard group is rebuilt (Cut, Copy, Paste, Paste as Blocks ⇧⌥⌘V, Delete, Select All, then Copy Final Copy ⇧⌥⌘C) to drop "Paste and Match Style".

### Shelf, Trash, notes & labels (M5)
- **Park / unpark** (⇧⌘P) keeps your place (user request, 2026-12-22): parking moves the focus to the block that took its place (after the last block: the one above) without scrolling to the shelf, and a collapsed shelf stays collapsed, also when dropping a block on it. Unparking keeps the focus on the block. Parking the last active block leaves a fresh empty one.
- **Moving a block** with ⇧⌥⌘↑ / ⇧⌥⌘↓ or the menu scrolls the canvas along, just enough to keep the block in view; a block taller than the window follows its cursor line, else its top (user request, 2026-12-22).
- **Canvas shelf:** a quiet "▾ Parked · n" divider below the active blocks; clicking it collapses or expands the shelf (window state, not saved). Parked blocks are drawn at 60 % opacity unless focused. ⌥⌘↑/↓ and ↑/↓ in selection mode continue into the open shelf. The "+" between blocks appears only between active blocks.
- **Drag & drop:** on the canvas a drop below the divider lands in the shelf; in the sidebar rows are dragged within and between Active and Parked (an empty Parked section shows a drop target).
- **Restore** (hover button or context menu on a Trash row) focuses the restored block. If the active list holds only the lone empty placeholder (after everything was trashed), the restored block replaces it.
- **Empty Trash** (Block menu and the Trash header's "Empty…") asks for confirmation and also clears the undo history, so nothing can bring the blocks back.
- **Margin marks:** on the block's first line, left of the block: `[note glyph] [label dot]`. Both give way to the drag handle on hover.
- **Notes** are edited in the inspector (plain text, no spell check); a burst of note typing is one undo step. Labels are set in the inspector or Block ▸ Label (no shortcut). Neither changes edit dates.
- **Unpark returns a block to its original position** (user request, replaces "end of the active blocks"): parking records `parkedFrom` (former index and the active block that was directly above). Unpark (⇧⌘P / menu) puts it back after that block if it is still active, else at the former index (clamped). Dragging still drops at the drop position. `parkedFrom` is an optional field on `Block`, omitted when nil, so no schema change.
- **Sidebar sections** (user request): "Blocks", "Parked" and "Trash", each with a header (chevron · title · count) that opens and closes it. Headers are plain list rows (no section dividers, no pinned header bar). Blocks and Parked start open, Trash starts closed (window state). Dropping a block on the Blocks or Parked header moves it to the end of that list. Emptying (with confirmation): a full-width "Empty Trash…" button below the trashed blocks when the Trash is open, the Trash header's context menu, and Block ▸ Empty Trash…. An open, empty Trash says "Nothing in the Trash".
- **Click to select, click again to edit** (user request, replaces "clicking a block edits it"): the first click on an unfocused block (canvas or sidebar) selects it without a cursor (same state as after Esc). A click on the selected block places the cursor (at the click point in the text, at the end in the padding or sidebar); Return also enters editing. New, split and opened blocks still get the cursor directly.
- Over an unfocused block the pointer is the regular arrow (a click only selects); the I-beam appears once the block is selected or being edited.

### Chapters (2026-12-22, user request)
- **A chapter is a heading in the block list** (`Block.kind == .chapter`; its text is the title). It runs to the next heading; blocks above the first heading belong to no chapter. One level, no sub-chapters. Deleting a heading keeps its blocks: they join the chapter above.
- **New Chapter** (⇧⌘Return, Block menu, toolbar): the chapter starts at the focused block; when typing at the end of a block, below it; with no focus or on the shelf, at the end. A heading left without a title disappears, like any empty block.
- **Titles** are one line (pasted line breaks become spaces). Return in a title goes to the chapter's first block, created if there is none. ⌘Return splits a title: the rest becomes a text block. Titles have versions with a reference, a label and a note, like any block (versions added 2026-12-22, user request); they can't be parked, merged or duplicated. The outline shows the title's version when there are several.
- **Moving a heading moves the whole chapter** (canvas and outline drags, ⇧⌥⌘↑ / ⇧⌥⌘↓), always to a chapter boundary, so it never takes over another chapter's blocks or the text above the first heading. A text block moves across headings one step at a time.
- **Look:** the title is set in the text font at 1.5× size in the bold weight, on the page without a block background (white with outline when focused), with extra space above.
- **Outline:** chapters are bold rows with a chevron and block count, their blocks indented below; closing one is window state. A closed chapter is highlighted when it holds the focus; dropping right below its heading puts a block at its end.
- **Final copy:** titles appear in read mode, plain text and Markdown (`## Title`). Titles count in words and characters, not in blocks or versions, even when a title has several. The inspector shows a chapter's blocks and words.
- **Import and Paste as Blocks:** `# Title` and `## Title` lines become chapters; deeper headings stay text. On the shelf they become ordinary blocks.
- **Floating title:** once a chapter's heading has scrolled out of view, its title fades in at the top of the left margin (12 pt, faint, right-aligned to the blocks), stands still while the chapter's text moves past, and is pushed out by the chapter's last block. It follows what is on screen, not the cursor. Clicking it scrolls back to the heading; the cursor stays. Nothing shows above the first chapter. In documents with chapters the left margin is always at least 136 pt (a narrow window moves the column off centre, Full width leaves it free); long titles wrap, at most five lines. Focus mode dims it.
- **Show only one chapter** (⌥⌘F, View menu; the eye button at the right end of a heading and on its outline row): the canvas shows just that chapter, without the shelf. Window state, not saved, no undo step; read mode, export and statistics still cover the whole document. ⌥⌘F again, the filled eye, or "Show Whole Document" below the last block brings everything back at the same place. Navigation, moving and canvas drops stay inside the chapter. Going to a block elsewhere (outline, find, undo) shows that block's chapter instead, or the whole document if it has none. Deleting the heading ends it.
- **File format 2** adds the optional `kind`. Documents without chapters are still written as format 1, so older app versions can edit them; ones with chapters open read-only there.

### AI access (2026-12-22, user request)

- **Settings ▸ AI Access ▸ "Let AI apps read open documents"**, off by default. While on, connected AI apps on this Mac can read the documents open in Blockwriter, and the footer says "AI can read". First called "Claude access"; renamed the same day because any app that can start a local MCP server can use it. Tried with Claude Desktop only.
- **What the AI app gets:** the list of open documents; a document's chapters and blocks with their current text, unsaved changes included, in parts of about 50,000 characters; all versions of a block or chapter title; which block is selected or being edited, and the text marked in it (`read_selection`; without a document id, the frontmost document); parked blocks only when asked for. Never the private notes or the Trash.
- **AI versions and blocks: "Let AI apps add versions and blocks"**, a separate switch, off by default, only together with reading; the footer then says "AI can add text". The AI app can add new versions of blocks, and new blocks, and nothing else: it can't replace, delete or move anything. Chapter titles work the same way; line breaks in a new title become spaces.
  - An AI version is based on the version the AI read, becomes current, and is marked **AI** (`Version.author = "ai"`, left out for the user's own versions) in the margin (always visible, not only on hover), outline, version menu and inspector. The mark stays when the user edits the version, and goes away once the version is kept; the inspector and version menu keep saying AI.
  - The user's text stays as the version before. It shows as the reference like for any other version: by default only while the block is edited, not while it is only selected (user request).
  - One request = one undo step, however many blocks. Undo with nothing focused no longer starts editing the first block.
  - Every block is read with a `rev`; a change is refused if the text or the chosen version is different by then. Blocks that can't be changed are skipped and reported, the rest are added.
  - For adding accents only, the AI app can ask for a strict check: a block where anything besides accents changed is refused.
  - AI versions don't count as writing: no writing time, no daily words, not in "Written in total", and "Last edit" stays the user's own.
  - **New blocks** (`add_blocks`): the text is split like Paste as Blocks (blank line = new block, `## Title` = chapter) and goes after or before a given block, or to the end. One request = one undo step; the focus stays. The margin and outline show **AI new**; Reject moves the block to the Trash. The empty block of a new document gives way. On the shelf a title becomes an ordinary block.
- **Checking AI versions** (user request): keep or reject each in the margin. (It replaced a bar like the find bar, same day: that looked like search, and it had to be closed and found again.)
  - An unchecked AI version shows **AI v2 ✓ ✕** in the block's margin, always visible, in place of the version arrows. After the decision the margin shows a quiet `‹ v2 ✓ ›` or `v1 ✕` until the document is closed (`DocumentStore.aiDecisions`, not saved); undo and switching versions take it away.
  - **✓ Keep** (⌥⌘K): the version counts as checked (`Version.isReviewed`, saved), so "AI" in the margin and outline always means "not checked yet". **✕ Reject** (⌥⌘⌫): the AI version is removed, with any edits made to it, and the version it was made from is shown. Each is one undo step and leaves the focus where it is. Both are in the version menus too, with Keep All AI Changes (one step).
  - While its block is selected or edited, the words an unchecked AI version added or changed are marked yellow; in the original below it (while editing) the words that are gone are crossed out, so yellow always means new (user request). The reference follows the usual settings. Words are compared whole, punctuation separately. If most of the text differs (a translation), nothing is marked, except when only accents changed.
  - ⌥⌘→ / ⌥⌘← select the next / previous block to check. The footer shows how many are left; a click goes to the next.
  - Editing an AI version doesn't decide it. Switching back to one's own version by hand does: only versions being shown need checking.
- **How:** an MCP server. The AI app starts the helper `Blockwriter.app/Contents/Helpers/blockwriter-mcp`, which passes requests to the running app over a Unix socket in the app's sandbox container (only the same macOS user can connect). The app keeps having no network access. Nothing listens while the setting is off.
- **Connecting other apps:** "Copy Setup" copies the usual `mcpServers` entry with the helper's path.
- **Connecting Claude:** "Add to Claude Desktop…" opens the bundled extension `Blockwriter.mcpb`. It only holds a script that finds Blockwriter and starts the helper inside it, so app updates need no new extension. Blockwriter should be in the Applications folder.
- No third-party libraries: the small part of MCP needed is written by hand and speaks the 2026-07-28 protocol and the older ones with a handshake.

### Window size (2026-12-22, user request)

- New and opened documents use the size of the last used document window (remembered when a window is resized by hand or closed, not in full screen); 1140 × 760 the first time. Before, windows opened at the minimum size (620 × 420).

### Available shortcuts (2026-12-22, user request)
- A small floating panel in the bottom left corner of the page (first on the right, where it could cover the ✓ ✕ of AI changes), for learning the shortcuts: one per line, only those that do something right now. It follows the state: nothing focused, block selected or being edited, chapter title selected or being edited, find open, read mode, one chapter shown, focus mode, read-only. Shortcuts without effect are left out (e.g. ⌘← → with a single version).
- ⇧⌘K turns it on and off (also View ▸ Show Available Shortcuts and Settings ▸ Editor); app-wide, remembered, on by default. Its last line says how to hide it; while it is hidden, the footer shows "Shortcuts ⇧⌘K" next to the save status (a click shows the panel too). It floats over the page, so in a narrow window it can cover text; clicks and scrolling go through it. (It replaced a line below the footer, same day.)
- **When a shortcut is added or changed, update `ShortcutHints`.**

### Writing tools (M5b)
- **⌘B / ⌘I** (Format menu) toggle `**` / `*` around the selection: whitespace stays outside the markers; markers just outside or just inside the selection are removed; `*` runs are read by length so bold and italic combine (`***x***`); an empty selection inserts an empty pair with the cursor inside (or removes one); a multi-line selection wraps each line. One undo step. Only while editing a block.
- **Focus mode** (⇧⌘F, View menu, toolbar "scope" toggle) dims every block except the focused one (and the one holding the current find match) to 30 %, with a short fade. The sidebar and inspector are hidden; if they were open, they float back over the canvas while the pointer is at the window edge. The footer is hidden too (not in §5.16). The "+" between blocks is off. Saved per document like Hide All References, so toggling it is undoable. With no focused block nothing is dimmed.
- **Typewriter scrolling** (View menu toggle, app-wide) keeps the cursor line centred; the canvas gets half a window of space above the first and below the last block so every line can be centred.
- **Find** (Edit ▸ Find: ⌘F, ⌘G, ⇧⌘G) is a custom floating bar at the top of the canvas (not the system find bar, which is per text view). It searches the current versions of active and parked blocks, case- and diacritic-insensitive. All matches get a soft highlight, the current one a stronger one; the count reads "4 of 12" / "12 matches" / "No matches". Return = next, ⇧Return = previous, Esc or Done closes the bar and selects the current match in its block. The first Next starts from the cursor. ⌘F with a short one-line selection pre-fills the field. Matches update live while typing. The Edit menu's system Find, Spelling and Substitutions items are removed.
- **Text size** ⌘+ / ⌘− in 1 pt steps (12–24), ⌘0 back to 15; **Typeface** picker (Sans / Serif / Mono) in the View menu. Both app-wide.
- **Rendered-only bold and italic** (user request, replaces "markers stay visible in faint ink" in §5.12): the `**` / `*` / `_` markers stay in the text (files, export and statistics are unchanged) but are drawn invisibly; only the bold/italic shows. Editing rules keep this predictable: arrow keys pass hidden markers as if they weren't there and clicks never land inside one; Backspace/Delete next to hidden markers delete the visible character beyond them; deleting all of a span's text also removes its markers; edits that cover part of a span keep its markers; Return inside a bold/italic run closes and reopens the markers around the line break. ⌘B / ⌘I with the caret inside a word toggle the whole word. **View ▸ Show Markdown Markers** (app-wide, off by default) brings back the faint visible markers.
- **Esc twice**: the first Esc leaves editing (block stays selected), a second Esc clears the focus entirely (no block selected), like clicking outside the blocks.
- **Editor bar** (user request, replaces the block/version/view buttons in the window toolbar): a slim, borderless bar at the top of the editing area holds New Block, Split, Merge, Trash · Versions menu · Focus Mode, Read Mode, Inspector. It spans only the editing area, so it never straddles the side panels. The window toolbar keeps only the sidebar toggle. In focus mode the bar fades to 30 % until the pointer is over it.
- **Apple Notes–style window** (user request; replaces the custom sidebar · canvas · inspector layout and the in-canvas editor bar): a native `NavigationSplitView` (sidebar · editing area) with a native `.inspector` column. Each column owns its part of the toolbar: the sidebar toggle sits over the sidebar; over the editing area the actions are grouped in capsules (New Block, Split, Merge, Trash · Versions · Focus Mode, Read Mode, Inspector). The sidebar and inspector use the native macOS materials instead of the `paperSunken` colour; the editing area keeps `paper`. The footer spans only the editing area. Focus mode hides both columns (they still peek from the window edges, drawn on `paperSunken`).
- **Inspector versions collapsed** (user request): the Block section shows the current version's full card; the other versions sit in a "N other versions" disclosure (closed by default, remembered app-wide), one line each (number, words, "from vN", reference tag). Clicking a line makes that version current.
- **Name: Blockwriter** (user decision). Bundle ID `com.emildrahos.blockwriter`, document type `com.emildrahos.blockwriter.document`, extension `.blockwriter` (replaces the placeholders `com.placeholder.writingapp` / `.writing`). Documents saved with the old `.writing` extension still open (imported legacy type) and are saved in place in the same format. The model package keeps its internal name `WritingCore`. The new bundle ID means a new sandbox container, so app preferences (typeface, size, typewriter, markers) start from defaults once.
- **Undoing typing restores the text, not the history**: edit timestamps, active writing time and the daily log keep the edit that was undone (the time was really spent writing). Structural undo restores the whole document snapshot, timestamps included.
- **End-to-end acceptance test** (`BlockwriterTests/EndToEndTests.swift`) runs the §10 "definition of done" scenario through the store, canvas, read mode, Markdown export and a real save to a `.blockwriter` package and reopen. The keyboard-only part is checked by hand.
- **Visual pass:** the paper colour runs up under the toolbar over the editing area (no white title-bar band or hairline), like Notes' page. The inspector's statistics divider spans the panel. Text scrolls up under the toolbar, behind a strip of frosted glass tinted with the paper colour (system material + paper at 78 %) that fades out 22 pt below the toolbar. The glass is invisible while the document is scrolled to the top and fades in once content scrolls under the toolbar (canvas and read mode report this); AppKit's own scroll-edge effect does not apply to the custom canvas (the canvas and read mode extend under the toolbar and paint the strip themselves, so it is paper with or without the side panels; the window background stays the system colour, which full screen shows above the sidebar; the inspector uses the sidebar's material, also running up under the toolbar).
- **Settings window** (Blockwriter ▸ Settings…, ⌘,), app-wide, stored in `UserDefaults`, applied live:
  - *Text*: font (New York, SF Pro, SF Mono, or any installed family under "Other Fonts"; a family that is later uninstalled falls back to SF Pro), size 12–24 pt (slider; ⌘+/⌘−/⌘0 still work), weight Light (default) or Regular (bold is one step heavier: semibold / bold), line spacing Compact 1.3× / Normal 1.5× (default) / Airy 1.75×, block width Narrow ~55 / Medium ~66 (default) / Wide ~80 / Extra Wide ~100 characters (user request, 2026-12-22) / Full (window width minus margins and gutters). A preview shows the result; "Restore Defaults" resets the tab.
  - *Editor*: typewriter scrolling, show Markdown markers (also in the View menu).
  - The View menu's typeface picker is now "Font" (the built-ins, plus the custom family when one is chosen).
  - *Appearance*: theme Warm (default, today's paper) or Neutral (Notes-like greys, graphite accent, system selection colour; the system accent only with the toggle), each with a light and a dark palette; mode Light (default) / Dark / Match System; optional system accent colour. **This reverses "Light mode only" (§1, §6) at the user's request.** Dark palettes are never pure black (warm: brown-grey page, paper-coloured ink). Label colours are the same in every theme. The sidebar and inspector use the native materials, so in dark mode they are the system's dark grey.
- **Default text: Charter, 16 pt** (user decision; replaces SF Pro 15 pt). Applies when no font has been chosen yet and to "Restore Defaults" and ⌘0 (size). If Charter were missing, SF Pro is used.
- **Settings ▸ Editor** also has: *Show previous version* (While editing (default) / When selected / Always / Never; the per-document "Hide All References" still wins) and *Focus mode dimming* (Subtle 55 % / Medium 30 % (default) / Strong 12 % opacity).
- **Full screen:** the toolbar hides with the menu bar (`autoHideToolbar`, requested from the window delegate's full-screen presentation options, the only place AppKit accepts it) and slides back when the pointer reaches the top edge. In full screen AppKit puts the toolbar in a separate strip that content can't draw behind, so with a permanent toolbar the sidebar and inspector would stop below it.
- **Autosave and save status** (user request): `SaveMonitor` checks the window's `NSDocument` (SwiftUI's `Document` is backed by one, autosaving in place) once a second; with unsaved changes and 2 s without edits it saves the file in place as a regular save (`.saveOperation`, like ⌘S, so the title's "Edited" clears too; an autosave would leave it until the next explicit save) (a failed save is retried after 10 s). The footer shows the state on the right: "Saved 12:41", "Unsaved changes", "Saving…", "Not saved yet · ⌘S" (a new document has no file until the first Save; macOS keeps an autosaved copy meanwhile), or "Read-only". The system's own autosave was too infrequent: documents stayed "Edited" for minutes.
- **Safe saving** (2026-12-22, after a review): a save ends the current typing step (text and notes), because registering an undo step is what marks the document unsaved; text typed right after ⌘S used to stay unmarked and could be lost. A failed save shows "Couldn't save · ⌘S" in the footer, with the reason in its tooltip, and is retried every 10 s; a file changed elsewhere is never overwritten silently.
- **Damaged files** are repaired on opening instead of crashing the app: a block without versions gets an empty one, an unknown current version becomes the last one, duplicate ids are renewed.
- **App version** (user request): version 1.0 (v1 of this spec) in `project.yml` (`MARKETING_VERSION`; raise it by hand for notable releases). The build number is the git commit count, and the commit (with "-modified" for uncommitted changes) goes into Info.plist as `BlockwriterCommit`; both are passed by the Makefile. About Blockwriter shows "Version 1.0 (61)" and the commit; `make release` names the zip `Blockwriter-1.0-61.zip`.
- **App icon** (user's own design, 2026-12-22): "Moss and paper", a pencil made of three blocks (paper-coloured eraser, ochre body shifted to the right, pale wooden tip) on moss green, with its own darker colours in dark mode. `Blockwriter/Resources/AppIcon.icon` (Icon Composer format: one SVG per part in one glass group; macOS derives the tinted looks). Open it in Icon Composer to adjust. It replaced three blocks on warm paper.
