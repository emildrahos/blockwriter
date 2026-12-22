<h1>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/icon-dark.png">
    <img src="docs/icon.png" width="64" height="64" align="absmiddle" alt="">
  </picture>
  Blockwriter
</h1>

A calm, native Mac writing app for people who think in pieces.

![A short story in Blockwriter: chapters in the outline on the left, and a rewritten block with its previous version below it](docs/hero.png)

You write in **blocks**, one thought each. Move them around until the order feels right, and rewrite any of them as often as you like: every **version** is kept. The finished text is simply the version showing in each block, read from top to bottom.

## Features

**Writing in blocks**
- Reorder, split, merge, duplicate and park blocks from the keyboard or by dragging
- Rewrite a block as a new version, with the previous one shown below it for reference
- Parked blocks stay in the document but out of the finished text; deleted ones wait in the Trash
- Private notes and colour labels on blocks

**Longer texts**
- Chapters, with a collapsible outline
- The current chapter's title stays in the margin while you scroll
- Show only one chapter at a time

**Concentration**
- Focus mode dims everything except the block you're working on
- Read mode shows the finished text as one page
- Typewriter scrolling
- Warm and neutral themes, light and dark; adjustable font, size, line spacing and width

**Your text stays yours**
- Saves automatically shortly after you stop typing
- Bold and italic are plain Markdown; documents are readable JSON inside
- Imports and exports Markdown and plain text
- Word counts and writing time, stored only in the document

## Requirements

- macOS 27 or later on Apple silicon
- To build: Xcode with the macOS 27 SDK, and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)

## Getting started

```sh
git clone https://github.com/emildrahos/blockwriter.git
cd blockwriter
make run
```

To install it, run `make release`, unzip `build/Blockwriter-<version>-<build>.zip` and move the app to Applications. The app isn't notarized, so on another Mac the first launch has to be allowed in System Settings ▸ Privacy & Security ▸ Open Anyway.

## Keyboard shortcuts

Press **⇧⌘K** in the app to show or hide a small panel with the shortcuts available at that moment.

| While editing a block | |
|---|---|
| Split at the cursor, or start a new block at the end | ⌘↩ |
| New blank version / copy as new version | ⌥⌘N / ⇧⌥⌘N |
| Previous / next version | ⌥⌘[ / ⌥⌘] |
| Previous / next block | ⌥⌘↑ / ⌥⌘↓ |
| Bold / italic | ⌘B / ⌘I |
| Stop editing, keep the block selected | esc |

| With a block selected | |
|---|---|
| Edit | ↩ |
| Select another block | ↑ / ↓ |
| Previous / next version | ⌘← / ⌘→ |
| Move the block up / down | ⌘↑ / ⌘↓ |
| Move to the Trash | ⌫ |

| Either way | |
|---|---|
| Move the block up / down (also while editing) | ⇧⌥⌘↑ / ⇧⌥⌘↓ |
| Duplicate / merge with the next block | ⌘D / ⇧⌘J |
| Park or unpark | ⇧⌘P |
| New chapter | ⇧⌘↩ |
| Show only this chapter | ⌥⌘F |
| Focus mode / read mode | ⇧⌘F / ⇧⌘E |
| Copy the finished text | ⇧⌥⌘C |
| Paste as blocks | ⇧⌥⌘V |

## Development

```sh
make build      # generate the Xcode project and build
make run        # build and open the app
make test       # all tests
make core-test  # only the model tests (fast)
make release    # optimised, zipped build in build/
```

`Blockwriter.xcodeproj` is generated from `project.yml` and not committed.

Written in Swift 6 with SwiftUI and AppKit, without third-party dependencies:

| | |
|---|---|
| `Packages/WritingCore` | The model: documents, blocks, versions and every operation on them, with no UI code |
| `Blockwriter/Store` | Connects the model to the app: undo and saving |
| `Blockwriter/Canvas` | The writing page (AppKit, TextKit 2) |
| `Blockwriter/Views` | Sidebar, inspector, footer and settings (SwiftUI) |

More detail:
- [SPEC.md](SPEC.md): how the app should behave, and every decision made along the way
- [BACKLOG.md](BACKLOG.md): what's planned and what's done
- [CLAUDE.md](CLAUDE.md): architecture and conventions
