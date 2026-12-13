import Foundation

/// The folder the Macs share, and the files in it.
///
///     items/<hash>.payload      an item's content (`SyncPayload`, binary property list)
///     items/<hash>.meta.json    its state (`SyncMeta`)
///     deleted/<hash>.json       "this item was deleted" (`SyncTombstone`)
///     deleted/clear-<device>.json   "history was cleared" (`SyncClearMarker`)
///
/// `<hash>` is the item's content hash, so the same content copied on two
/// Macs is one item. Every file is written whole and atomically. The folder
/// lives in iCloud Drive, which carries the files between the Macs; nothing
/// here talks to iCloud itself.
struct SyncFolder {
    let root: URL
    var vault: Vault? = nil

    private func protected(_ bytes: Data) throws -> Data {
        try vault?.seal(bytes) ?? bytes
    }

    private var itemsDirectory: URL { root.appendingPathComponent("items", isDirectory: true) }
    private var deletedDirectory: URL { root.appendingPathComponent("deleted", isDirectory: true) }

    /// Where the folder goes: "<AppName> Sync" at the top of iCloud Drive.
    /// `nil` when iCloud Drive is not set up on this Mac.
    static func iCloudDriveLocation(fileManager: FileManager = .default) -> URL? {
        let drive = fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: drive.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return nil
        }
        return drive.appendingPathComponent("\(AppInfo.name) Sync", isDirectory: true)
    }

    /// Makes sure the folder is there. Returns `true` if it was not: this
    /// Mac is the first to use it, or the user removed it to start over.
    @discardableResult
    func prepare() throws -> Bool {
        let isNew = !FileManager.default.fileExists(atPath: itemsDirectory.path)
        for directory in [itemsDirectory, deletedDirectory] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        return isNew
    }

    // MARK: Reading

    /// Everything the folder says, except the items' content.
    struct Contents {
        var metas: [String: SyncMeta] = [:]
        var tombstones: [String: SyncTime] = [:]
        var clearedAt: SyncTime?
        /// Files that are listed but not on this Mac yet.
        var pendingDownloads = 0
        /// Second copies that iCloud made when two Macs wrote the same file
        /// at once. Their content has been merged into the values above.
        var conflictCopies: [URL] = []
    }

    /// What earlier scans read, so that a pass over a folder in which
    /// nothing changed opens no files.
    final class ScanCache {
        fileprivate struct Entry {
            var modified: Date
            var size: Int
            var meta: SyncMeta
        }

        fileprivate var metas: [String: Entry] = [:]
    }

    func scan(cache: ScanCache? = nil) throws -> Contents {
        var contents = Contents()
        var seen: Set<String> = []

        for url in try files(in: itemsDirectory) {
            let name = url.lastPathComponent
            guard let hash = Self.hash(inFileName: name) else { continue }
            if name.hasSuffix(".payload") {
                // A second copy of a content file is of no use: the first
                // one is the content, if its stamp matches.
                if name != Self.payloadName(hash: hash) {
                    contents.conflictCopies.append(url)
                }
                continue
            }
            guard name.hasSuffix(".json") else { continue }

            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let meta: SyncMeta
            if let entry = cache?.metas[name],
               entry.modified == values?.contentModificationDate, entry.size == values?.fileSize {
                meta = entry.meta
            } else {
                guard let data = read(url, pending: &contents.pendingDownloads),
                      let decoded = try? JSONDecoder().decode(SyncMeta.self, from: data),
                      decoded.contentHash == hash, decoded.version <= SyncMeta.currentVersion
                else { continue }
                meta = decoded
                if let modified = values?.contentModificationDate, let size = values?.fileSize {
                    cache?.metas[name] = ScanCache.Entry(modified: modified, size: size, meta: meta)
                }
            }
            seen.insert(name)

            if name != Self.metaName(hash: hash) {
                contents.conflictCopies.append(url)
            }
            contents.metas[hash] = contents.metas[hash].map { Self.merge($0, meta) } ?? meta
        }
        if let cache {
            cache.metas = cache.metas.filter { seen.contains($0.key) }
        }

        for url in try files(in: deletedDirectory) {
            let name = url.lastPathComponent
            guard name.hasSuffix(".json"), let data = read(url, pending: &contents.pendingDownloads) else { continue }
            if name.hasPrefix("clear-") {
                if let marker = try? JSONDecoder().decode(SyncClearMarker.self, from: data) {
                    contents.clearedAt = max(contents.clearedAt ?? 0, marker.clearedAt)
                }
            } else if let hash = Self.hash(inFileName: name),
                      let tombstone = try? JSONDecoder().decode(SyncTombstone.self, from: data),
                      tombstone.contentHash == hash {
                contents.tombstones[hash] = max(contents.tombstones[hash] ?? 0, tombstone.deletedAt)
                if name != Self.tombstoneName(hash: hash) {
                    contents.conflictCopies.append(url)
                }
            }
        }
        return contents
    }

    /// Two versions of one item's state: the later use, and the later
    /// decision about the star. The content is the later-used one's.
    static func merge(_ a: SyncMeta, _ b: SyncMeta) -> SyncMeta {
        var result = a.lastUsedAt >= b.lastUsedAt ? a : b
        let other = a.lastUsedAt >= b.lastUsedAt ? b : a
        let favorite = laterFavorite(
            (result.isFavorite, result.favoriteChangedAt),
            (other.isFavorite, other.favoriteChangedAt)
        )
        result.isFavorite = favorite.isFavorite
        result.favoriteChangedAt = favorite.changedAt
        return result
    }

    /// Which of two decisions about the star stands: the later one, and at
    /// the very same moment the one that keeps the item.
    static func laterFavorite(
        _ a: (isFavorite: Bool, changedAt: SyncTime?),
        _ b: (isFavorite: Bool, changedAt: SyncTime?)
    ) -> (isFavorite: Bool, changedAt: SyncTime?) {
        let timeA = a.changedAt ?? 0
        let timeB = b.changedAt ?? 0
        if timeA != timeB { return timeA > timeB ? a : b }
        return a.isFavorite || !b.isFavorite ? a : b
    }

    /// An item's content, or `nil` if it is not here yet, or belongs to a
    /// different version of the item than `stamp` names.
    func payload(hash: String, stamp: String) -> SyncPayload? {
        var pending = 0
        guard let data = read(itemsDirectory.appendingPathComponent(Self.payloadName(hash: hash)), pending: &pending),
              let payload = try? PropertyListDecoder().decode(SyncPayload.self, from: data),
              payload.stamp == stamp, payload.contentHash == hash,
              payload.version <= SyncPayload.currentVersion
        else { return nil }
        return payload
    }

    // MARK: Writing

    func write(_ payload: SyncPayload) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try protected(encoder.encode(payload)).write(
            to: itemsDirectory.appendingPathComponent(Self.payloadName(hash: payload.contentHash)),
            options: .atomic
        )
    }

    func write(_ meta: SyncMeta) throws {
        try protected(JSONEncoder().encode(meta)).write(
            to: itemsDirectory.appendingPathComponent(Self.metaName(hash: meta.contentHash)),
            options: .atomic
        )
    }

    func writeTombstone(hash: String, deletedAt: SyncTime) throws {
        try protected(JSONEncoder().encode(SyncTombstone(contentHash: hash, deletedAt: deletedAt))).write(
            to: deletedDirectory.appendingPathComponent(Self.tombstoneName(hash: hash)),
            options: .atomic
        )
    }

    func writeClearMarker(device: String, clearedAt: SyncTime) throws {
        try protected(JSONEncoder().encode(SyncClearMarker(clearedAt: clearedAt))).write(
            to: deletedDirectory.appendingPathComponent("clear-\(device).json"),
            options: .atomic
        )
    }

    /// Removes an item's content and state.
    func removeItem(hash: String) {
        for name in [Self.metaName(hash: hash), Self.payloadName(hash: hash)] {
            try? FileManager.default.removeItem(at: itemsDirectory.appendingPathComponent(name))
        }
    }

    func removeTombstone(hash: String) {
        try? FileManager.default.removeItem(at: deletedDirectory.appendingPathComponent(Self.tombstoneName(hash: hash)))
    }

    func remove(_ urls: [URL]) {
        for url in urls {
            try? FileManager.default.removeItem(at: url)
        }
    }

    // MARK: File names

    static func metaName(hash: String) -> String { hash + ".meta.json" }
    static func payloadName(hash: String) -> String { hash + ".payload" }
    static func tombstoneName(hash: String) -> String { hash + ".json" }

    /// The content hash a file name starts with: 64 hexadecimal digits.
    /// iCloud names a second copy "<name> 2.<extension>", which still
    /// starts with the hash.
    static func hash(inFileName name: String) -> String? {
        let prefix = name.prefix(64)
        guard prefix.count == 64, prefix.allSatisfy({ $0.isHexDigit && ($0.isNumber || $0.isLowercase) }) else {
            return nil
        }
        return String(prefix)
    }

    // MARK: Files

    private func files(in directory: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        )
    }

    /// Reads a file that is on this Mac. A file iCloud has listed but not
    /// downloaded is asked for and counted, and read on a later pass.
    private func read(_ url: URL, pending: inout Int) -> Data? {
        let keys: Set<URLResourceKey> = [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]
        if let values = try? url.resourceValues(forKeys: keys),
           values.isUbiquitousItem == true,
           let status = values.ubiquitousItemDownloadingStatus,
           status != .current {
            try? FileManager.default.startDownloadingUbiquitousItem(at: url)
            pending += 1
            return nil
        }
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let vault { return try? vault.open(data) }
        return data
    }
}
