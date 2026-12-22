<h1 align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/icon-dark.png">
    <img src="docs/icon.png" width="64" height="64" align="absmiddle" alt="">
  </picture>
  Blockwriter
</h1>

<p align="center"><em>A calm, native Mac writing app for people who write in pieces and rewrite often.</em></p>

![A short story in Blockwriter: chapters in the outline on the left, and a rewritten block with its previous version below it](docs/hero.png)

You write in **blocks**, one thought each. Move them around until the order feels right, and rewrite any of them as often as you like: every **version** is kept. The finished text is simply the version showing in each block, read from top to bottom.

**Small and native:** about 4 MB installed (a 2.6 MB download). It's written in Swift with Apple's own SwiftUI and AppKit: no Electron, no web views, no third-party libraries. It runs in the macOS sandbox without network access, so your writing stays on your Mac unless you let an AI app read it (off by default, see [AI access](#ai-access)).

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

**AI access, if you want it**
- Let the AI app you already use read the open document, suggest new versions of your blocks and add new ones
- Works with Claude and other AI apps that support local MCP servers: Blockwriter has one built in
- You keep or reject every change, and your own text is never overwritten ([more below](#ai-access))

## Download

1. Download the zip from the [latest release](https://github.com/emildrahos/blockwriter/releases/latest) and unzip it.
2. Move Blockwriter to the Applications folder and open it.
3. The app isn't notarized by Apple, so macOS blocks it the first time. Go to System Settings ▸ Privacy & Security, click *Open Anyway* and confirm. This is needed only once per download.

It needs macOS 27 or later on a Mac with Apple silicon.

## Building it yourself

You need Xcode with the macOS 27 SDK, and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
git clone https://github.com/emildrahos/blockwriter.git
cd blockwriter
make run
```

`make release` puts a zipped app in `build/`.

## AI access

Blockwriter has no AI of its own. Instead, it comes with an MCP server, a standard way for AI apps to connect to other programs. You can use Claude or any other AI app on your Mac that can start a local MCP server, and it works with the documents you have open. It's off by default.

**Setting it up**
1. Move Blockwriter to the Applications folder.
2. In Settings ▸ AI Access, turn on *Let AI apps read open documents*.
3. Connect your AI app. This is needed only once.
   - **Claude Desktop:** click *Add to Claude Desktop…* and install the extension.
   - **Other AI apps:** click *Copy Setup* and paste it into the app's MCP settings. Some apps only want the path in it.
4. If the AI app may also change something, turn on *Let AI apps add versions and blocks*.

So far it has been tested with Claude Desktop only.

**What you can ask**
- "What do you think of this paragraph?" The AI app sees which block is selected, and any text marked in it.
- "Add the missing Czech accents, and change nothing else."
- "Translate the second chapter into English."
- "Write another paragraph after this one."

**Checking the changes**
- A changed block gets a new version marked *AI*, and a new block is marked *AI new*. Beside each, ✓ keeps it and ✕ rejects it.
- New words are highlighted. While you edit the block, your original shows below with the removed words crossed out. If most of the text changed, as in a translation, nothing is marked.
- Rejecting a version removes it and brings your text back; a rejected new block goes to the Trash. One ⌘Z takes back everything from one request.
- The footer shows how many changes are left to check. Click it to go to the next one.

**What an AI app can't do**
- Delete, replace or move anything, or change a block you've edited since it read it
- See your private notes or the Trash

What an AI app reads usually goes to the company behind it: to Anthropic with Claude.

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
| Next / previous AI change to check | ⌥⌘→ / ⌥⌘← |
| Keep / reject AI change | ⌥⌘K / ⌥⌘⌫ |
| Focus mode / read mode | ⇧⌘F / ⇧⌘E |
| Copy the finished text | ⇧⌥⌘C |
| Paste as blocks | ⇧⌥⌘V |

## Development

```sh
make build      # generate the Xcode project and build
make run        # build and open the app
make test       # all tests
make core-test  # only the package tests (fast)
make release    # optimised, zipped build in build/
```

`Blockwriter.xcodeproj` is generated from `project.yml` and not committed.

Built with:
- **Swift 6** with strict concurrency checking
- **SwiftUI** for the windows, sidebar, inspector and settings
- **AppKit** and **TextKit 2** for the writing page
- **Swift Testing** for the tests, and **XcodeGen** to generate the project (neither is part of the app)

How the code is organised:

| | |
|---|---|
| `Packages/WritingCore` | The model: documents, blocks, versions and every operation on them, with no UI code |
| `Packages/AILink`, `BlockwriterMCP`, `ClaudeExtension` | The connection to AI apps: an MCP server in a small helper program |
| `Blockwriter/Store` | Connects the model to the app: undo and saving |
| `Blockwriter/Canvas` | The writing page (AppKit, TextKit 2) |
| `Blockwriter/Views` | Sidebar, inspector, footer and settings (SwiftUI) |

More detail:
- [SPEC.md](SPEC.md): how the app should behave, and every decision made along the way
- [BACKLOG.md](BACKLOG.md): what's planned and what's done
- [CLAUDE.md](CLAUDE.md): architecture and conventions

## Built with Claude

This app was built using [Claude](https://claude.com/claude-code), Anthropic's AI model: the code, tests and documentation were written by Claude, directed and tried out by a human.

## License

[MIT](LICENSE): free to use, change and share, as long as the copyright notice stays.
