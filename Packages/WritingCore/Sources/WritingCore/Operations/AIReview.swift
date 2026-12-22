import Foundation

// Checking AI versions one by one (SPEC §11, AI access): keep them, or go back to the text
// they were made from.

extension Block {
    /// The version an AI version is compared with: the one it was made from.
    public var reviewBase: Version? {
        currentVersion.basedOnVersionID.flatMap { version(id: $0) } ?? referenceVersion
    }
}

extension WritingDocument {
    /// Blocks showing an AI version that still has to be checked, in document order, then parked ones.
    /// An AI version the user has already switched away from needs no decision.
    public var blocksToReview: [UUID] {
        (blocks + parked).filter(\.currentVersion.needsReview).map(\.id)
    }

    /// Marks the block's AI version as checked. Not a content change.
    @discardableResult
    public mutating func keepAIVersion(blockID: UUID) -> Bool {
        updateBlock(id: blockID) { block -> Bool in
            guard block.currentVersion.needsReview else { return false }
            block.currentVersion.isReviewed = true
            return true
        } ?? false
    }

    /// Keeps every AI version still to be checked; returns how many.
    @discardableResult
    public mutating func keepAllAIVersions() -> Int {
        blocksToReview.count { keepAIVersion(blockID: $0) }
    }

    /// Removes the block's unchecked AI version, with any edits made to it, and shows the
    /// version it was made from. A block that is new as a whole goes to the Trash.
    @discardableResult
    public mutating func rejectAIVersion(blockID: UUID, clock: any WallClock) -> Bool {
        if block(id: blockID)?.isNewFromAI == true { return moveToTrash(blockID: blockID, clock: clock) }
        let done = updateBlock(id: blockID) { block -> Bool in
            let rejected = block.currentVersion
            guard rejected.needsReview, let base = block.reviewBase, base.id != rejected.id else { return false }
            block.versions.removeAll { $0.id == rejected.id }
            for i in block.versions.indices where block.versions[i].basedOnVersionID == rejected.id {
                block.versions[i].basedOnVersionID = base.id
            }
            block.currentVersionID = base.id
            if block.referenceVersionID == rejected.id || block.referenceVersionID == base.id { block.referenceVersionID = nil }
            return true
        } ?? false
        if done { markEdited(at: clock.now()) }
        return done
    }
}
