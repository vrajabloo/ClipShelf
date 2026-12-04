import Foundation

/// What one pass of the sync engine did.
struct SyncSummary: Equatable {
    var imported = 0
    var exported = 0
    var deletedHere = 0
    /// Items another Mac has offered whose files have not arrived yet.
    var waiting = 0
    /// Items that could not be read or written this time.
    var failed = 0
    /// Rows whose content or state changed here, for the list to redraw.
    var changedIDs: [Int64] = []
    /// Formatted items that arrived without a card preview: (id, HTML).
    var needingHTMLPreview: [(id: Int64, html: Data)] = []

    static func == (a: SyncSummary, b: SyncSummary) -> Bool {
        a.imported == b.imported && a.exported == b.exported && a.deletedHere == b.deletedHere
            && a.waiting == b.waiting && a.failed == b.failed && a.changedIDs == b.changedIDs
    }
}

/// Brings this Mac's history and the shared folder into agreement.
///
/// One call to `reconcile` is one complete pass: it tells the folder what
/// changed here, takes in what changed elsewhere, and leaves both the same.
/// It can run any number of times; a pass with nothing to do changes
/// nothing. The rules:
///
/// - An item is identified by its content hash. Each Mac writes the items it
///   has that the folder lacks, and adds the ones the folder has that it
///   lacks.
/// - "Last used" is the later of the two sides. The star is whichever side
///   changed it last.
/// - Deleting an item, or clearing history, leaves a note in the folder. An
///   item is removed on a Mac when the note is newer than anything done with
///   the item there; an item used again after it was deleted lives on.
/// - Each Mac applies its own "Keep history for" setting. An item it lets
///   expire leaves the folder too, without a note, so Macs that keep items
///   longer keep theirs.
///
/// - Copied files are not shared: an item of that kind is only the names of
///   files on the Mac where it was copied.
///
/// Not thread-safe: call `reconcile` from one queue at a time.
final class SyncEngine: @unchecked Sendable {
    /// Notes about deletions are kept this long. A Mac that stays away
    /// longer keeps the items it has, but does not offer them again.
    static let tombstoneLifetime: TimeInterval = 60 * 24 * 60 * 60

    private let store: HistoryStore
    private let folder: SyncFolder
    private let deviceID: String
    private let now: () -> Date
    private let scanCache = SyncFolder.ScanCache()

    init(store: HistoryStore, folder: SyncFolder, deviceID: String, now: @escaping () -> Date = { Date() }) {
        self.store = store
        self.folder = folder
        self.deviceID = deviceID
        self.now = now
    }

    /// - Parameter retention: This Mac's "Keep history for" setting; `nil`
    ///   for forever.
    @discardableResult
    func reconcile(retention: TimeInterval?) throws -> SyncSummary {
        var summary = SyncSummary()
        let currentTime = now()
        let cutoff = retention.map { currentTime.addingTimeInterval(-$0).syncTime }

        if try folder.prepare() {
            // A folder nobody has written to: everything here goes into it,
            // and deletions made before it existed mean nothing to it.
            try store.clearAllSyncStamps()
        }
        var contents = try folder.scan(cache: scanCache)
        summary.waiting += contents.pendingDownloads

        try pushDeletions(into: &contents)

        var locals = Dictionary(
            try store.syncLocalItems().map { ($0.contentHash, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        // Deleted elsewhere, and not touched here since.
        var doomed: [Int64] = []
        for (hash, local) in locals {
            let activity = max(local.lastUsedAt.syncTime, local.favoriteChangedAt?.syncTime ?? 0)
            if let deletedAt = contents.deletedAt(hash: hash, isFavorite: local.isFavorite), activity <= deletedAt {
                doomed.append(local.id)
                locals[hash] = nil
            }
        }
        if !doomed.isEmpty {
            try store.deleteForSync(ids: doomed)
            summary.deletedHere = doomed.count
        }

        for (hash, meta) in contents.metas {
            if let deletedAt = contents.deletedAt(hash: hash, isFavorite: meta.isFavorite),
               meta.lastActivity <= deletedAt {
                // Deleted, and nobody has used it since: its files go too.
                folder.removeItem(hash: hash)
                contents.metas[hash] = nil
                continue
            }
            do {
                if let local = locals[hash] {
                    locals[hash] = try merge(local, with: meta, summary: &summary)
                } else {
                    try importItem(meta, cutoff: cutoff, summary: &summary)
                }
            } catch {
                summary.failed += 1
                Log.sync.error("Could not take in an item: \(error.localizedDescription, privacy: .public)")
            }
        }

        for local in locals.values where local.syncStamp == nil {
            // About to expire here: not worth sending.
            if let cutoff, !local.isFavorite, local.lastUsedAt.syncTime < cutoff { continue }
            do {
                try export(local)
                summary.exported += 1
            } catch {
                summary.failed += 1
                Log.sync.error("Could not send an item: \(error.localizedDescription, privacy: .public)")
            }
        }

        // Housekeeping.
        folder.remove(contents.conflictCopies)
        let oldestNote = currentTime.addingTimeInterval(-Self.tombstoneLifetime).syncTime
        for (hash, deletedAt) in contents.tombstones where deletedAt < oldestNote {
            folder.removeTombstone(hash: hash)
        }
        return summary
    }

    // MARK: Deletions made here

    private func pushDeletions(into contents: inout SyncFolder.Contents) throws {
        let deletions = try store.syncDeletions()
        for deletion in deletions {
            let deletedAt = deletion.deletedAt.syncTime
            switch deletion.reason {
            case .user:
                guard let hash = deletion.contentHash else { continue }
                let latest = max(deletedAt, contents.tombstones[hash] ?? 0)
                try folder.writeTombstone(hash: hash, deletedAt: latest)
                contents.tombstones[hash] = latest
            case .cleared:
                let latest = max(deletedAt, contents.clearedAt ?? 0)
                try folder.writeClearMarker(device: deviceID, clearedAt: latest)
                contents.clearedAt = latest
            case .expired:
                // Leaves the folder unless another Mac has used it since.
                guard let hash = deletion.contentHash, let lastUsedAt = deletion.lastUsedAt,
                      let meta = contents.metas[hash], !meta.isFavorite,
                      meta.lastUsedAt <= lastUsedAt.syncTime
                else { continue }
                folder.removeItem(hash: hash)
                contents.metas[hash] = nil
            }
        }
        if let last = deletions.last {
            try store.removeSyncDeletions(through: last.id)
        }
    }

    // MARK: An item that is on both sides

    private func merge(_ local: SyncLocalItem, with meta: SyncMeta, summary: inout SyncSummary) throws -> SyncLocalItem {
        var local = local
        var changedHere = false
        // What the database holds for the item at this point.
        var storedLastUsedAt = local.lastUsedAt.syncTime
        var storedFavorite = (isFavorite: local.isFavorite, changedAt: local.favoriteChangedAt?.syncTime)

        if local.syncStamp != meta.stamp {
            let localIsNewer = local.syncStamp == nil && local.lastUsedAt.syncTime >= meta.lastUsedAt
            if localIsNewer {
                // Copied again here since; sent with the other new items.
            } else if let payload = folder.payload(hash: meta.contentHash, stamp: meta.stamp),
                      let synced = payload.syncedItem(with: meta) {
                // Copied again elsewhere, perhaps with other formatting.
                try store.importSynced(synced)
                local.syncStamp = meta.stamp
                storedLastUsedAt = meta.lastUsedAt
                storedFavorite = (meta.isFavorite, meta.favoriteChangedAt)
                changedHere = true
                noteHTMLPreviewIfNeeded(synced, id: local.id, summary: &summary)
            } else {
                summary.waiting += 1
            }
        }

        let lastUsedAt = max(local.lastUsedAt.syncTime, meta.lastUsedAt)
        let favorite = SyncFolder.laterFavorite(
            (local.isFavorite, local.favoriteChangedAt?.syncTime),
            (meta.isFavorite, meta.favoriteChangedAt)
        )

        local.lastUsedAt = Date(syncTime: lastUsedAt)
        local.isFavorite = favorite.isFavorite
        local.favoriteChangedAt = favorite.changedAt.map(Date.init(syncTime:))
        if lastUsedAt != storedLastUsedAt
            || favorite.isFavorite != storedFavorite.isFavorite
            || favorite.changedAt != storedFavorite.changedAt {
            try store.applySyncedState(
                id: local.id,
                lastUsedAt: local.lastUsedAt,
                isFavorite: local.isFavorite,
                favoriteChangedAt: local.favoriteChangedAt
            )
            changedHere = true
        }

        // The folder's state is behind this Mac's: bring it up to date.
        if local.syncStamp == meta.stamp,
           lastUsedAt != meta.lastUsedAt
            || favorite.isFavorite != meta.isFavorite
            || favorite.changedAt != meta.favoriteChangedAt {
            var updated = meta
            updated.lastUsedAt = lastUsedAt
            updated.isFavorite = favorite.isFavorite
            updated.favoriteChangedAt = favorite.changedAt
            updated.device = deviceID
            try folder.write(updated)
        }

        if changedHere {
            summary.changedIDs.append(local.id)
        }
        return local
    }

    // MARK: An item that is only in the folder

    private func importItem(_ meta: SyncMeta, cutoff: SyncTime?, summary: inout SyncSummary) throws {
        // Too old for this Mac's "Keep history for" setting.
        if let cutoff, !meta.isFavorite, meta.lastUsedAt < cutoff { return }

        guard let payload = folder.payload(hash: meta.contentHash, stamp: meta.stamp) else {
            summary.waiting += 1
            return
        }
        guard let synced = payload.syncedItem(with: meta) else { return }
        let id = try store.importSynced(synced)
        summary.imported += 1
        summary.changedIDs.append(id)
        noteHTMLPreviewIfNeeded(synced, id: id, summary: &summary)
    }

    private func noteHTMLPreviewIfNeeded(_ synced: SyncedItem, id: Int64, summary: inout SyncSummary) {
        if synced.clip.hasRichText, synced.clip.richPreview == nil, let html = synced.clip.htmlData {
            summary.needingHTMLPreview.append((id, html))
        }
    }

    // MARK: An item the folder lacks, or has an older copy of

    private func export(_ local: SyncLocalItem) throws {
        let stamp = UUID().uuidString
        guard let item = try store.exportForSync(id: local.id, stamp: stamp) else { return }
        do {
            // Content first: the state file is what announces the item.
            try folder.write(SyncPayload(item))
            try folder.write(SyncMeta(
                contentHash: item.clip.contentHash,
                stamp: stamp,
                lastUsedAt: item.lastUsedAt.syncTime,
                isFavorite: item.isFavorite,
                favoriteChangedAt: item.favoriteChangedAt?.syncTime,
                device: deviceID
            ))
        } catch {
            try? store.clearSyncStamp(id: local.id, ifEquals: stamp)
            throw error
        }
    }
}

extension SyncFolder.Contents {
    /// When the item was deleted, if it was: by itself, or with everything
    /// else when history was cleared, which spares favorites.
    func deletedAt(hash: String, isFavorite: Bool) -> SyncTime? {
        let cleared = isFavorite ? nil : clearedAt
        switch (tombstones[hash], cleared) {
        case (let a?, let b?): return max(a, b)
        case (let a?, nil): return a
        case (nil, let b?): return b
        case (nil, nil): return nil
        }
    }
}
