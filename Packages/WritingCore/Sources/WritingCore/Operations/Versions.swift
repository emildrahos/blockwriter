import Foundation

// Versions and references (SPEC §5.2, §5.3, §5.9, §11).

extension Block {
    /// The version shown dimmed below the current text, ignoring visibility:
    /// the pinned reference if it exists and is not current; else the current
    /// version's `basedOn`; else the nearest lower number; else the nearest
    /// higher number (so v1 still has a reference after switching back to it).
    public var referenceVersion: Version? {
        let current = currentVersion
        if let pinned = referenceVersionID, pinned != current.id, let v = version(id: pinned) { return v }
        if let based = current.basedOnVersionID, based != current.id, let v = version(id: based) { return v }
        let others = versions.filter { $0.id != current.id }
        return others.filter { $0.number < current.number }.max { $0.number < $1.number }
            ?? others.filter { $0.number > current.number }.min { $0.number < $1.number }
    }

    /// Whether the reference is shown: the block has more than one version, its
    /// own toggle is on and the document-wide "Hide all references" is off.
    public func showsReference(hideAll: Bool) -> Bool {
        !hideAll && showsReference && versions.count > 1 && referenceVersion != nil
    }

    /// Next free version number (`max + 1`, SPEC §11).
    var nextVersionNumber: Int {
        (versions.map(\.number).max() ?? 0) + 1
    }

    /// Removes a version that is empty and never edited, if it is not the only one.
    /// Lineage pointing at it moves to its own `basedOn`; a pinned reference to it is
    /// cleared. If it was current, current falls back to its `basedOn`, else the
    /// highest remaining number. Returns `true` if removed.
    @discardableResult
    mutating func discardIfPristine(versionID: UUID) -> Bool {
        guard versions.count > 1,
              let index = versions.firstIndex(where: { $0.id == versionID }),
              versions[index].isPristineEmpty else { return false }
        let removed = versions.remove(at: index)
        for i in versions.indices where versions[i].basedOnVersionID == removed.id {
            versions[i].basedOnVersionID = removed.basedOnVersionID
        }
        if referenceVersionID == removed.id { referenceVersionID = nil }
        if currentVersionID == removed.id {
            if let based = removed.basedOnVersionID, version(id: based) != nil {
                currentVersionID = based
            } else {
                currentVersionID = versions.max { $0.number < $1.number }!.id
            }
        }
        return true
    }

    /// The block as written to disk: pristine-empty versions are left out
    /// (unless only pristine versions remain, then the current one is kept).
    func prunedVersions() -> Block {
        var copy = self
        for version in versions where version.isPristineEmpty {
            copy.discardIfPristine(versionID: version.id)
        }
        return copy
    }
}

extension WritingDocument {
    // MARK: - New versions (SPEC §5.2)

    /// Creates `v(max+1)` based on the current version and makes it current.
    /// `.blank` starts empty, `.duplicate` copies the current text. The based-on
    /// version becomes the reference (a pinned reference is cleared).
    ///
    /// Returns `nil` (no change) when the current version is itself empty and
    /// never edited: a new version of nothing would be discarded straight away.
    @discardableResult
    public mutating func newVersion(blockID: UUID, creation: VersionCreation, clock: any WallClock) -> UUID? {
        guard let block = block(id: blockID), !block.isChapter, !block.currentVersion.isPristineEmpty else { return nil }
        let now = clock.now()
        let base = block.currentVersion
        let version = Version(
            number: block.nextVersionNumber,
            text: creation == .duplicate ? base.text : "",
            basedOnVersionID: base.id,
            creation: creation,
            createdAt: now
        )
        updateBlock(id: blockID) { block in
            block.versions.append(version)
            block.currentVersionID = version.id
            block.referenceVersionID = nil
        }
        markEdited(at: now)
        return version.id
    }

    // MARK: - Switching (SPEC §5.2, §5.9)

    /// Makes `versionID` current. The version switched away from is discarded if it is
    /// empty and never edited. Version timestamps are untouched. Returns `false` if
    /// nothing changed.
    @discardableResult
    public mutating func switchVersion(blockID: UUID, to versionID: UUID, clock: any WallClock) -> Bool {
        guard let block = block(id: blockID), block.version(id: versionID) != nil,
              block.currentVersionID != versionID else { return false }
        let previous = block.currentVersionID
        updateBlock(id: blockID) { block in
            block.currentVersionID = versionID
            block.discardIfPristine(versionID: previous)
        }
        markEdited(at: clock.now())
        return true
    }

    /// Switches to the previous (`-1`) or next (`+1`) version by number. Stops at the
    /// first and last version (no wrap-around, SPEC §11).
    @discardableResult
    public mutating func switchVersion(blockID: UUID, by delta: Int, clock: any WallClock) -> Bool {
        guard let block = block(id: blockID) else { return false }
        let ordered = block.versions.sorted { $0.number < $1.number }
        guard let index = ordered.firstIndex(where: { $0.id == block.currentVersionID }) else { return false }
        let target = index + delta
        guard delta != 0, ordered.indices.contains(target) else { return false }
        return switchVersion(blockID: blockID, to: ordered[target].id, clock: clock)
    }

    // MARK: - References (SPEC §5.3)

    /// Per-block reference toggle. Not a content change (no edit dates, SPEC §11).
    @discardableResult
    public mutating func setShowsReference(_ shows: Bool, blockID: UUID) -> Bool {
        updateBlock(id: blockID) { block -> Bool in
            guard block.showsReference != shows else { return false }
            block.showsReference = shows
            return true
        } ?? false
    }

    /// Pins a reference version (`nil` = automatic). Pinning the current version
    /// means automatic. Not a content change.
    @discardableResult
    public mutating func pinReference(_ versionID: UUID?, blockID: UUID) -> Bool {
        updateBlock(id: blockID) { block -> Bool in
            var pin = versionID
            if let id = pin, id == block.currentVersionID || block.version(id: id) == nil { pin = nil }
            guard block.referenceVersionID != pin else { return false }
            block.referenceVersionID = pin
            if pin != nil { block.showsReference = true }
            return true
        } ?? false
    }

    /// Document-wide "Hide all references". Not a content change.
    @discardableResult
    public mutating func setHideAllReferences(_ hide: Bool) -> Bool {
        guard settings.hideAllReferences != hide else { return false }
        settings.hideAllReferences = hide
        return true
    }

    // MARK: - Empty-content rule on save

    /// Pristine-empty versions of every block, active, parked or trashed.
    mutating func pruneVersionsForSaving() {
        blocks = blocks.map { $0.prunedVersions() }
        parked = parked.map { $0.prunedVersions() }
        for i in trash.indices { trash[i].block = trash[i].block.prunedVersions() }
    }
}
