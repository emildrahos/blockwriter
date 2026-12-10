# WritingApp

Native macOS writing app (SwiftUI + AppKit, macOS 27+, Swift 6 strict concurrency).
**SPEC.md is the source of truth.** §11 records every agreed decision and deviation; add new ones there.

## Commands

```sh
make gen        # regenerate WritingApp.xcodeproj from project.yml (XcodeGen; the .xcodeproj is not committed)
make build      # gen + xcodebuild Debug build into build/DerivedData
make run        # build, quit any running copy, open the app
make test       # all tests via xcodebuild: WritingCoreTests (package) + WritingAppTests (hosted)
make core-test  # fast loop: `swift test` on the pure model package only
make clean
```

Render the canvas offscreen for a visual check (no screen access needed):
```sh
TEST_RUNNER_RENDER=1 xcodebuild -project WritingApp.xcodeproj -scheme WritingApp \
  -destination 'platform=macOS' -derivedDataPath build/DerivedData test
# → ~/Library/Containers/com.placeholder.writingapp/Data/tmp/canvas.png (the app is sandboxed)
```

The CoreSimulator "out of date" and `linkd.autoShortcut` log lines during xcodebuild are harmless noise.

## Architecture (SPEC §8)

Three layers; dependencies only point downwards.

1. **Model — `Packages/WritingCore`** (local SwiftPM package, no AppKit/SwiftUI).
   - `Model/` value types from SPEC §3 (`WritingDocument`, `Block`, `Version`, …), all `Codable, Sendable, Equatable`.
   - `Operations/` every document operation as a `mutating func` on `WritingDocument` (text edits, later split/merge/versions/parking/trash/…).
   - `Text/` `MarkdownScanner` (emphasis spans as UTF-16 `NSRange`s, `stripMarkers`), later stats.
   - `IO/` `DocumentCoding` (deterministic JSON, ms-exact ISO-8601 UTC dates, schema check + `Migrations`), `DocumentPackage` (`.writing` directory wrapper with `document.json`).
   - Time always comes from an injected `WallClock` (`SystemClock`, `ManualClock` for tests). Dates are normalised to whole milliseconds so they round-trip exactly.
2. **Store — `WritingApp/Store/DocumentStore.swift`**: `@Observable` class conforming to SwiftUI's macOS 27 `Document` protocol (replaces the deprecated `ReferenceFileDocument`). Applies model operations, owns **all undo** (text views have `allowsUndo = false`), and registering undo is what marks the document dirty and triggers autosave. Read-only when the file's schema is newer (`newerSchemaVersion`); its writer refuses to save then.
3. **Views — `WritingApp/`**
   - `Canvas/` AppKit: `CanvasScrollView` → `CanvasDocumentView` (flipped, manual vertical layout in a centred ~66-char column) → one `BlockView` per block → `BlockTextView` (TextKit 2 `NSTextView`). `MarkdownStyler` restyles a block's storage in `willProcessEditing`. Only the edited block is re-measured; others are just repositioned.
   - `CanvasRepresentable` bridges to SwiftUI; `updateNSView` diffs the model into views (`sync`).
   - `Views/` SwiftUI chrome (window content; later sidebar, inspector, footer, read mode).
   - `Design/` `Theme` colour tokens (§6), `Typography` (`Preferences` = app-wide typeface/size/typewriter; `TextStyle`).

## Conventions

- Every model operation gets unit tests in `Packages/WritingCore/Tests` (Swift Testing). Inject `ManualClock`; never call `Date()` in the model.
- `#expect` can't wrap a `mutating` call — assign the result to a `let` first.
- App target uses default `MainActor` isolation; requirements called off-main (document reader/writer, `UTType` statics) are explicitly `nonisolated`.
- Structural actions = one undo step each (snapshot-based, M1+). Typing is coalesced per block/version (2 s pause or a new line breaks the group).
- No third-party dependencies. Light mode only. No spell check / substitutions anywhere.
- After each milestone: `make test`, update this file if architecture changed, commit, stop for review.
