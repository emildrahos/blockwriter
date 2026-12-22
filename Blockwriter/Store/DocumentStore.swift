import AppKit
import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers
import WritingCore

extension UTType {
    nonisolated static let blockwriterDocument = UTType(exportedAs: "com.emildrahos.blockwriter.document", conformingTo: .package)
    /// Documents saved before the app was named Blockwriter (`.writing`); read and saved in place.
    nonisolated static let legacyWritingDocument = UTType(importedAs: "com.placeholder.writingapp.document", conformingTo: .package)
}

/// Where the editor focus is (or should go).
struct FocusTarget: Equatable {
    var blockID: UUID
    /// UTF-16 selection inside the block; `nil` = end of text.
    var selection: NSRange?
    /// `true` = cursor in the text; `false` = block selected for block-level shortcuts (after Esc).
    var editing: Bool = true
}

/// A one-shot request for the canvas to scroll a find match into view.
struct FindReveal: Equatable {
    let token = UUID()
    var match: FindMatch
}

/// An unchecked AI version's block, the text it was made from, and the differing words.
struct ReviewComparison: Equatable {
    var blockID: UUID
    var baseText: String
    var diff: TextDiff
}

/// An AI version kept or rejected, and the version shown since.
struct AIDecision: Equatable {
    var versionID: UUID
    var isKept: Bool
}

/// A one-shot request for the canvas to keep a block that just moved in view.
struct MoveReveal: Equatable {
    let token = UUID()
    var blockID: UUID
}

/// A one-shot request for the canvas to move focus. The token makes repeated
/// requests for the same target distinguishable.
struct FocusRequest: Equatable {
    let token = UUID()
    var target: FocusTarget
    /// Scroll the block into view.
    var reveal: Bool = true
}

/// The store layer (SPEC §8): owns the document value, applies model
/// operations, registers undo (which also drives autosave) and exposes
/// state to the views.
@Observable
final class DocumentStore: Document {
    nonisolated static let readableContentTypes: [UTType] = [.blockwriterDocument, .legacyWritingDocument]

    private(set) var document: WritingDocument {
        didSet { lastChangeAt = Date() }
    }
    /// When the document last changed (any edit, structure change, undo); autosave waits for a pause.
    @ObservationIgnored private(set) var lastChangeAt = Date.distantPast
    /// How often a file's content was put in. The canvas can appear before the first time, while the
    /// store still holds the empty document it starts with.
    @ObservationIgnored private(set) var loadCount = 0
    /// Set when the file was written by a newer app; the document is then read-only.
    private(set) var newerSchemaVersion: Int?

    var isReadOnly: Bool { newerSchemaVersion != nil }

    // MARK: Editor state (not saved)

    /// The focused block: being edited, or selected after Esc.
    private(set) var focusedBlockID: UUID?
    private(set) var isEditing = false
    private(set) var focusRequest: FocusRequest?
    /// One-shot: the canvas scrolls along with a block moved from the keyboard or menu.
    private(set) var moveReveal: MoveReveal?
    /// Where the focus was before it was cleared, so ↑ / ↓ can resume there (SPEC §11).
    /// The index (in canvas order) stands in if the block is gone by then.
    @ObservationIgnored private var lastFocus: (blockID: UUID, index: Int)?
    var showsSidebar = true
    var showsInspector = false
    /// The Parked shelf below the active blocks on the canvas (SPEC §4).
    var showsParkedShelf = true
    /// The heading of the only chapter shown on the canvas, `nil` = the whole document
    /// (window state, not saved; SPEC §11). Read `shownChapterRange` to know if it applies.
    private(set) var shownChapterID: UUID?
    /// Whether the canvas / read mode is scrolled so content passes under the toolbar
    /// (the toolbar glass shows only then). Reported by the scroll views.
    var canvasIsUnderToolbar = false
    var readModeIsUnderToolbar = false
    var contentIsUnderToolbar: Bool { isReadMode ? readModeIsUnderToolbar : canvasIsUnderToolbar }
    /// Read mode (SPEC §5.13): the final copy as one seamless, non-editable text.
    private(set) var isReadMode = false
    /// Shown in the footer; kept up to date by `SaveMonitor`, which also autosaves.
    var saveStatus: SaveStatus = .unknown

    /// Last known selection in the focused block (UTF-16). Updated by the editor on every
    /// selection change, so it is not observed.
    @ObservationIgnored var selection = NSRange(location: 0, length: 0)

    @ObservationIgnored var undoManager: UndoManager?
    @ObservationIgnored let clock: any WallClock
    @ObservationIgnored private weak var fileConfiguration: URLDocumentConfiguration?
    @ObservationIgnored private var typingGroup: TypingGroup?
    @ObservationIgnored private var noteGroup: (blockID: UUID, lastEdit: Date)?

    /// Typing within this many seconds in the same block/version is one undo step.
    static let typingCoalesceInterval: TimeInterval = 2

    private struct TypingGroup {
        var blockID: UUID
        var versionID: UUID
        var lastEdit: Date
        var endsWithNewline: Bool
    }

    init(configuration: URLDocumentConfiguration? = nil, clock: any WallClock = SystemClock(),
         document: WritingDocument? = nil) {
        self.clock = clock
        self.fileConfiguration = configuration
        self.document = document ?? WritingDocument.new(clock: clock)
    }

    /// The document's title: its file name, or "Untitled" before the first save (SPEC §11).
    var title: String {
        fileConfiguration?.fileURL?.deletingPathExtension().lastPathComponent ?? "Untitled"
    }

    // MARK: - Reading & writing (SwiftUI Document, macOS 27)

    nonisolated func reader(configuration: sending ReadConfiguration) -> sending FileWrapperDocumentReader<DecodedDocument> {
        FileWrapperDocumentReader(configuration) { wrapper in
            try DocumentPackage.read(wrapper)
        }
    }

    func apply(snapshot: sending DecodedDocument, previous: sending DecodedDocument?) async throws {
        document = snapshot.document
        loadCount += 1
        newerSchemaVersion = snapshot.newerSchemaVersion
        typingGroup = nil
        noteGroup = nil
        focusedBlockID = nil
        lastFocus = nil
        shownChapterID = nil
        isEditing = false
        aiDecisions = [:]
    }

    func snapshot(contentType: UTType) async throws -> sending DecodedDocument {
        // The next edit starts a new undo step: registering it is what marks the document
        // unsaved again, so typing on into the old step would never be saved.
        typingGroup = nil
        noteGroup = nil
        var copy = document.prunedForSaving()
        if let url = fileConfiguration?.fileURL {
            copy.title = url.deletingPathExtension().lastPathComponent
        }
        return DecodedDocument(document: copy, newerSchemaVersion: newerSchemaVersion)
    }

    nonisolated func writer(configuration: sending WriteConfiguration) -> sending FileWrapperDocumentWriter<DecodedDocument> {
        FileWrapperDocumentWriter(configuration) { snapshot, previous in
            // Never overwrite a file from a newer app version.
            if snapshot.isReadOnly { throw DocumentCodingError.readOnly }
            return try DocumentPackage.makeFileWrapper(snapshot.document, previous: previous)
        }
    }

    // MARK: - Typing

    /// Called by the editor after every user text change in a block's current version.
    func userEditedText(_ text: String, blockID: UUID) {
        guard !isReadOnly, let block = document.block(id: blockID) else { return }
        let versionID = block.currentVersionID
        let oldText = block.currentVersion.text
        guard oldText != text else { return }

        noteGroup = nil
        let now = Date()
        let continues = typingGroup.map {
            $0.blockID == blockID && $0.versionID == versionID
                && now.timeIntervalSince($0.lastEdit) < Self.typingCoalesceInterval
                && !(text.hasSuffix("\n") && !$0.endsWithNewline)   // a new line starts a new undo step
        } ?? false

        if !continues {
            registerTextUndo(blockID: blockID, versionID: versionID, text: oldText)
            undoManager?.setActionName("Typing")
        }
        typingGroup = TypingGroup(blockID: blockID, versionID: versionID, lastEdit: now,
                                  endsWithNewline: text.hasSuffix("\n"))
        document.setCurrentText(text, blockID: blockID, clock: clock)
    }

    /// Ends the current typing undo group (e.g. on cursor jumps or focus changes).
    func breakTypingGroup() {
        typingGroup = nil
    }

    private func registerTextUndo(blockID: UUID, versionID: UUID, text: String) {
        undoManager?.registerUndo(withTarget: self) { store in
            MainActor.assumeIsolated {
                let current = store.document.block(id: blockID)?.version(id: versionID)?.text ?? ""
                store.registerTextUndo(blockID: blockID, versionID: versionID, text: current)
                store.document.restoreText(text, blockID: blockID, versionID: versionID)
                store.typingGroup = nil
                store.noteGroup = nil
                if store.focusedBlockID != blockID {
                    store.requestFocus(FocusTarget(blockID: blockID, selection: nil))
                }
            }
        }
    }

    // MARK: - Structural actions (each one undo step, SPEC §5.18)

    /// Applies a structural change, registering a snapshot undo that also restores focus.
    @discardableResult
    private func perform<R>(_ actionName: String, _ body: (inout WritingDocument) -> R?) -> R? {
        guard !isReadOnly else { return nil }
        let before = document
        let focusBefore = currentFocusTarget
        guard let result = body(&document) else { return nil }
        typingGroup = nil
        noteGroup = nil
        registerSnapshotUndo(document: before, focus: focusBefore, actionName: actionName)
        return result
    }

    private func registerSnapshotUndo(document state: WritingDocument, focus: FocusTarget?, actionName: String) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { store in
            MainActor.assumeIsolated {
                store.registerSnapshotUndo(document: store.document, focus: store.currentFocusTarget, actionName: actionName)
                store.document = state
                store.typingGroup = nil
                store.noteGroup = nil
                if let focus, state.location(of: focus.blockID) != nil {
                    store.requestFocus(focus)
                } else if focus != nil || store.focusedBlockID.map({ state.location(of: $0) == nil }) == true,
                          let first = store.navigationOrder.first {
                    // The focused block is gone. (Nothing focused stays that way.)
                    store.requestFocus(FocusTarget(blockID: first.id, selection: nil))
                }
            }
        }
        undoManager.setActionName(actionName)
    }

    private var currentFocusTarget: FocusTarget? {
        focusedBlockID.map { FocusTarget(blockID: $0, selection: isEditing ? selection : nil, editing: isEditing) }
    }

    /// Splits the focused block at the cursor (or at the end when not editing).
    func splitFocusedBlock() {
        guard let id = focusedBlockID else { return }
        split(blockID: id)
    }

    /// Splits a block at the cursor if it is being edited, else at its end.
    func split(blockID: UUID, at offset: Int? = nil) {
        let length = (document.block(id: blockID)?.currentVersion.text as NSString?)?.length ?? 0
        let cut = offset ?? ((focusedBlockID == blockID && isEditing) ? selection.location : length)
        let clock = clock
        guard let result = perform("Split Block", { $0.split(blockID: blockID, at: cut, clock: clock) }) else { return }
        requestFocus(FocusTarget(blockID: result.newBlockID, selection: NSRange(location: 0, length: 0)))
    }

    func mergeFocusedWithNext() {
        guard let id = focusedBlockID else { return }
        let clock = clock
        guard let result = perform("Merge Blocks", { $0.mergeWithNext(blockID: id, clock: clock) }) else { return }
        requestFocus(FocusTarget(blockID: result.blockID, selection: NSRange(location: result.joinOffset, length: 0)))
    }

    func mergeFocusedWithPrevious() {
        guard let id = focusedBlockID else { return }
        let clock = clock
        guard let result = perform("Merge Blocks", { $0.mergeWithPrevious(blockID: id, clock: clock) }) else { return }
        requestFocus(FocusTarget(blockID: result.blockID, selection: NSRange(location: result.joinOffset, length: 0)))
    }

    /// Inserts an empty block into the active list at `index` and focuses it.
    func insertBlock(at index: Int) {
        let clock = clock
        guard let id = perform("New Block", { $0.insertEmptyBlock(at: index, clock: clock) }) else { return }
        requestFocus(FocusTarget(blockID: id, selection: nil))
    }

    func insertBlockBelowFocused() {
        guard let current = focusedBlockID else {
            insertBlock(at: shownChapterRange?.upperBound ?? document.blocks.count)
            return
        }
        let clock = clock
        guard let id = perform("New Block", { $0.insertEmptyBlock(below: current, clock: clock) }) else { return }
        requestFocus(FocusTarget(blockID: id, selection: nil))
    }

    var isFocusedBlockChapter: Bool { focusedBlock?.isChapter == true }

    /// ⇧⌘Return: starts a chapter at the focused block, with the cursor in its title. Typing at
    /// the end of a block, the chapter starts below it instead; with no focus (or on the
    /// shelf), at the end of the document.
    func newChapter() {
        var index = shownChapterRange?.upperBound ?? document.blocks.count
        if let id = focusedBlockID, let loc = document.location(of: id), loc.list == .active {
            let length = (document.blocks[loc.index].currentVersion.text as NSString).length
            let atEnd = isEditing && length > 0 && NSMaxRange(selection) >= length
            index = atEnd ? loc.index + 1 : loc.index
        }
        let clock = clock
        guard let id = perform("New Chapter", { $0.insertChapter(at: index, clock: clock) }) else { return }
        requestFocus(FocusTarget(blockID: id, selection: nil))
    }

    /// Return in a chapter title: on to the chapter's first block, created if there is none.
    func continueFromChapterTitle(_ blockID: UUID) {
        guard let loc = document.location(of: blockID), loc.list == .active else { return }
        if let next = document.blocks[safe: loc.index + 1], !next.isChapter {
            requestFocus(FocusTarget(blockID: next.id, selection: NSRange(location: 0, length: 0)))
        } else {
            insertBlock(at: loc.index + 1)
        }
    }

    var canDuplicateFocusedBlock: Bool {
        focusedBlock.map { !$0.isChapter && !$0.currentVersion.text.isEmpty } ?? false
    }

    /// ⌘D: copies the focused block's current text into a new block below. The focus moves to
    /// the copy, with the cursor at the same place when editing.
    func duplicateFocusedBlock() {
        guard let id = focusedBlockID else { return }
        let before = currentFocusTarget
        let clock = clock
        guard let copy = perform("Duplicate Block", { $0.duplicateBlock(blockID: id, clock: clock) }) else { return }
        requestFocus(FocusTarget(blockID: copy, selection: before?.selection, editing: isEditing))
    }

    func trashFocusedBlock() {
        guard let id = focusedBlockID else { return }
        trash(blockID: id)
    }

    func trash(blockID: UUID) {
        guard let loc = document.location(of: blockID) else { return }
        let editing = isEditing
        let clock = clock
        if blockID == shownChapterID { shownChapterID = nil }          // its blocks join another chapter
        guard perform("Move to Trash", { $0.moveToTrash(blockID: blockID, clock: clock) ? true : nil }) != nil else { return }
        focusNeighbour(ofRemoved: loc, editing: editing)
    }

    /// After a block left its place: focus the block that took it, else the one above.
    private func focusNeighbour(ofRemoved loc: BlockLocation, editing: Bool, reveal: Bool = true) {
        let list = loc.list == .active ? document.blocks : document.parked
        let fallback = list.isEmpty ? document.blocks : list
        var index = min(loc.index, fallback.count - 1)
        if loc.list == .active, let range = shownChapterRange { index = min(index, range.upperBound - 1) }
        if let next = fallback[safe: index] {
            focusedBlockID = nil
            requestFocus(FocusTarget(blockID: next.id, selection: nil, editing: editing), reveal: reveal)
        }
    }

    func moveFocusedBlock(by delta: Int) {
        guard let id = focusedBlockID else { return }
        let clock = clock
        // With one chapter shown, blocks stay inside it: they would vanish otherwise.
        if let range = shownChapterRange, let loc = document.location(of: id),
           isFocusedBlockChapter || !range.dropFirst().contains(loc.index + delta) { return }
        let noun = isFocusedBlockChapter ? "Chapter" : "Block"
        guard perform(delta < 0 ? "Move \(noun) Up" : "Move \(noun) Down", {
            $0.moveBlock(blockID: id, by: delta, clock: clock) ? true : nil
        }) != nil else { return }
        moveReveal = MoveReveal(blockID: id)
    }

    /// Drag and drop: move a block so it lands before the block at `offset`.
    func moveBlock(_ blockID: UUID, toOffset offset: Int) {
        let clock = clock
        perform("Move Block") { $0.moveBlock(blockID: blockID, toOffset: offset, clock: clock) ? true : nil }
    }

    // MARK: - Parking, Trash, notes & labels (SPEC §5.6–5.8)

    var isFocusedBlockParked: Bool {
        focusedBlockID.flatMap { document.location(of: $0) }?.list == .parked
    }

    /// ⇧⌘P: parks an active block or unparks a parked one. Parking keeps your place: the focus
    /// goes to the block that took its place, and a collapsed shelf stays collapsed (SPEC §11).
    /// Unparking keeps the focus on the block.
    func toggleParkFocusedBlock() {
        guard let id = focusedBlockID, let loc = document.location(of: id) else { return }
        let clock = clock
        let parking = loc.list == .active
        guard perform(parking ? "Park Block" : "Unpark Block", { doc in
            (parking ? doc.park(blockID: id, clock: clock) : doc.unpark(blockID: id, clock: clock)) ? true : nil
        }) != nil else { return }
        if parking {
            // Something took its place on screen, so no scrolling; only after the last block go to the one above.
            focusNeighbour(ofRemoved: loc, editing: isEditing, reveal: loc.index >= shownChapterRange?.upperBound ?? document.blocks.count)
        } else {
            requestFocus(FocusTarget(blockID: id, selection: nil, editing: isEditing))
        }
    }

    /// Drag and drop within or between the active list and the shelf.
    func moveBlock(_ blockID: UUID, to list: BlockList, at index: Int) {
        guard let from = document.location(of: blockID) else { return }
        let clock = clock
        let name = document.block(id: blockID)?.isChapter == true ? "Move Chapter" : from.list == list ? "Move Block" : (list == .parked ? "Park Block" : "Unpark Block")
        guard perform(name, { $0.moveBlock(blockID: blockID, to: list, at: index, clock: clock) ? true : nil }) != nil else { return }
        // Dropped into the collapsed shelf or a hidden chapter: the focus can't stay on a
        // block that isn't shown.
        if from.list == .active, focusedBlockID == blockID, !navigationOrder.contains(where: { $0.id == blockID }) {
            focusNeighbour(ofRemoved: from, editing: isEditing, reveal: false)
        }
    }

    /// Restores a block from the Trash and puts the cursor in it.
    func restoreFromTrash(_ blockID: UUID) {
        let clock = clock
        guard let loc = perform("Restore from Trash", { $0.restoreFromTrash(blockID: blockID, clock: clock) }) else { return }
        if loc.list == .parked { showsParkedShelf = true }
        requestFocus(FocusTarget(blockID: blockID, selection: nil))
    }

    /// Permanently deletes the Trash. Cannot be undone: the undo history is cleared too, so
    /// no earlier step can bring the deleted blocks back (the caller confirms first).
    func emptyTrash() {
        guard !isReadOnly, !document.trash.isEmpty else { return }
        // Registering an undo marks the document edited (autosave); the history is then
        // dropped once this event's undo group has closed.
        perform("Empty Trash") { doc -> Bool? in doc.emptyTrash() > 0 ? true : nil }
        let undoManager = undoManager
        DispatchQueue.main.async { undoManager?.removeAllActions() }
    }

    func setLabel(_ label: BlockLabel?, blockID: UUID? = nil) {
        guard let id = blockID ?? focusedBlockID else { return }
        perform(label == nil ? "Remove Label" : "Set Label") { $0.setLabel(label, blockID: id) ? true : nil }
    }

    /// Typing in the inspector's note editor. Coalesced like body text.
    func userEditedNote(_ note: String, blockID: UUID) {
        guard !isReadOnly, let block = document.block(id: blockID), block.note != note else { return }
        let now = Date()
        let continues = noteGroup.map { $0.blockID == blockID && now.timeIntervalSince($0.lastEdit) < Self.typingCoalesceInterval } ?? false
        if continues {
            document.setNote(note, blockID: blockID)
        } else {
            perform("Edit Note") { $0.setNote(note, blockID: blockID) ? true : nil }
        }
        noteGroup = (blockID, now)
    }

    // MARK: - Final copy: read mode, copy, paste as blocks (SPEC §5.13–5.15)

    /// Toggles read mode (⇧⌘E). Leaving it puts the focus back where it was.
    func toggleReadMode() {
        isReadMode.toggle()
        if !isReadMode, let id = focusedBlockID, document.location(of: id) != nil {
            requestFocus(FocusTarget(blockID: id, selection: isEditing ? selection : nil, editing: isEditing), reveal: false)
        }
    }

    func exitReadMode() {
        if isReadMode { toggleReadMode() }
    }

    /// Edit ▸ Copy Final Copy (⇧⌥⌘C): the Markdown final copy.
    func copyFinalCopy(to pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()
        pasteboard.setString(document.finalCopyMarkdown, forType: .string)
    }

    /// Edit ▸ Paste as Blocks (⇧⌥⌘V): clipboard text split on blank lines, inserted after
    /// the focused block (or at the end). One undo step; the cursor goes to the last new block.
    func pasteAsBlocks(from pasteboard: NSPasteboard = .general) {
        guard let text = pasteboard.string(forType: .string) else { return }
        pasteAsBlocks(text)
    }

    func pasteAsBlocks(_ text: String) {
        let after = focusedBlockID ?? shownChapterRange.flatMap { document.blocks[$0].last?.id }
        let clock = clock
        guard let ids = perform("Paste as Blocks", { doc -> [UUID]? in
            let ids = doc.insertBlocks(fromText: text, after: after, clock: clock)
            return ids.isEmpty ? nil : ids
        }), let last = ids.last else { return }
        requestFocus(FocusTarget(blockID: last, selection: nil))
    }

    // MARK: - Statistics (SPEC §5.11)

    /// Counts per version, reused while its text is unchanged, so a keystroke only
    /// recounts the edited version.
    @ObservationIgnored private var countsCache: [UUID: (text: String, counts: TextCounts)] = [:]

    func counts(_ version: Version) -> TextCounts {
        if let hit = countsCache[version.id], hit.text == version.text { return hit.counts }
        let counts = TextStats.counts(version.text)
        countsCache[version.id] = (version.text, counts)
        return counts
    }

    var statistics: DocumentStatistics {
        let stats = DocumentStatistics(document) { [self] in counts($0) }
        if countsCache.count > 2 * stats.versionCount + 64 {
            let live = Set(document.allVersions.map(\.id))
            countsCache = countsCache.filter { live.contains($0.key) }
        }
        return stats
    }

    // MARK: - Outline titles

    /// Titles per block, reused while its text is unchanged: the outline asks for all of them
    /// on every keystroke.
    @ObservationIgnored private var titleCache: [UUID: (text: String, title: String)] = [:]

    func outlineTitle(_ block: Block) -> String {
        let text = block.currentVersion.text
        if let hit = titleCache[block.id], hit.text == text { return hit.title }
        let title = block.outlineTitle
        if titleCache.count > 2 * (document.blocks.count + document.parked.count + document.trash.count) + 64 { titleCache = [:] }
        titleCache[block.id] = (text, title)
        return title
    }

    // MARK: - Versions & references (SPEC §5.2, §5.3)

    var focusedBlock: Block? { focusedBlockID.flatMap { document.block(id: $0) } }

    /// New blank (⌥⌘N) or duplicate (⇧⌥⌘N) version of the focused block; the cursor goes into it.
    func newVersion(_ creation: VersionCreation) {
        guard let id = focusedBlockID else { return }
        newVersion(creation, blockID: id)
    }

    func newVersion(_ creation: VersionCreation, blockID: UUID) {
        let clock = clock
        let name = creation == .blank ? "New Blank Version" : "Duplicate Version"
        guard perform(name, { $0.newVersion(blockID: blockID, creation: creation, clock: clock) }) != nil else { return }
        requestFocus(FocusTarget(blockID: blockID, selection: nil))
    }

    /// Where the user is, for connected AI apps.
    var readingFocus: WritingDocument.ReadingFocus? {
        focusedBlockID.map { .init(blockID: $0, isEditing: isEditing, selection: isEditing ? selection : nil) }
    }

    /// Adds versions from a connected AI app: one undo step for the whole batch (SPEC §11, AI access).
    func addAIVersions(_ requests: [AIVersionRequest], onlyDiacritics: Bool) -> [AIVersionOutcome] {
        let clock = clock
        var outcomes: [AIVersionOutcome] = []
        let changed = perform(requests.count == 1 ? "AI Version" : "AI Versions") { document -> Set<UUID>? in
            outcomes = document.addAIVersions(requests, onlyDiacritics: onlyDiacritics, clock: clock)
            let ids = outcomes.compactMap { outcome -> UUID? in
                if case .added(let id, _, _) = outcome { id } else { nil }
            }
            return ids.isEmpty ? nil : Set(ids)
        }
        // The text under the cursor was replaced: put the cursor at its end, like switching versions.
        if let changed, let id = focusedBlockID, changed.contains(id), isEditing, !isFindVisible {
            requestFocus(FocusTarget(blockID: id, selection: nil), reveal: false)
        }
        return outcomes
    }

    /// Adds blocks from a connected AI app as one undo step. The focus stays where it is.
    func addAIBlocks(_ text: String, at place: AIBlockPlace) throws(WritingDocument.ReadingError) -> [UUID] {
        // On a copy first: `perform` can't pass the error on.
        var changed = document
        let ids = try changed.addAIBlocks(text, at: place, focused: focusedBlockID, clock: clock)
        guard !ids.isEmpty else { return [] }
        perform(ids.count == 1 ? "AI Block" : "AI Blocks") { $0 = changed; return true }
        return ids
    }

    /// Previous (-1) / next (+1) version of the focused block (⌥⌘[ / ⌥⌘]).
    func switchFocusedVersion(by delta: Int) {
        guard let id = focusedBlockID else { return }
        switchVersion(blockID: id, by: delta)
    }

    func switchVersion(blockID: UUID, by delta: Int) {
        let clock = clock
        let editing = focusedBlockID != blockID || isEditing
        guard perform("Switch Version", { $0.switchVersion(blockID: blockID, by: delta, clock: clock) ? true : nil }) != nil else { return }
        requestFocus(FocusTarget(blockID: blockID, selection: nil, editing: editing), reveal: false)
    }

    func switchVersion(blockID: UUID, to versionID: UUID) {
        let clock = clock
        let editing = focusedBlockID != blockID || isEditing
        guard perform("Switch Version", { $0.switchVersion(blockID: blockID, to: versionID, clock: clock) ? true : nil }) != nil else { return }
        requestFocus(FocusTarget(blockID: blockID, selection: nil, editing: editing), reveal: false)
    }

    func canSwitchFocusedVersion(by delta: Int) -> Bool {
        guard let block = focusedBlock else { return false }
        let numbers = block.versions.map(\.number)
        let current = block.currentVersion.number
        return delta < 0 ? numbers.contains { $0 < current } : numbers.contains { $0 > current }
    }

    /// Per-block reference toggle (⌥⌘R).
    func toggleReference(blockID: UUID? = nil) {
        guard let id = blockID ?? focusedBlockID, let block = document.block(id: id) else { return }
        let shows = !block.showsReference
        perform(shows ? "Show Reference" : "Hide Reference") { $0.setShowsReference(shows, blockID: id) ? true : nil }
    }

    func pinReference(_ versionID: UUID?, blockID: UUID) {
        perform("Choose Reference Version") { $0.pinReference(versionID, blockID: blockID) ? true : nil }
    }

    /// Document-wide "Hide All References" (⇧⌥⌘R).
    func toggleHideAllReferences() {
        let hide = !document.settings.hideAllReferences
        perform(hide ? "Hide All References" : "Show All References") { $0.setHideAllReferences(hide) ? true : nil }
    }

    // MARK: - Bold / italic (SPEC §5.12)

    var canToggleEmphasis: Bool { !isReadOnly && !isReadMode && focusedBlockID != nil && isEditing }

    /// ⌘B / ⌘I: wraps or unwraps the selection in the edited block. One undo step.
    func toggleEmphasis(_ emphasis: Emphasis) {
        guard canToggleEmphasis, let id = focusedBlockID, let text = document.block(id: id)?.currentVersion.text else { return }
        let edit = emphasis.toggle(in: text, selection: selection)
        guard edit.text != text else { return }
        let clock = self.clock
        perform(emphasis == .bold ? "Bold" : "Italic") { $0.setCurrentText(edit.text, blockID: id, clock: clock) ? true : nil }
        selection = edit.selection
        requestFocus(FocusTarget(blockID: id, selection: edit.selection, editing: true), reveal: false)
    }

    // MARK: - Focus mode (SPEC §5.16)

    var isFocusMode: Bool { document.settings.focusMode }

    /// Saved with the document (like Hide All References), so it is an undoable setting.
    func toggleFocusMode() {
        let on = !isFocusMode
        perform(on ? "Focus Mode" : "Exit Focus Mode") { $0.setFocusMode(on) ? true : nil }
    }

    // MARK: - Find (SPEC §5.17)

    private(set) var isFindVisible = false
    /// Changes whenever the find field should take keyboard focus (⌘F while open).
    private(set) var findFieldFocusToken = UUID()
    var findQuery = "" {
        didSet { if findQuery != oldValue { findCurrent = nil } }
    }
    /// The match Next/Previous last moved to.
    private(set) var findCurrent: FindMatch?
    /// One-shot: scroll this match into view.
    private(set) var findReveal: FindReveal?

    /// Live matches of the query. Recomputed from the document so typing keeps them current;
    /// only blocks whose text changed are searched again.
    var findMatches: [FindMatch] {
        guard isFindVisible, !findQuery.isEmpty else { return [] }
        let query = findQuery
        if findCache.query != query { findCache = (query, [:]) }
        return document.findMatches(query) { block in
            let text = block.currentVersion.text
            if let cached = findCache.perBlock[block.id], cached.text == text { return cached.ranges }
            let ranges = TextSearch.ranges(of: query, in: text)
            findCache.perBlock[block.id] = (text, ranges)
            return ranges
        }
    }

    @ObservationIgnored private var findCache: (query: String, perBlock: [UUID: (text: String, ranges: [NSRange])]) = ("", [:])

    /// 1-based position of the current match, if it still matches.
    var findCurrentPosition: Int? {
        guard let findCurrent else { return nil }
        return findMatches.firstIndex(of: findCurrent).map { $0 + 1 }
    }

    func showFind() {
        guard !isReadMode else { return }
        if !isFindVisible, isEditing, let id = focusedBlockID,
           let text = document.block(id: id)?.currentVersion.text as NSString?,
           selection.length > 0, selection.length <= 100, NSMaxRange(selection) <= text.length {
            let selected = text.substring(with: selection)
            if !selected.contains("\n") { findQuery = selected }
        }
        isFindVisible = true
        findFieldFocusToken = UUID()
    }

    /// Esc / Done: closes the bar; the current match (if any) becomes the text selection.
    func closeFind() {
        guard isFindVisible else { return }
        let current = findCurrentPosition != nil ? findCurrent : nil
        isFindVisible = false
        findCurrent = nil
        if let current {
            requestFocus(FocusTarget(blockID: current.blockID, selection: current.range, editing: true))
        } else if let target = currentFocusTarget {
            requestFocus(target, reveal: false)
        }
    }

    func findNext() { stepFind(forward: true) }
    func findPrevious() { stepFind(forward: false) }

    private func stepFind(forward: Bool) {
        if !isFindVisible { showFind() }
        let matches = findMatches
        guard !matches.isEmpty else { findCurrent = nil; return }
        let order = Dictionary((document.blocks + document.parked).enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        func key(_ m: FindMatch) -> (Int, Int) { (order[m.blockID] ?? 0, m.range.location) }
        let target: FindMatch
        if let current = findCurrent, let i = matches.firstIndex(of: current) {
            target = matches[(i + (forward ? 1 : -1) + matches.count) % matches.count]
        } else {
            // Start from the cursor (or the focused block), wrapping around.
            let start = (focusedBlockID.flatMap { order[$0] } ?? 0, isEditing ? selection.location : 0)
            target = forward
                ? (matches.first { key($0) >= start } ?? matches[0])
                : (matches.last { key($0) < start } ?? matches[matches.count - 1])
        }
        findCurrent = target
        leaveShownChapter(for: target.blockID)
        if target.list == .parked { showsParkedShelf = true }
        findReveal = FindReveal(match: target)
    }

    // MARK: - Checking AI versions (SPEC §11, AI access)

    /// What was decided since the document was opened, for the ✓ or ✕ in the margin. Not saved.
    private(set) var aiDecisions: [UUID: AIDecision] = [:]

    var blocksToReview: [UUID] { document.blocksToReview }

    /// The decision to show for a block: only while the version it led to is still the one shown
    /// (so undo and switching versions take it away).
    func aiDecision(for block: Block) -> AIDecision? {
        guard let decision = aiDecisions[block.id], decision.versionID == block.currentVersionID,
              !block.currentVersion.needsReview else { return nil }
        return decision
    }

    /// The focused block, if it shows an unchecked AI version.
    var blockUnderReview: Block? { focusedBlock.flatMap { $0.currentVersion.needsReview ? $0 : nil } }

    /// The words an unchecked AI version changed, marked while its block is selected or edited.
    var reviewComparison: ReviewComparison? {
        guard !isFindVisible, let block = blockUnderReview, let base = block.reviewBase else { return nil }
        let new = block.currentVersion.text
        if let cached = comparisonCache, cached.old == base.text, cached.new == new {
            return ReviewComparison(blockID: block.id, baseText: base.text, diff: cached.diff)
        }
        let diff = TextDiff.words(from: base.text, to: new)
        comparisonCache = (base.text, new, diff)
        return ReviewComparison(blockID: block.id, baseText: base.text, diff: diff)
    }

    @ObservationIgnored private var comparisonCache: (old: String, new: String, diff: TextDiff)?

    /// Selects the next (+1) or previous (-1) block to check, from the focused one, wrapping around.
    func stepReview(by delta: Int) {
        let open = blocksToReview
        guard !isReadOnly, !open.isEmpty else { return }
        if isReadMode { toggleReadMode() }
        if isFindVisible { closeFind() }
        let order = Dictionary((document.blocks + document.parked).enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        let here = focusedBlockID.flatMap { order[$0] } ?? (delta > 0 ? -1 : order.count)
        let target = delta > 0 ? open.first { order[$0]! > here } ?? open[0] : open.last { order[$0]! < here } ?? open[open.count - 1]
        if document.location(of: target)?.list == .parked { showsParkedShelf = true }
        requestFocus(FocusTarget(blockID: target, selection: nil, editing: false))
    }

    /// Default: the focused block.
    func keepAIVersion(blockID: UUID? = nil) {
        decide("Keep AI Change", blockID, isKept: true) { $0.keepAIVersion(blockID: $1) }
    }

    func rejectAIVersion(blockID: UUID? = nil) {
        let clock = clock
        decide("Reject AI Change", blockID, isKept: false) { $0.rejectAIVersion(blockID: $1, clock: clock) }
    }

    /// One undo step. The focus stays where it is.
    private func decide(_ name: String, _ blockID: UUID?, isKept: Bool, _ body: (inout WritingDocument, UUID) -> Bool) {
        guard let id = blockID ?? focusedBlockID, let location = document.location(of: id),
              perform(name, { body(&$0, id) ? true : nil }) != nil else { return }
        guard let block = document.block(id: id) else {
            // A new block, rejected: it is in the Trash now.
            if id == shownChapterID { shownChapterID = nil }
            if id == focusedBlockID { focusNeighbour(ofRemoved: location, editing: false) }
            return
        }
        aiDecisions[id] = AIDecision(versionID: block.currentVersionID, isKept: isKept)
        // The text under the cursor was replaced: put the cursor at its end, like switching versions.
        if !isKept, id == focusedBlockID, isEditing, !isFindVisible {
            requestFocus(FocusTarget(blockID: id, selection: nil), reveal: false)
        }
    }

    func keepAllAIVersions() {
        let ids = blocksToReview
        guard perform("Keep All AI Changes", { $0.keepAllAIVersions() > 0 ? true : nil }) != nil else { return }
        for id in ids {
            if let block = document.block(id: id) { aiDecisions[id] = AIDecision(versionID: block.currentVersionID, isKept: true) }
        }
    }

    // MARK: - Focus & navigation (SPEC §5.19)

    var canMergeWithNext: Bool {
        guard let id = focusedBlockID, let loc = document.location(of: id) else { return false }
        let list = loc.list == .active ? document.blocks : document.parked
        return !list[loc.index].isChapter && list[safe: loc.index + 1]?.isChapter == false
    }

    var canMergeWithPrevious: Bool {
        guard let id = focusedBlockID, let loc = document.location(of: id) else { return false }
        let list = loc.list == .active ? document.blocks : document.parked
        return !list[loc.index].isChapter && list[safe: loc.index - 1]?.isChapter == false
    }

    /// Blocks in canvas order: active, then the shelf when it is open; or just the shown chapter.
    var navigationOrder: [Block] {
        showsParkedShelf ? canvasBlocks + canvasParked : canvasBlocks
    }

    // MARK: - Showing one chapter (SPEC §11)

    /// The active blocks on the canvas while only one chapter is shown, else `nil`.
    var shownChapterRange: Range<Int>? { shownChapterID.flatMap { document.chapterRange(headingID: $0) } }

    var canvasBlocks: [Block] { shownChapterRange.map { Array(document.blocks[$0]) } ?? document.blocks }
    var canvasParked: [Block] { shownChapterRange == nil ? document.parked : [] }

    /// The chapter the focused block is in.
    private var focusedChapterID: UUID? {
        guard let id = focusedBlockID, let loc = document.location(of: id), loc.list == .active else { return nil }
        return document.chapterHeading(at: loc.index)?.id
    }

    var canToggleShownChapter: Bool { !isReadMode && (shownChapterRange != nil || focusedChapterID != nil) }

    /// Shows only the given chapter (default: the focused block's), or everything again if
    /// that chapter is already shown alone.
    func toggleShownChapter(_ headingID: UUID? = nil) {
        if shownChapterRange != nil, headingID == nil || headingID == shownChapterID {
            let heading = shownChapterID
            shownChapterID = nil
            // Stay where you were in the whole document.
            if let focus = currentFocusTarget {
                requestFocus(focus)
            } else if let heading {
                moveReveal = MoveReveal(blockID: heading)
            }
            return
        }
        guard let id = headingID ?? focusedChapterID, document.chapterRange(headingID: id) != nil else { return }
        shownChapterID = id
        if let focus = currentFocusTarget, navigationOrder.contains(where: { $0.id == focus.blockID }) {
            requestFocus(focus)
        } else {
            requestFocus(FocusTarget(blockID: id, selection: nil, editing: false))
        }
    }

    /// Going to a block outside the shown chapter shows that block's chapter instead, or the
    /// whole document if it has none.
    private func leaveShownChapter(for blockID: UUID) {
        guard let range = shownChapterRange, let loc = document.location(of: blockID),
              loc.list == .parked || !range.contains(loc.index) else { return }
        shownChapterID = loc.list == .active ? document.chapterHeading(at: loc.index)?.id : nil
    }

    /// Focus the previous (-1) or next (+1) block; the cursor lands at the end of its text.
    /// With no focus, first return to the block that had it last.
    func focusAdjacentBlock(_ delta: Int, editing: Bool = true) {
        let all = navigationOrder
        guard !all.isEmpty else { return }
        guard let id = focusedBlockID, let index = all.firstIndex(where: { $0.id == id }) else {
            let resumed = lastFocus.map { last in
                all.first { $0.id == last.blockID } ?? all[min(last.index, all.count - 1)]
            }
            let target = resumed ?? (delta > 0 ? all[0] : all[all.count - 1])
            requestFocus(FocusTarget(blockID: target.id, selection: nil, editing: editing))
            return
        }
        let target = index + delta
        guard all.indices.contains(target) else { return }
        requestFocus(FocusTarget(blockID: all[target].id, selection: nil, editing: editing))
    }

    /// Sidebar click: selects an unfocused block (no cursor); a click on the focused
    /// block edits it, cursor at the end (SPEC §11).
    func focusBlock(_ blockID: UUID) {
        if document.location(of: blockID)?.list == .parked { showsParkedShelf = true }
        requestFocus(FocusTarget(blockID: blockID, selection: nil, editing: focusedBlockID == blockID))
    }

    /// Esc: leave text editing, keep the block selected.
    func leaveEditing() {
        guard let id = focusedBlockID else { return }
        requestFocus(FocusTarget(blockID: id, selection: nil, editing: false), reveal: false)
    }

    /// Return on a selected block: back into the text, cursor at the end.
    func enterEditing() {
        guard let id = focusedBlockID else { return }
        requestFocus(FocusTarget(blockID: id, selection: nil, editing: true), reveal: false)
    }

    func requestFocus(_ target: FocusTarget, reveal: Bool = true) {
        leaveShownChapter(for: target.blockID)
        focusRequest = FocusRequest(target: target, reveal: reveal)
    }

    /// Reported by the canvas whenever focus actually moves.
    func focusDidChange(to blockID: UUID?, editing: Bool) {
        let previous = focusedBlockID
        if blockID == nil, let previous, let index = navigationOrder.firstIndex(where: { $0.id == previous }) {
            lastFocus = (previous, index)
        }
        if focusedBlockID != blockID { focusedBlockID = blockID }
        if isEditing != editing { isEditing = editing }
        if previous != blockID {
            typingGroup = nil
            // Empty-content rule (SPEC §5.9): a never-typed-in empty block disappears when
            // focus leaves it. Not an undo step: the block never held anything.
            // Focus changes arrive from user events or deferred focus requests, never from
            // inside a SwiftUI view update, so mutating here is safe.
            if let previous { document.removeIfPristine(blockID: previous) }
        }
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

extension FocusedValues {
    /// The document store of the key window, for menu commands.
    @Entry var documentStore: DocumentStore?
}
