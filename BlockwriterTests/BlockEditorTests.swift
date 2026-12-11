import AppKit
import Testing
import WritingCore
@testable import Blockwriter

@Suite("Block editor")
@MainActor
struct BlockEditorTests {
    let style = TextStyle(typeface: .sans, size: 15)

    func makeCanvas(_ texts: [String], width: CGFloat = 900) -> CanvasScrollView {
        let clock = ManualClock()
        let blocks = texts.map { Block.withText($0, at: clock.now(), origin: nil) }
        let scroll = CanvasScrollView(frame: NSRect(x: 0, y: 0, width: width, height: 700))
        scroll.canvas.sync(CanvasState(blocks: blocks, focusedBlockID: nil, isEditing: false, focusRequest: nil,
                                       style: style, editable: true))
        scroll.tile()
        return scroll
    }

    @Test func checkersAndSubstitutionsAreOff() {
        let tv = BlockTextView.make()
        #expect(tv.textLayoutManager != nil)              // TextKit 2
        #expect(!tv.isRichText)
        #expect(!tv.allowsUndo)
        #expect(!tv.isContinuousSpellCheckingEnabled)
        #expect(!tv.isGrammarCheckingEnabled)
        #expect(!tv.isAutomaticSpellingCorrectionEnabled)
        #expect(!tv.isAutomaticQuoteSubstitutionEnabled)
        #expect(!tv.isAutomaticDashSubstitutionEnabled)
        #expect(!tv.isAutomaticTextReplacementEnabled)
        #expect(tv.readablePasteboardTypes == [.string])
    }

    @Test func markersAreHiddenAndContentStyled() throws {
        let canvas = makeCanvas(["plain **bold** and *it*"]).canvas
        let storage = try #require(canvas.blockViews[0].textView.textStorage)
        let color = { (i: Int) in storage.attribute(.foregroundColor, at: i, effectiveRange: nil) as? NSColor }
        let font = { (i: Int) in storage.attribute(.font, at: i, effectiveRange: nil) as? NSFont }
        #expect(color(6) == .clear)               // first '*' of **: hidden by default
        #expect(color(8) == Theme.ink)            // 'b'
        #expect(font(8)?.fontDescriptor.symbolicTraits.contains(.bold) == true)
        #expect(font(20)?.fontDescriptor.symbolicTraits.contains(.italic) == true)  // 'i'
        #expect(font(0)?.fontDescriptor.symbolicTraits.contains(.bold) == false)
    }

    @Test func blocksGrowWithText() {
        let canvas = makeCanvas(["One line.", String(repeating: "Many words in a long paragraph. ", count: 30)]).canvas
        let short = canvas.blockViews[0].frame.height
        let long = canvas.blockViews[1].frame.height
        #expect(short > 0)
        #expect(long > short * 4)
        #expect(canvas.blockViews[1].frame.minY > canvas.blockViews[0].frame.maxY)
    }

    @Test func typingRestylesAndRegrows() throws {
        let canvas = makeCanvas(["x"]).canvas
        let block = canvas.blockViews[0]
        let before = block.frame.height
        block.textView.setSelectedRange(NSRange(location: 1, length: 0))
        block.textView.insertText(" *hi*\nsecond line\nthird line", replacementRange: block.textView.selectedRange())
        #expect(block.lastText == "x *hi*\nsecond line\nthird line")
        #expect(block.frame.height > before)
        let color = block.textView.textStorage?.attribute(.foregroundColor, at: 2, effectiveRange: nil) as? NSColor
        #expect(color == .clear)                  // the '*' marker is hidden
    }

    @Test func columnIsCentredAndAbout66Characters() {
        let scroll = makeCanvas(["text"], width: 1400)
        let view = scroll.canvas.blockViews[0]
        #expect(abs(view.textView.convert(view.textView.bounds, to: scroll.canvas).midX - scroll.contentSize.width / 2) <= 1)
        // About 66 average characters of the body font, whatever the size.
        let avg = style.font.pointSize * 0.5
        #expect((avg * 55...avg * 80).contains(view.textView.frame.width))
    }

    /// Renders the canvas to a PNG for visual inspection when RENDER=1.
    /// The app is sandboxed, so the file lands in the container's tmp folder:
    /// ~/Library/Containers/com.emildrahos.blockwriter/Data/tmp/canvas.png
    @Test func renderSnapshot() throws {
        guard ProcessInfo.processInfo.environment["RENDER"] == "1" else { return }
        let dir = FileManager.default.temporaryDirectory.path
        let scroll = makeCanvas([
            "The **first** thought, with *italic* and _underscore italic_ and ***both***. Příliš žluťoučký kůň úpěl ďábelské ódy.",
            "A second block\nwith a second line, and snake_case_name, and 2 * 3 = 6.",
            "Third block.",
        ])
        let window = NSWindow(contentRect: scroll.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = scroll
        window.makeFirstResponder(scroll.canvas.blockViews[0].textView)
        scroll.layoutSubtreeIfNeeded()
        let rep = try #require(scroll.bitmapImageRepForCachingDisplay(in: scroll.bounds))
        scroll.cacheDisplay(in: scroll.bounds, to: rep)
        let png = try #require(rep.representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("canvas.png"))
    }
}
