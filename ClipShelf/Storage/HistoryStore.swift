import Combine
import Foundation
import GRDB

/// Which rows the list wants.
struct HistoryQuery: Equatable {
    var search: String = ""
    var favoritesOnly: Bool = false
    var limit: Int? = nil
    var kinds: [ClipKind] = []
    var collection: String?
    var snippets = false
}

enum SaveOutcome: Equatable {
    /// New content; a row was added.
    case inserted(Int64)
    /// Content already in history; its row moved to the top.
    case movedToTop(Int64)

    var id: Int64 {
        switch self {
        case .inserted(let id), .movedToTop(let id): return id
        }
    }
}

/// The clipboard history database plus its image files.
///
/// Safe to use from any thread: GRDB serializes writes and runs reads
/// concurrently against WAL snapshots.
final class HistoryStore: @unchecked Sendable {
    static let databaseFileName = "History.sqlite"

    let directory: URL
    let images: ImageFileStore
    private let searchIndex = SearchIndex()
    let vault: Vault?
    private let dbPool: DatabasePool
    private let now: () -> Date

    /// Called, on whatever thread made the change, after the user's history
    /// changed in a way the other Macs should hear about. Changes that
    /// arrive through sync do not call it. Set once, before use.
    var onLocalChange: (() -> Void)?

    /// - Parameters:
    ///   - directory: Folder holding the database and the `Images` folder.
    ///   - now: Clock, injectable for tests.
    init(directory: URL, vault: Vault? = nil, now: @escaping () -> Date = { Date() }) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        // Clipboard history is private: keep the folder readable by the user only.
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)

        self.directory = directory
        self.vault = vault
        self.now = now
        self.images = try ImageFileStore(
            directory: directory.appendingPathComponent("Images", isDirectory: true),
            thumbnailDirectory: directory.appendingPathComponent("Thumbnails", isDirectory: true), vault: vault
        )

        var configuration = Configuration()
        configuration.prepareDatabase { db in
            // Overwrite deleted content with zeros so removed clips do not
            // linger in free pages of the database file.
            try db.execute(sql: "PRAGMA secure_delete = ON")
        }
        self.dbPool = try DatabasePool(
            path: directory.appendingPathComponent(Self.databaseFileName).path,
            configuration: configuration
        )
        try Self.migrator.migrate(dbPool)
        try protectHistory()
    }

    // MARK: Schema

    private static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()

        migrator.registerMigration("v1") { db in
            try db.create(table: "item") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("kind", .text).notNull()
                t.column("contentHash", .text).notNull().unique()
                t.column("text", .text).notNull()
                t.column("preview", .text).notNull()
                t.column("searchText", .text).notNull()
                t.column("createdAt", .datetime).notNull()
                t.column("lastUsedAt", .datetime).notNull()
                t.column("sourceBundleID", .text)
                t.column("sourceAppName", .text)
                t.column("sourceAppFolded", .text).notNull().defaults(to: "")
                t.column("isRemote", .boolean).notNull().defaults(to: false)
                t.column("isFavorite", .boolean).notNull().defaults(to: false)
                t.column("hasRichText", .boolean).notNull().defaults(to: false)
                t.column("byteSize", .integer).notNull()
                t.column("imageFile", .text)
                t.column("imageType", .text)
                t.column("imageWidth", .integer)
                t.column("imageHeight", .integer)
            }
            try db.create(index: "item_on_lastUsedAt", on: "item", columns: ["lastUsedAt"])
            try db.create(index: "item_on_isFavorite_lastUsedAt", on: "item", columns: ["isFavorite", "lastUsedAt"])

            try db.create(table: "representation") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("itemId", .integer)
                    .notNull()
                    .indexed()
                    .references("item", onDelete: .cascade)
                t.column("itemIndex", .integer).notNull()
                t.column("type", .text).notNull()
                t.column("data", .blob).notNull()
            }
        }

        migrator.registerMigration("v2") { db in
            try db.alter(table: "item") { t in
                t.add(column: "previewRTF", .blob)
                t.add(column: "previewBackground", .text)
            }
        }

        migrator.registerMigration("v3") { db in
            try db.alter(table: "item") { t in
                t.add(column: "syncStamp", .text)
                t.add(column: "favoriteChangedAt", .datetime)
            }
            // Deletions of synced items, waiting to be passed on to the
            // other Macs.
            try db.create(table: "syncDeletion") { t in
                t.autoIncrementedPrimaryKey("id")
                // NULL for "Clear History", which is one entry for all.
                t.column("contentHash", .text)
                t.column("reason", .text).notNull()
                t.column("lastUsedAt", .datetime)
                t.column("deletedAt", .datetime).notNull()
            }
        }

        migrator.registerMigration("v4") { db in
            try db.execute(sql: """
                ALTER TABLE item ADD COLUMN revision INTEGER NOT NULL DEFAULT 0;
                CREATE TRIGGER reindexItem AFTER UPDATE OF searchText,sourceAppFolded ON item
                BEGIN UPDATE item SET revision=revision+1 WHERE id=new.id; END;
                CREATE INDEX passwordExpiration ON item(createdAt) WHERE kind='secret';
                CREATE TABLE protection (fingerprint TEXT NOT NULL);
                CREATE TABLE annotation (
                    itemId INTEGER PRIMARY KEY REFERENCES item(id) ON DELETE CASCADE,
                    collection TEXT, snippet TEXT, ocr TEXT
                );
                """)
        }
        return migrator
    }

    // MARK: Writing

    /// Stores a captured clip. If the same content is already in history its
    /// row moves to the top instead of a duplicate being added.
    @discardableResult
    func save(_ clip: CapturedClip) throws -> SaveOutcome {
        var clip = clip
        if clip.kind == .secret, let vault { clip.contentHash = vault.secretID(clip.contentHash) }
        let timestamp = now()
        var writtenImageFile: String?

        let outcome: SaveOutcome
        do {
            outcome = try dbPool.write { db in
                if var existing = try ClipItem.filter(Column("contentHash") == clip.contentHash).fetchOne(db),
                   let id = existing.id {
                    if let vault { try existing.transform(using: vault, encrypt: false) }
                    existing.refresh(from: clip, timestamp: timestamp)
                    if clip.kind == .secret { existing.createdAt = timestamp }
                    if let vault { try existing.transform(using: vault, encrypt: true) }
                    try existing.update(db)
                    try ClipRepresentation.filter(Column("itemId") == id).deleteAll(db)
                    try insert(clip.representations, itemID: id, db: db)
                    return .movedToTop(id)
                }

                var item = ClipItem(clip: clip, timestamp: timestamp)
                if let image = clip.image {
                    let fileName = try images.write(image.data, fileExtension: image.fileExtension)
                    writtenImageFile = fileName
                    item.imageFile = fileName
                }
                if let vault { try item.transform(using: vault, encrypt: true) }
                try item.insert(db)
                guard let id = item.id else {
                    throw DatabaseError(message: "Inserted item has no row id")
                }
                try insert(clip.representations, itemID: id, db: db)
                return .inserted(id)
            }
        } catch {
            // The transaction rolled back; do not leave its image file behind.
            if let writtenImageFile {
                images.remove([writtenImageFile])
            }
            throw error
        }

        // Outside the transaction, so a slow decode never holds the write lock.
        if let writtenImageFile {
            Thumbnailer.createThumbnail(forImageNamed: writtenImageFile, in: images)
        }
        onLocalChange?()
        return outcome
    }

    private func insert(_ representations: [CapturedRepresentation], itemID: Int64, db: Database) throws {
        for representation in representations {
            try ClipRepresentation(
                itemId: itemID,
                itemIndex: representation.itemIndex,
                type: representation.type,
                data: try vault?.seal(representation.data) ?? representation.data
            ).insert(db)
        }
    }

    func setFavorite(_ isFavorite: Bool, id: Int64) throws {
        let timestamp = now()
        try dbPool.write { db in
            try db.execute(
                sql: "UPDATE item SET isFavorite = ?, favoriteChangedAt = ? WHERE id = ?",
                arguments: [isFavorite, timestamp, id]
            )
        }
        onLocalChange?()
    }

    /// Moves an item to the top of the history, as if it had just been copied.
    func touch(id: Int64) throws {
        let timestamp = now()
        try dbPool.write { db in
            try db.execute(sql: "UPDATE item SET lastUsedAt = ? WHERE id = ?", arguments: [timestamp, id])
        }
        onLocalChange?()
    }

    /// Stores the card preview of a formatted item.
    func setRichPreview(_ preview: EncodedRichPreview, id: Int64) throws {
        try dbPool.write { db in
            try db.execute(
                // The preview travels with the content, which is synced again.
                sql: """
                    UPDATE item SET previewRTF = ?, previewBackground = ?,
                        syncStamp = CASE WHEN syncStamp IS NULL THEN NULL ELSE ? END
                    WHERE id = ?
                    """,
                arguments: [try vault?.seal(preview.rtf) ?? preview.rtf, preview.background, ClipItem.staleSyncStamp, id]
            )
        }
        onLocalChange?()
    }

    func delete(id: Int64) throws {
        try deleteItems(where: "id = ?", arguments: [id], reason: .user)
    }

    /// Removes everything except favorites. Returns the number of removed items.
    @discardableResult
    func clearHistory() throws -> Int {
        try deleteItems(where: "isFavorite = 0", arguments: [], reason: .cleared)
    }

    /// Removes non-favorite items last used before `cutoff`. Returns the
    /// number of removed items.
    @discardableResult
    func purgeExpired(olderThan cutoff: Date) throws -> Int {
        try deleteItems(where: "isFavorite = 0 AND lastUsedAt < ?", arguments: [cutoff], reason: .expired)
    }

    /// - Parameter reason: Why the user's history loses these items, so the
    ///   other Macs can be told; `nil` when the deletion itself came from
    ///   another Mac.
    @discardableResult
    private func deleteItems(
        where condition: String,
        arguments: StatementArguments,
        reason: SyncDeletion.Reason?
    ) throws -> Int {
        let timestamp = now()
        let (count, imageFiles) = try dbPool.write { db -> (Int, [String]) in
            let imageFiles = try String.fetchAll(
                db,
                sql: "SELECT imageFile FROM item WHERE imageFile IS NOT NULL AND (\(condition))",
                arguments: arguments
            )
            // Only items that have been synced are of interest elsewhere.
            switch reason {
            case .user, .expired:
                try db.execute(
                    sql: """
                        INSERT INTO syncDeletion (contentHash, reason, lastUsedAt, deletedAt)
                        SELECT contentHash, ?, lastUsedAt, ? FROM item
                        WHERE syncStamp IS NOT NULL AND (\(condition))
                        """,
                    arguments: [reason?.rawValue, timestamp] + arguments
                )
            case .cleared:
                let anySynced = try Bool.fetchOne(
                    db,
                    sql: "SELECT EXISTS (SELECT 1 FROM item WHERE syncStamp IS NOT NULL)"
                ) ?? false
                if anySynced {
                    try db.execute(
                        sql: "INSERT INTO syncDeletion (contentHash, reason, lastUsedAt, deletedAt) VALUES (NULL, ?, NULL, ?)",
                        arguments: [reason?.rawValue, timestamp]
                    )
                }
            case nil:
                break
            }
            try db.execute(sql: "DELETE FROM item WHERE \(condition)", arguments: arguments)
            return (db.changesCount, imageFiles)
        }
        images.remove(imageFiles)
        if reason != nil, count > 0 {
            onLocalChange?()
        }
        return count
    }

    /// Deletes image files that no row references, for example after a crash
    /// between writing a file and committing its row.
    func removeOrphanedImages() throws {
        let referenced = try dbPool.read { db in
            try Set(String.fetchAll(db, sql: "SELECT imageFile FROM item WHERE imageFile IS NOT NULL"))
        }
        let orphans = images.allFileNames()
            .union(images.allThumbnailedNames())
            .subtracting(referenced)
        if !orphans.isEmpty {
            images.remove(Array(orphans))
        }
    }

    // MARK: Reading

    func count(favoritesOnly: Bool = false) throws -> Int {
        try dbPool.read { db in
            let sql = favoritesOnly
                ? "SELECT COUNT(*) FROM item WHERE isFavorite = 1"
                : "SELECT COUNT(*) FROM item"
            return try Int.fetchOne(db, sql: sql) ?? 0
        }
    }

    /// Summaries for the list, newest first.
    func summaries(matching query: HistoryQuery = HistoryQuery()) throws -> [ClipSummary] {
        try dbPool.read { db in
            try self.fetchSummaries(db, query: query)
        }
    }

    func fetchSummaries(_ db: Database, query: HistoryQuery) throws -> [ClipSummary] {
        var conditions: [String] = []
        var arguments = StatementArguments()

        if query.favoritesOnly {
            conditions.append("isFavorite = 1")
        }
        if !query.kinds.isEmpty {
            conditions.append("kind IN (" + query.kinds.map { _ in "?" }.joined(separator: ",") + ")")
            for kind in query.kinds { arguments += [kind.rawValue] }
        }
        if query.snippets { conditions.append("id IN (SELECT itemId FROM annotation WHERE snippet IS NOT NULL)") }
        let tokens = TextFolding.searchTokens(query.search)
        let matches = tokens.isEmpty ? nil : try searchIndex.matches(db, tokens: tokens, vault: vault)
        var collectionIDs: Set<Int64>?
        if let collection = query.collection {
            collectionIDs = []
            for row in try Row.fetchAll(db, sql: "SELECT itemId, collection FROM annotation WHERE collection IS NOT NULL") {
                let name: String = row[1]
                if try (vault?.decode(name) ?? name) == collection { collectionIDs?.insert(row[0]) }
            }
        }
        var sql = "SELECT \(ClipSummary.selectedColumns) FROM item"
        if !conditions.isEmpty {
            sql += " WHERE " + conditions.joined(separator: " AND ")
        }
        sql += " ORDER BY lastUsedAt DESC, id DESC"
        if let limit = query.limit, matches == nil, collectionIDs == nil {
            sql += " LIMIT ?"
            arguments += [limit]
        }
        var result: [ClipSummary] = []
        let cursor = try ClipSummary.fetchCursor(db, sql: sql, arguments: arguments)
        while var summary = try cursor.next() {
            guard matches?.contains(summary.id) != false, collectionIDs?.contains(summary.id) != false else { continue }
            if let limit = query.limit, limit >= 0, result.count >= limit { break }
            if let vault { summary.preview = try vault.decode(summary.preview) }
            result.append(summary)
        }
        return result
    }

    /// Delivers the summaries matching `query`, and again after every change
    /// to the history, until the returned token is cancelled or released.
    /// Callbacks arrive on the main thread.
    ///
    /// - Parameter immediately: `true` fetches the first value synchronously,
    ///   before this method returns, so a window can open with its content
    ///   in place. `false` fetches it in the background, which keeps typing
    ///   in the search field smooth however large the history is.
    @MainActor
    func observeSummaries(
        matching query: HistoryQuery,
        immediately: Bool = true,
        onChange: @escaping @MainActor @Sendable ([ClipSummary]) -> Void
    ) -> AnyCancellable {
        let observation = ValueObservation
            .tracking { db in try self.fetchSummaries(db, query: query) }
            .removeDuplicates()
        let onError: @MainActor @Sendable (Error) -> Void = { error in
            Log.storage.error("History observation failed: \(error.localizedDescription, privacy: .public)")
        }
        let cancellable = immediately
            ? observation.start(in: dbPool, scheduling: .immediate, onError: onError, onChange: onChange)
            : observation.start(in: dbPool, scheduling: .mainActor, onError: onError, onChange: onChange)
        return AnyCancellable { cancellable.cancel() }
    }

    /// The stored card preview of a formatted item, if it has one yet.
    func richPreview(for id: Int64) throws -> EncodedRichPreview? {
        try dbPool.read { db in
            guard let row = try Row.fetchOne(
                db,
                sql: "SELECT previewRTF, previewBackground FROM item WHERE id = ?",
                arguments: [id]
            ), let rtf: Data = row["previewRTF"] else { return nil }
            return EncodedRichPreview(rtf: try vault?.open(rtf) ?? rtf, background: row["previewBackground"])
        }
    }

    /// The data of the first of `types` that the item has.
    func representationData(for id: Int64, types: [String]) throws -> (type: String, data: Data)? {
        try dbPool.read { db in
            for type in types {
                if let data = try Data.fetchOne(
                    db,
                    sql: "SELECT data FROM representation WHERE itemId = ? AND type = ? ORDER BY itemIndex, id LIMIT 1",
                    arguments: [id, type]
                ) {
                    return (type, try vault?.open(data) ?? data)
                }
            }
            return nil
        }
    }

    func item(id: Int64) throws -> ClipItem? {
        try dbPool.read { db in
            try decoded(ClipItem.fetchOne(db, key: id))
        }
    }

    func representations(for id: Int64) throws -> [ClipRepresentation] {
        try dbPool.read { db in
            try fetchRepresentations(db, itemID: id)
        }
    }

    private func fetchRepresentations(_ db: Database, itemID: Int64) throws -> [ClipRepresentation] {
        try ClipRepresentation.fetchAll(
            db,
            sql: "SELECT itemId, itemIndex, type, data FROM representation WHERE itemId = ? ORDER BY itemIndex, id",
            arguments: [itemID]
        ).map { row in
            var row = row
            if let vault { row.data = try vault.open(row.data) }
            return row
        }
    }

    /// Everything needed to put an item back on the clipboard, or `nil` if
    /// the item no longer exists.
    func payload(for id: Int64) throws -> ClipPayload? {
        let fetched = try dbPool.read { db -> (ClipItem, [ClipRepresentation])? in
            guard let item = try decoded(ClipItem.fetchOne(db, key: id)) else { return nil }
            return (item, try fetchRepresentations(db, itemID: id))
        }
        guard let (item, representations) = fetched else { return nil }

        var imageData: Data?
        if let imageFile = item.imageFile {
            imageData = try images.data(for: imageFile)
        }
        return ClipPayload(item: item, representations: representations, imageData: imageData)
    }
}

// MARK: - Sync

/// A deletion the other Macs have not been told about yet.
struct SyncDeletion: Equatable {
    enum Reason: String {
        /// The user deleted the item: it goes everywhere.
        case user
        /// "Clear History": everything but favorites goes everywhere.
        case cleared
        /// Older than this Mac's "Keep history for" setting.
        case expired
    }

    var id: Int64
    /// `nil` for `.cleared`.
    var contentHash: String?
    var reason: Reason
    /// The item's last use at the time it was deleted.
    var lastUsedAt: Date?
    var deletedAt: Date
}

/// What the sync engine needs to know about each item here.
struct SyncLocalItem: Equatable {
    var id: Int64
    var contentHash: String
    var lastUsedAt: Date
    var isFavorite: Bool
    var favoriteChangedAt: Date?
    var syncStamp: String?
}

/// An item as it travels between Macs: its content and its state.
struct SyncedItem: Equatable {
    var clip: CapturedClip
    var createdAt: Date
    var lastUsedAt: Date
    var isFavorite: Bool
    var favoriteChangedAt: Date?
    var stamp: String
}

extension HistoryStore {
    /// The items that take part in sync: all but copied files, which are
    /// only the names of files on this Mac, and secrets, which stay here.
    func syncLocalItems() throws -> [SyncLocalItem] {
        try dbPool.read { db in
            try Row.fetchAll(
                db,
                sql: """
                    SELECT id, contentHash, lastUsedAt, isFavorite, favoriteChangedAt, syncStamp
                    FROM item WHERE kind NOT IN (?, ?)
                    """,
                arguments: [ClipKind.file.rawValue, ClipKind.secret.rawValue]
            ).map { row in
                SyncLocalItem(
                    id: row["id"],
                    contentHash: row["contentHash"],
                    lastUsedAt: row["lastUsedAt"],
                    isFavorite: row["isFavorite"],
                    favoriteChangedAt: row["favoriteChangedAt"],
                    syncStamp: (row["syncStamp"] as String?).flatMap { $0 == ClipItem.staleSyncStamp ? nil : $0 }
                )
            }
        }
    }

    func syncDeletions() throws -> [SyncDeletion] {
        try dbPool.read { db in
            try Row.fetchAll(
                db,
                sql: "SELECT id, contentHash, reason, lastUsedAt, deletedAt FROM syncDeletion ORDER BY id"
            ).compactMap { row in
                guard let reason = SyncDeletion.Reason(rawValue: row["reason"]) else { return nil }
                return SyncDeletion(
                    id: row["id"],
                    contentHash: row["contentHash"],
                    reason: reason,
                    lastUsedAt: row["lastUsedAt"],
                    deletedAt: row["deletedAt"]
                )
            }
        }
    }

    func removeSyncDeletions(through lastID: Int64) throws {
        try dbPool.write { db in
            try db.execute(sql: "DELETE FROM syncDeletion WHERE id <= ?", arguments: [lastID])
        }
    }

    /// Drops deletions that were never passed on, for a Mac where sync was
    /// used once and then switched off.
    func removeSyncDeletions(olderThan cutoff: Date) throws {
        try dbPool.write { db in
            try db.execute(sql: "DELETE FROM syncDeletion WHERE deletedAt < ?", arguments: [cutoff])
        }
    }

    /// Marks the item's content as written to the sync folder under `stamp`
    /// and returns what to write. `nil` if the item no longer exists.
    func exportForSync(id: Int64, stamp: String) throws -> SyncedItem? {
        let fetched = try dbPool.write { db -> (ClipItem, [ClipRepresentation])? in
            guard var item = try ClipItem.fetchOne(db, key: id) else { return nil }
            guard item.kind != .secret else { return nil }
            item.syncStamp = stamp
            try db.execute(sql: "UPDATE item SET syncStamp = ? WHERE id = ?", arguments: [stamp, id])
            if let vault { try item.transform(using: vault, encrypt: false) }
            return (item, try fetchRepresentations(db, itemID: id))
        }
        guard let (item, representations) = fetched else { return nil }

        var image: CapturedImage?
        if let imageFile = item.imageFile, let type = item.imageType {
            image = CapturedImage(
                data: try images.data(for: imageFile),
                type: type,
                fileExtension: (imageFile as NSString).pathExtension,
                width: item.imageWidth ?? 0,
                height: item.imageHeight ?? 0
            )
        }
        let clip = CapturedClip(
            kind: item.kind,
            text: item.text,
            representations: representations.map {
                CapturedRepresentation(itemIndex: $0.itemIndex, type: $0.type, data: $0.data)
            },
            image: image,
            hasRichText: item.hasRichText,
            isRemote: item.isRemote,
            source: item.sourceBundleID == nil && item.sourceAppName == nil
                ? nil
                : SourceApp(bundleID: item.sourceBundleID, name: item.sourceAppName),
            byteSize: item.byteSize,
            contentHash: item.contentHash,
            richPreview: item.previewRTF.map { EncodedRichPreview(rtf: $0, background: item.previewBackground) },
            label: item.kind == .data ? item.preview : nil
        )
        return SyncedItem(
            clip: clip,
            createdAt: item.createdAt,
            lastUsedAt: item.lastUsedAt,
            isFavorite: item.isFavorite,
            favoriteChangedAt: item.favoriteChangedAt,
            stamp: stamp
        )
    }

    /// Forgets what was written to the sync folder, so that everything is
    /// written again: the folder is a new one.
    func clearAllSyncStamps() throws {
        try dbPool.write { db in
            try db.execute(sql: "UPDATE item SET syncStamp = NULL WHERE syncStamp IS NOT NULL")
            try db.execute(sql: "DELETE FROM syncDeletion")
        }
    }

    /// Takes back the mark `exportForSync` set, when writing the files failed.
    func clearSyncStamp(id: Int64, ifEquals stamp: String) throws {
        try dbPool.write { db in
            try db.execute(
                sql: "UPDATE item SET syncStamp = ? WHERE id = ? AND syncStamp = ?",
                arguments: [ClipItem.staleSyncStamp, id, stamp]
            )
        }
    }

    /// Adds an item that was copied on another Mac, or replaces the content
    /// of the one that is here already. Returns its row id.
    @discardableResult
    func importSynced(_ synced: SyncedItem) throws -> Int64 {
        let clip = synced.clip
        guard clip.kind != .secret else { throw CocoaError(.fileReadNoPermission) }
        var writtenImageFile: String?
        var replacedImageFile: String?

        let id: Int64
        do {
            id = try dbPool.write { db in
                var item = ClipItem(clip: clip, timestamp: synced.lastUsedAt)
                item.createdAt = synced.createdAt
                item.isFavorite = synced.isFavorite
                item.favoriteChangedAt = synced.favoriteChangedAt
                item.syncStamp = synced.stamp
                if let image = clip.image {
                    let fileName = try images.write(image.data, fileExtension: image.fileExtension)
                    writtenImageFile = fileName
                    item.imageFile = fileName
                }

                if let existing = try ClipItem.filter(Column("contentHash") == clip.contentHash).fetchOne(db),
                   let existingID = existing.id {
                    item.id = existingID
                    item.createdAt = min(existing.createdAt, synced.createdAt)
                    replacedImageFile = existing.imageFile
                    if let vault { try item.transform(using: vault, encrypt: true) }
                    try item.update(db)
                    try ClipRepresentation.filter(Column("itemId") == existingID).deleteAll(db)
                    try insert(clip.representations, itemID: existingID, db: db)
                    return existingID
                }

                if let vault { try item.transform(using: vault, encrypt: true) }
                try item.insert(db)
                guard let newID = item.id else {
                    throw DatabaseError(message: "Inserted item has no row id")
                }
                try insert(clip.representations, itemID: newID, db: db)
                return newID
            }
        } catch {
            if let writtenImageFile {
                images.remove([writtenImageFile])
            }
            throw error
        }

        if let replacedImageFile {
            images.remove([replacedImageFile])
        }
        if let writtenImageFile {
            Thumbnailer.createThumbnail(forImageNamed: writtenImageFile, in: images)
        }
        return id
    }

    /// Applies another Mac's newer state to an item here.
    func applySyncedState(id: Int64, lastUsedAt: Date, isFavorite: Bool, favoriteChangedAt: Date?) throws {
        try dbPool.write { db in
            try db.execute(
                sql: "UPDATE item SET lastUsedAt = ?, isFavorite = ?, favoriteChangedAt = ? WHERE id = ?",
                arguments: [lastUsedAt, isFavorite, favoriteChangedAt, id]
            )
        }
    }

    /// Removes items that were deleted on another Mac.
    func deleteForSync(ids: [Int64]) throws {
        for id in ids {
            try deleteItems(where: "id = ?", arguments: [id], reason: nil)
        }
    }
}

extension HistoryStore {
    private func decoded(_ value: ClipItem?) throws -> ClipItem? {
        var item = value
        if let vault { try item?.transform(using: vault, encrypt: false) }
        return item
    }

    // Atomic per-file conversion is resumable if a migration is interrupted.
    private func protectHistory() throws {
        if let saved = try dbPool.read({ try String.fetchOne($0, sql: "SELECT fingerprint FROM protection") }) {
            guard vault?.fingerprint == saved else { throw CocoaError(.fileReadNoPermission) }
            return
        }
        guard let vault else { return }
        for name in images.allFileNames() {
            let url = images.url(for: name)
            let bytes = try Data(contentsOf: url)
            if bytes.starts(with: Vault.marker) {
                _ = try vault.open(bytes)
            } else {
                try vault.seal(bytes).write(to: url, options: .atomic)
            }
        }
        for name in images.allThumbnailedNames() {
            try FileManager.default.removeItem(at: images.thumbnailURL(for: name))
        }
        try dbPool.write { db in
            for id in try Int64.fetchAll(db, sql: "SELECT id FROM item") {
                guard var item = try ClipItem.fetchOne(db, key: id) else { continue }
                if item.kind == .secret { item.contentHash = vault.secretID(item.contentHash) }
                if [.text, .richText, .url, .file].contains(item.kind) {
                    item.searchText = TextFolding.fold(item.text, full: true)
                }
                try item.transform(using: vault, encrypt: true)
                try item.update(db)
            }
            for id in try Int64.fetchAll(db, sql: "SELECT id FROM representation") {
                if let data = try Data.fetchOne(db, sql: "SELECT data FROM representation WHERE id=?", arguments: [id]) {
                    try db.execute(sql: "UPDATE representation SET data=? WHERE id=?", arguments: [try vault.seal(data), id])
                }
            }
            try db.execute(sql: "INSERT INTO protection VALUES (?)", arguments: [vault.fingerprint])
        }
        try dbPool.writeWithoutTransaction { try $0.execute(sql: "PRAGMA wal_checkpoint(TRUNCATE)") }
    }

    enum Field: String, CaseIterable { case collection, snippet, ocr }

    func annotate(_ field: Field, id: Int64, value: String?) throws {
        let encoded = try value.map { try vault?.encode($0) ?? $0 }
        try dbPool.write { db in
            try db.execute(sql: """
                INSERT INTO annotation(itemId, \(field.rawValue))
                SELECT id, ? FROM item WHERE id=? AND kind!='secret'
                ON CONFLICT(itemId) DO UPDATE SET \(field.rawValue)=excluded.\(field.rawValue)
                """, arguments: [encoded, id])
            try db.execute(sql: "UPDATE item SET revision=revision+1 WHERE id=?", arguments: [id])
        }
    }

    func annotations(_ field: Field) throws -> [Int64: String] {
        try dbPool.read { db in
            var result: [Int64: String] = [:]
            for row in try Row.fetchAll(db, sql: "SELECT itemId, \(field.rawValue) FROM annotation WHERE \(field.rawValue) IS NOT NULL") {
                let value: String = row[1]
                result[row[0]] = try vault?.decode(value) ?? value
            }
            return result
        }
    }

    func expirePasswords() throws {
        try deleteItems(where: "kind='secret' AND createdAt <= ?", arguments: [now().addingTimeInterval(-30)], reason: nil)
    }

    func restore(_ payload: ClipPayload) throws -> Int64 {
        let item = payload.item
        guard item.kind != .secret else { throw CocoaError(.fileReadNoPermission) }
        let image = payload.imageData.map {
            CapturedImage(data: $0, type: item.imageType ?? "public.png",
                fileExtension: (item.imageFile as NSString?)?.pathExtension ?? "png",
                width: item.imageWidth ?? 0, height: item.imageHeight ?? 0)
        }
        let clip = CapturedClip(kind: item.kind, text: item.text,
            representations: payload.representations.map { CapturedRepresentation(itemIndex: $0.itemIndex, type: $0.type, data: $0.data) },
            image: image, hasRichText: item.hasRichText, isRemote: item.isRemote,
            source: SourceApp(bundleID: item.sourceBundleID, name: item.sourceAppName),
            byteSize: item.byteSize, contentHash: item.contentHash,
            richPreview: item.previewRTF.map { EncodedRichPreview(rtf: $0, background: item.previewBackground) },
            label: item.kind == .data ? item.preview : nil)
        let id = try save(clip).id
        if item.isFavorite { try setFavorite(true, id: id) }
        return id
    }
}
