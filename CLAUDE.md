# Blockwriter

Native macOS writing app (SwiftUI + AppKit, macOS 27+, Swift 6 strict concurrency).
**SPEC.md is the source of truth.** §11 records every agreed decision and deviation; add new ones there.
**BACKLOG.md holds everything not built yet.** Keep it updated: add ideas as they come up, and move items to Done (with the date) in the same commit that ships them.

## Commands

```sh
make gen        # regenerate Blockwriter.xcodeproj from project.yml (XcodeGen; the .xcodeproj is not committed)
make build      # gen + xcodebuild Debug build into build/DerivedData
make run        # build, quit any running copy, open the app
make test       # all tests via xcodebuild: WritingCoreTests (package) + BlockwriterTests (hosted)
make core-test  # fast loop: `swift test` on the two packages (model, AI link)
make release   # Release build → build/Blockwriter-<version>-<build>.zip (Apple silicon, ad-hoc signed, not notarized: on another Mac, Open Anyway in Privacy & Security on first launch)
make clean
```

App icon: `Blockwriter/Resources/AppIcon.icon` (Icon Composer; edit there or its SVGs in `Assets/`), compiled by actool via `ASSETCATALOG_COMPILER_APPICON_NAME`. macOS caches icons by the app folder's date, which incremental builds don't change, so the Makefile `touch`es the built app.

Versioning: `MARKETING_VERSION` in project.yml (by hand); build number = commit count and the commit hash are passed by the Makefile (`AppVersion`, shown in About Blockwriter). Builds from Xcode itself show build 0 / commit "local".

Render the canvas offscreen for a visual check (no screen access needed):
```sh
TEST_RUNNER_RENDER=1 xcodebuild -project Blockwriter.xcodeproj -scheme Blockwriter \
  -destination 'platform=macOS' -derivedDataPath build/DerivedData test
# → ~/Library/Containers/com.emildrahos.blockwriter/Data/tmp/canvas.png (the app is sandboxed)
```

The CoreSimulator "out of date" and `linkd.autoShortcut` log lines during xcodebuild are harmless noise.

## Architecture (SPEC §8)

Three layers; dependencies only point downwards.

1. **Model — `Packages/WritingCore`** (local SwiftPM package, no AppKit/SwiftUI).
   - `Model/` value types from SPEC §3 (`WritingDocument`, `Block`, `Version`, …), all `Codable, Sendable, Equatable`.
   - `Operations/` every document operation as a `mutating func` on `WritingDocument` (text edits, split/merge, versions, import/paste/export, parking, trash restore/empty, notes & labels, chapters).
   - Chapters (`Operations/Chapters.swift`): a heading is a `Block` with `kind == .chapter` in `blocks`; its chapter runs to the next heading. The model guards the rules (no park/merge/duplicate; `moveBlock` moves the whole chapter to a boundary). In views check `block.isChapter`; `TextStyle.chapterHeading` is its style, `Outline` (SidebarView) maps outline rows to block indices. Files are written as schema 1 unless they contain chapters.
   - `Text/` `MarkdownScanner` (emphasis spans as UTF-16 `NSRange`s, `stripMarkers`), `TextStats` (word/character counts), `Statistics.swift` (final copy, `DocumentStatistics` with a pluggable per-version counter).
   - Active time & daily log are applied inside `setCurrentText` (`ActiveTime.idleThreshold` = 300 s; pass `timeZone:` in tests).
   - `IO/` `DocumentCoding` (deterministic JSON, ms-exact ISO-8601 UTC dates, schema check + `Migrations`, then `repaired()` restores the invariants of damaged files), `DocumentPackage` (`.blockwriter` directory wrapper (legacy `.writing` still opens) with `document.json`).
   - Time always comes from an injected `WallClock` (`SystemClock`, `ManualClock` for tests). Dates are normalised to whole milliseconds so they round-trip exactly.
   - `Operations/AIVersions.swift`: `addAIVersions` (checks `Version.revision`, optional accents-only check, one outcome per request; doesn't count as writing).
   - `Operations/AIBlocks.swift`: `addAIBlocks` (new blocks from an AI app; `Block.isNewFromAI`).
   - `Operations/AIReview.swift` (`blocksToReview`, keep / reject) and `Text/TextDiff.swift` (changed words, bounded cost). In the app: "Checking AI versions" in `DocumentStore`, ✓ ✕ drawn by `VersionControlView`, marked words via `CanvasState.review`.
   - `Text/Reading.swift`: the document as text for AI apps (short block ids, `rev` per block, parts), without notes and Trash.
2. **AI access (SPEC §11)**, beside the layers: `Packages/AILink` (`MCPServer` = JSON-RPC over stdio, both protocol eras; `LinkSocket` / `LinkListener` = Unix socket; `ToolCall`, `Tools`) is linked by the app and compiled straight into the helper tool `BlockwriterMCP` (→ `Contents/Helpers/blockwriter-mcp`, a single unsandboxed file that must work while the app isn't running). `App/AIAccess.swift` listens while `Preferences.allowsAIAccess` is on (stored as `allowsClaudeAccess`, its first name) and answers from the open `DocumentStore`s (registered by `SaveMonitorView`). `ClaudeExtension/` is zipped into `Resources/Blockwriter.mcpb` by a build phase. Tests use their own socket path, never the real one (a running copy may use it). Try the real app without changing settings: `open -n -a <app> <doc> --args -allowsClaudeAccess YES`.
3. **Store — `Blockwriter/Store/DocumentStore.swift`**: `@Observable` class conforming to SwiftUI's macOS 27 `Document` protocol (replaces the deprecated `ReferenceFileDocument`). Applies model operations, owns **all undo** (text views have `allowsUndo = false`), and registering undo is what marks the document dirty (the save itself is `SaveMonitor`'s, below). Read-only when the file's schema is newer (`newerSchemaVersion`); its writer refuses to save then.
   - `Store/SaveMonitor.swift`: autosave + footer save status. Polls the window's `NSDocument` (`windowController.document`, class `URLPlatformDocument`, autosaves in place) every second and calls `save(to:ofType:for: .saveOperation)` (a real save, so the title's "Edited" clears) after 2 s without changes (`DocumentStore.lastChangeAt`, set in `document`'s `didSet`). It publishes `DocumentStore.saveStatus` for the footer; `SaveMonitorView` (a background probe in `DocumentWindow`) finds the `NSDocument` and starts it. Tests drive `tick(now:)` with a `FakeDocument`. `DocumentStore.snapshot` ends the typing and note groups: only registering undo marks the document unsaved, so edits after a save must start a new step.
4. **Views — `Blockwriter/`**
   - Editor state in the store: `focusedBlockID` + `isEditing` (Esc = block selected, not editing), `selection` (unobserved), and one-shot `focusRequest`s the canvas applies (async, after the SwiftUI update). The canvas reports real focus changes back via `focusDidChange`, which also applies the empty-block rule.
   - Structural actions go through `perform(_:)`: snapshot of the whole `WritingDocument` + focus → one undo step. Typing undo restores a single version's text.
   - `Canvas/` AppKit: `CanvasScrollView` → `CanvasDocumentView` (flipped, manual vertical layout in a centred ~66-char column) → one `BlockView` per block → `BlockTextView` (TextKit 2 `NSTextView`). `MarkdownStyler` restyles a block's storage in `willProcessEditing`; markers are hidden (tiny clear font) unless `TextStyle.showsMarkers`. `HiddenMarkers` (core) holds the cursor/edit rules; `BlockView` applies them in `willChangeSelection…`, `shouldChangeTextIn` and `doCommandBy` (delete). Only the edited block is re-measured; others are just repositioned.
   - `CanvasRepresentable` bridges to SwiftUI; `updateNSView` diffs the model into views (`sync`).
   - `BlockView`: drag handle in the left gutter (hover; the canvas sets `isHovered` from the pointer position for all blocks, no per-block tracking areas), `VersionControlView` (`‹ v2 / 3 ›`, menu from `VersionMenu`) in the right gutter, reference text (`referenceTextView`, read-only) below a dashed separator, shown per `Preferences.referenceDisplay` (default: while editing). The canvas builds a `BlockPresentation` per block from the model; only text changes skip the chrome update.
   - The canvas shows active blocks, then the `ShelfHeaderView` divider and the parked blocks (`activeViews` / `parkedViews`); drops resolve to `(BlockList, index)`. Margin marks (label dot, note glyph) are drawn by `BlockView`.
   - Chapters on the canvas: `FloatingChapterTitle` is a subview of `CanvasScrollView` (not of the scrolled canvas), placed by `CanvasDocumentView.updateFloatingTitle` on every clip-bounds change and relayout. One-chapter view: `DocumentStore.shownChapterID` / `shownChapterRange`; the canvas then gets only `canvasBlocks` / `canvasParked`, so canvas indices are offset by `firstIndex` from document indices. `requestFocus` leaves the shown chapter when the target is outside it.
   - Other block actions: block, version and view actions are grouped toolbar items over the editing area (`DocumentWindow.toolbarContent`); the "+" between blocks and the drop indicator are owned by `CanvasDocumentView`. Reorders animate; inserts/removals snap.
   - Writing tools: `Emphasis.toggle` (core, ⌘B/⌘I), focus mode (`BlockView.isDimmedByFocusMode`, opacity from `Preferences.focusDimming`, `EdgePeek` panels in `DocumentWindow`), typewriter scrolling (`CanvasDocumentView.centerCaret`, extra top/bottom inset), find (`WritingDocument.findMatches`, store `findMatches` cached per block text, `Views/FindBar.swift`, highlights as TextKit 2 rendering attributes via `BlockView.setFindHighlights`, which must call `BlockTextView.redrawText()`: attributes alone don't redraw text already on screen, `FindReveal` one-shot scroll).
   - `Canvas/ReadModeView.swift`: read mode, one non-editable `NSTextView` rendering `finalCopyItems` with markers removed; shown over the (hidden, still alive) canvas.
   - `App/FileTransfer.swift`: save/open panels for export and import. Import hands its `WritingDocument` to `PendingImport`, then calls SwiftUI's `newDocument(contentType:)`; `makeDocument` picks it up.
   - `Views/` SwiftUI chrome: `DocumentWindow` (Notes-style `NavigationSplitView` + `.inspector`, per-column toolbar; the canvas extends under the toolbar and paints that strip (don't paint the window background: full screen shows it above the sidebar), `ScrollEdgeGlass` frosts the toolbar strip only while the scroll views report content under it via `ReportsScrollUnderToolbar`; the inspector's background is `PanelMaterial` (sidebar `NSVisualEffectView`). Full screen: `FullScreenToolbarHider` adds `.autoHideToolbar` by adding/wrapping `window(_:willUseFullScreenPresentationOptions:)` on SwiftUI's window-delegate class (runtime patch; setting `NSApp.presentationOptions` directly is ignored), because AppKit's separate full-screen toolbar strip would otherwise cover the panels' tops), `SidebarView` (outline, Parked, Trash; `onMove` reorder), `InspectorView` (versions of the focused block, reference settings, document statistics), `FooterView` (one-line stats, save status on the right; `FooterText` holds the wording), `WindowSizeKeeper` (remembers the window size in `Preferences.windowSize`, read by the scene's `defaultSize`), `ShortcutHintsPanel` (floating panel of currently available shortcuts over the page, ⇧⌘K; `ShortcutHints.current(store)` picks them, keep it in step with `Commands.swift` and the canvas `keyDown`). `DocumentStore.statistics` caches counts per version text, `outlineTitle(_:)` titles per block text (never call `Block.outlineTitle` for every block in a view). `App/Commands.swift` = menus, using `@FocusedValue(\.documentStore)`.
   - `Design/` `Theme` colour tokens (§6): dynamic `NSColor`s resolved from `Palette.of(Theme.family, dark:)` at draw time (Warm/Neutral × light/dark); the SwiftUI `Color` tokens read `Preferences.themeFamily` so views re-render, and each needs its own `NSColor` name (same name = equal, SwiftUI then skips the update); `TextStyle` carries the theme so the canvas restyles on a theme change; layer colours (`cgColor`) must be re-resolved in `viewDidChangeEffectiveAppearance`. `Typography` (`Preferences` = app-wide font/custom family, size, weight, line spacing, block width, typewriter, markers; `TextStyle` builds fonts and metrics from them). `Views/SettingsView.swift` = the Settings scene (Text, Appearance, Editor tabs).

## Conventions

- Every model operation gets unit tests in `Packages/WritingCore/Tests` (Swift Testing). Inject `ManualClock`; never call `Date()` in the model.
- `#expect`/`#require` can't wrap a `mutating` call — assign the result to a `let` first.
- Hosted tests run inside the real app; `Preferences.defaults` switches to an emptied test suite there, so tests may change preferences freely. Use `TestSupport.state(store)` to build a `CanvasState` and tweak editor settings per test.
- App tests: `TestSupport.store(…)` gives an undo manager with `groupsByEvent = false`; wrap each action in `TestSupport.step(undo) { … }`. When typing through real text views, pass `groupsByEvent: true` (like the app).
- Drive text views in tests with `textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))` etc. — calling `insertNewline(nil)` directly bypasses the delegate's `doCommandBy` hooks.
- Menus in tests: don't call `NSMenu.performActionForItem` (hangs in the test host); run the item's `MenuAction` inside `TestSupport.step`.
- Never rely on `DispatchQueue.main.async` / `Task.sleep` in store logic that tests must observe: the hosted test runner doesn't drain the main queue between awaits. Canvas focus requests are async on purpose (outside SwiftUI updates); the store itself stays synchronous.
- App target uses default `MainActor` isolation; requirements called off-main (document reader/writer, `UTType` statics) are explicitly `nonisolated`.
- Structural actions = one undo step each (snapshot-based, M1+). Typing is coalesced per block/version (2 s pause or a new line breaks the group).
- No third-party dependencies. Light and dark themes: never hard-code colours, use `Theme`/`Color` tokens. No spell check / substitutions anywhere.
- After each milestone: `make test`, update this file if architecture changed, commit, stop for review.
