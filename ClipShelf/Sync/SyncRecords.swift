import Foundation

/// Times in the sync folder are whole milliseconds since 1970, which is also
/// the precision the database keeps, so a time compares equal on every Mac.
typealias SyncTime = Int64

extension Date {
    var syncTime: SyncTime {
        SyncTime((timeIntervalSince1970 * 1_000).rounded())
    }

    init(syncTime: SyncTime) {
        // A quarter of a millisecond up, so that storing the date with
        // millisecond precision cannot round it down to the one before.
        self.init(timeIntervalSince1970: (Double(syncTime) + 0.25) / 1_000)
    }
}

/// The small, changeable part of an item in the sync folder: when it was
/// last used and whether it is a favorite.
struct SyncMeta: Codable, Equatable {
    static let currentVersion = 1

    var version = SyncMeta.currentVersion
    var contentHash: String
    /// Which content file this state belongs to; see `SyncPayload.stamp`.
    var stamp: String
    var lastUsedAt: SyncTime
    var isFavorite: Bool
    var favoriteChangedAt: SyncTime?
    /// The Mac that wrote this file last. For troubleshooting only.
    var device: String

    /// The last time anybody did something with the item. A deletion only
    /// applies to an item that has not been touched since.
    var lastActivity: SyncTime {
        max(lastUsedAt, favoriteChangedAt ?? 0)
    }
}

/// The content of an item in the sync folder: everything that was copied.
struct SyncPayload: Codable, Equatable {
    static let currentVersion = 1

    struct Representation: Codable, Equatable {
        var itemIndex: Int
        var type: String
        var data: Data
    }

    struct Image: Codable, Equatable {
        var data: Data
        var type: String
        var fileExtension: String
        var width: Int
        var height: Int
    }

    var version = SyncPayload.currentVersion
    /// A new value every time the content is written, repeated in the
    /// item's `SyncMeta`. The two files arrive separately; a reader uses
    /// them only when their stamps agree.
    var stamp: String
    var contentHash: String
    var kind: String
    var text: String
    var label: String?
    var hasRichText: Bool
    var isRemote: Bool
    var sourceBundleID: String?
    var sourceAppName: String?
    var byteSize: Int
    var createdAt: SyncTime
    var representations: [Representation]
    var image: Image?
    var previewRTF: Data?
    var previewBackground: String?
}

extension SyncPayload {
    init(_ item: SyncedItem) {
        let clip = item.clip
        self.init(
            stamp: item.stamp,
            contentHash: clip.contentHash,
            kind: clip.kind.rawValue,
            text: clip.text,
            label: clip.label,
            hasRichText: clip.hasRichText,
            isRemote: clip.isRemote,
            sourceBundleID: clip.source?.bundleID,
            sourceAppName: clip.source?.name,
            byteSize: clip.byteSize,
            createdAt: item.createdAt.syncTime,
            representations: clip.representations.map {
                Representation(itemIndex: $0.itemIndex, type: $0.type, data: $0.data)
            },
            image: clip.image.map {
                Image(data: $0.data, type: $0.type, fileExtension: $0.fileExtension, width: $0.width, height: $0.height)
            },
            previewRTF: clip.richPreview?.rtf,
            previewBackground: clip.richPreview?.background
        )
    }

    /// The item this content and `meta` describe, or `nil` if it is of a
    /// kind this version of the app does not know.
    func syncedItem(with meta: SyncMeta) -> SyncedItem? {
        guard let kind = ClipKind(rawValue: kind) else { return nil }
        let clip = CapturedClip(
            kind: kind,
            text: text,
            representations: representations.map {
                CapturedRepresentation(itemIndex: $0.itemIndex, type: $0.type, data: $0.data)
            },
            image: image.map {
                CapturedImage(data: $0.data, type: $0.type, fileExtension: $0.fileExtension, width: $0.width, height: $0.height)
            },
            hasRichText: hasRichText,
            isRemote: isRemote,
            source: sourceBundleID == nil && sourceAppName == nil
                ? nil
                : SourceApp(bundleID: sourceBundleID, name: sourceAppName),
            byteSize: byteSize,
            contentHash: contentHash,
            richPreview: previewRTF.map { EncodedRichPreview(rtf: $0, background: previewBackground) },
            label: label
        )
        return SyncedItem(
            clip: clip,
            createdAt: Date(syncTime: createdAt),
            lastUsedAt: Date(syncTime: meta.lastUsedAt),
            isFavorite: meta.isFavorite,
            favoriteChangedAt: meta.favoriteChangedAt.map(Date.init(syncTime:)),
            stamp: stamp
        )
    }
}

/// "This item was deleted", for the Macs that still have it.
struct SyncTombstone: Codable, Equatable {
    var contentHash: String
    var deletedAt: SyncTime
}

/// "History was cleared", for the Macs that still have what was cleared.
struct SyncClearMarker: Codable, Equatable {
    var clearedAt: SyncTime
}
