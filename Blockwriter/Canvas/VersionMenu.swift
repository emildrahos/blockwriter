import AppKit
import WritingCore

/// The menu behind a block's version control (SPEC §4): versions, new
/// versions, reference visibility and the reference picker.
@MainActor
enum VersionMenu {
    static func make(for blockID: UUID, store: DocumentStore) -> NSMenu? {
        guard let block = store.document.block(id: blockID) else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        let editable = !store.isReadOnly

        for version in block.versions.sorted(by: { $0.number > $1.number }) {
            let item = ClosureMenuItem(title: VersionMenu.title(for: version, in: block)) {
                store.switchVersion(blockID: blockID, to: version.id)
            }
            item.state = version.id == block.currentVersionID ? .on : .off
            item.isEnabled = editable
            menu.addItem(item)
        }

        if block.currentVersion.needsReview {
            menu.addItem(.separator())
            let decisions: [(String, () -> Void)] = [
                (block.isNewFromAI ? "Keep AI Block" : "Keep AI Version", { store.keepAIVersion(blockID: blockID) }),
                (block.isNewFromAI ? "Move AI Block to Trash" : "Reject AI Version", { store.rejectAIVersion(blockID: blockID) }),
                ("Keep All AI Changes", { store.keepAllAIVersions() }),
            ]
            for (title, action) in decisions {
                let item = ClosureMenuItem(title: title, handler: action)
                item.isEnabled = editable
                menu.addItem(item)
            }
        }

        menu.addItem(.separator())
        let canCreate = editable && !block.currentVersion.isPristineEmpty
        let blank = ClosureMenuItem(title: "New Blank Version") { store.newVersion(.blank, blockID: blockID) }
        blank.keyEquivalent = "n"
        blank.keyEquivalentModifierMask = [.option, .command]
        blank.isEnabled = canCreate
        menu.addItem(blank)
        let duplicate = ClosureMenuItem(title: "Duplicate as New Version") { store.newVersion(.duplicate, blockID: blockID) }
        duplicate.keyEquivalent = "N"
        duplicate.keyEquivalentModifierMask = [.option, .command]
        duplicate.isEnabled = canCreate
        menu.addItem(duplicate)

        menu.addItem(.separator())
        let toggle = ClosureMenuItem(title: block.showsReference ? "Hide Reference" : "Show Reference") {
            store.toggleReference(blockID: blockID)
        }
        toggle.keyEquivalent = "r"
        toggle.keyEquivalentModifierMask = [.option, .command]
        toggle.isEnabled = editable && block.versions.count > 1
        menu.addItem(toggle)

        let chooser = NSMenuItem(title: "Choose Reference Version", action: nil, keyEquivalent: "")
        chooser.submenu = referenceMenu(for: block, store: store)
        chooser.isEnabled = editable && block.versions.count > 1
        menu.addItem(chooser)
        return menu
    }

    /// Automatic + every version except the current one.
    static func referenceMenu(for block: Block, store: DocumentStore) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let blockID = block.id
        var automatic = block
        automatic.referenceVersionID = nil
        let autoTitle = automatic.referenceVersion.map { "Automatic (v\($0.number))" } ?? "Automatic"
        let auto = ClosureMenuItem(title: autoTitle) { store.pinReference(nil, blockID: blockID) }
        auto.state = block.referenceVersionID == nil ? .on : .off
        menu.addItem(auto)
        menu.addItem(.separator())
        for version in block.versions.sorted(by: { $0.number > $1.number }) where version.id != block.currentVersionID {
            let item = ClosureMenuItem(title: "v\(version.number)") { store.pinReference(version.id, blockID: blockID) }
            item.state = block.referenceVersionID == version.id ? .on : .off
            menu.addItem(item)
        }
        return menu
    }

    static func title(for version: Version, in block: Block) -> String {
        var parts = ["v\(version.number)"]
        if version.isAI { parts.append("AI") }
        let words = TextStats.wordCount(version.text)
        parts.append(words == 1 ? "1 word" : "\(words) words")
        if let based = version.basedOnVersionID, let base = block.version(id: based) {
            parts.append("from v\(base.number)")
        }
        if let edited = version.lastEditedAt {
            parts.append(Formatters.relative(edited))
        }
        return parts.joined(separator: " · ")
    }
}

/// Builds an `NSMenuItem` that runs a closure. The handler object is kept alive by
/// `representedObject` (menu item targets are weak).
@MainActor
func ClosureMenuItem(title: String, handler: @escaping () -> Void) -> NSMenuItem {
    let action = MenuAction(handler)
    let item = NSMenuItem(title: title, action: #selector(MenuAction.run), keyEquivalent: "")
    item.target = action
    item.representedObject = action
    return item
}

final class MenuAction: NSObject {
    private let handler: () -> Void
    init(_ handler: @escaping () -> Void) { self.handler = handler }
    @objc func run() { handler() }
}
