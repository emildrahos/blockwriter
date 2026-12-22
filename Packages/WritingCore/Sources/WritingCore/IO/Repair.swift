import Foundation

extension WritingDocument {
    /// Restores the invariants the app relies on (a damaged or hand-edited file could break
    /// them and crash it): every block has a version, `currentVersionID` names one of them,
    /// and ids are unique. A valid document comes back unchanged.
    func repaired() -> WritingDocument {
        var copy = self
        var blockIDs: Set<UUID> = []
        func repair(_ block: inout Block) {
            if !blockIDs.insert(block.id).inserted {
                block.id = UUID()
                blockIDs.insert(block.id)
            }
            var versionIDs: Set<UUID> = []
            for i in block.versions.indices where !versionIDs.insert(block.versions[i].id).inserted {
                block.versions[i].id = UUID()
            }
            if block.versions.isEmpty {
                var blank = Version(number: 1, text: "", creation: .blank, createdAt: block.createdAt)
                // Not pristine if there is a note to keep: pristine blocks are dropped on save.
                if !block.note.isEmpty { blank.firstEditedAt = block.createdAt }
                block.versions = [blank]
            }
            if block.version(id: block.currentVersionID) == nil {
                block.currentVersionID = block.versions[block.versions.count - 1].id
            }
        }
        for i in copy.blocks.indices { repair(&copy.blocks[i]) }
        for i in copy.parked.indices { repair(&copy.parked[i]) }
        for i in copy.trash.indices { repair(&copy.trash[i].block) }
        return copy
    }
}
