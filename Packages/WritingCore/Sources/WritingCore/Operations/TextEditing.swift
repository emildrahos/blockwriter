import Foundation

extension Version {
    /// Records a text change at `date`.
    mutating func markEdited(at date: Date) {
        if firstEditedAt == nil { firstEditedAt = date }
        lastEditedAt = date
    }
}

extension WritingDocument {
    /// Replaces the text of the block's current version (a typed edit).
    /// Updates the version's and the document's edit timestamps.
    /// Returns `false` if the block does not exist or the text is unchanged.
    ///
    /// Active writing time (SPEC §5.10) is added in M3.
    @discardableResult
    public mutating func setCurrentText(_ text: String, blockID: UUID, clock: any WallClock) -> Bool {
        let now = clock.now()
        let changed = updateBlock(id: blockID) { block -> Bool in
            guard block.currentVersion.text != text else { return false }
            block.currentVersion.text = text
            block.currentVersion.markEdited(at: now)
            return true
        } ?? false
        if changed { markEdited(at: now) }
        return changed
    }

    /// Restores a version's text without counting it as writing (used by undo).
    public mutating func restoreText(_ text: String, blockID: UUID, versionID: UUID) {
        updateBlock(id: blockID) { block in
            guard let i = block.versions.firstIndex(where: { $0.id == versionID }) else { return }
            block.versions[i].text = text
        }
    }
}
