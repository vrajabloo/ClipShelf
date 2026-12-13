import Foundation
import GRDB

/// What a history item fundamentally is. Drives how it is previewed and
/// described to VoiceOver.
enum ClipKind: String, Codable, CaseIterable, DatabaseValueConvertible {
    case text
    case richText
    case url
    case file
    case image
    /// Anything else an app put on the clipboard; see `DataFlavor`.
    case data
    /// Text a password manager marked as secret, kept only when the user
    /// asked for that. Its card never shows it, it cannot be found by what
    /// it says, and it is never synced.
    case secret

    /// What a secret item's card and VoiceOver call it.
    static let secretTitle = "Password"
}

/// A full history row, including the complete plain text.
///
/// The list UI works with `ClipSummary` instead, which leaves out the
/// potentially large `text` and `searchText` columns.
struct ClipItem: Codable, Equatable, Identifiable, FetchableRecord, MutablePersistableRecord {
    static let databaseTableName = "item"

    var id: Int64?
    var kind: ClipKind
    /// SHA-256 of the item's canonical content; unique, used for de-duplication.
    var contentHash: String
    /// Complete plain text. File paths (one per line) for file items, empty for images.
    var text: String
    /// Leading part of `text`, enough to fill a card.
    var preview: String
    /// `text` folded for search (see `TextFolding`).
    var searchText: String
    var createdAt: Date
    /// Sort key. Bumped when the same content is copied again.
    var lastUsedAt: Date
    var sourceBundleID: String?
    var sourceAppName: String?
    var sourceAppFolded: String
    /// Arrived from another Apple device through Universal Clipboard.
    var isRemote: Bool
    var isFavorite: Bool
    /// The item has RTF/HTML formatting in addition to plain text.
    var hasRichText: Bool
    var byteSize: Int
    /// File name inside the image store, for image items.
    var imageFile: String?
    /// Uniform type identifier of the stored image data.
    var imageType: String?
    var imageWidth: Int?
    var imageHeight: Int?
    /// RTF of the start of a formatted item, for the card preview.
    var previewRTF: Data?
    /// Page background of a formatted item as `#RRGGBBAA`.
    var previewBackground: String?
    /// Identifies the copy of this item's content in the sync folder; `nil`
    /// while the content here has not been written there (see `SyncEngine`).
    var syncStamp: String? = nil

    /// The value of `syncStamp` for content that was written to the sync
    /// folder and has changed since: it has to be written again, and if the
    /// item is deleted first the folder still has to be told.
    static let staleSyncStamp = ""
    /// When the star was last switched on or off, to settle which Mac's
    /// choice is the newer one.
    var favoriteChangedAt: Date? = nil

    mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}

extension ClipItem {
    /// Number of characters of text kept in `preview`. A card shows a few
    /// hundred at most; the rest is headroom for narrow glyphs.
    static let previewLength = 600

    /// The part of `text` shown on a card: leading blank lines are dropped so
    /// the card does not start empty, indentation is kept.
    static func makePreview(_ text: String) -> String {
        var start = text.startIndex
        var lineStart = start
        for index in text.indices {
            let character = text[index]
            if character.isNewline {
                lineStart = text.index(after: index)
            } else if !character.isWhitespace {
                start = lineStart
                break
            }
        }
        return String(text[start...].prefix(previewLength))
    }

    init(clip: CapturedClip, timestamp: Date) {
        self.init(
            id: nil,
            kind: clip.kind,
            contentHash: clip.contentHash,
            text: clip.text,
            preview: clip.label ?? Self.makePreview(clip.text),
            searchText: TextFolding.fold(clip.label ?? clip.text, full: true),
            createdAt: timestamp,
            lastUsedAt: timestamp,
            sourceBundleID: clip.source?.bundleID,
            sourceAppName: clip.source?.name,
            sourceAppFolded: TextFolding.fold(clip.source?.name ?? ""),
            isRemote: clip.isRemote,
            isFavorite: false,
            hasRichText: clip.hasRichText,
            byteSize: clip.byteSize,
            imageFile: nil,
            imageType: clip.image?.type,
            imageWidth: clip.image?.width,
            imageHeight: clip.image?.height,
            previewRTF: clip.richPreview?.rtf,
            previewBackground: clip.richPreview?.background
        )
    }

    /// Updates an existing row when the same content is copied again. The
    /// row keeps its identity, creation date, favorite state and image file.
    mutating func refresh(from clip: CapturedClip, timestamp: Date) {
        kind = clip.kind
        // The formats may differ from last time, so the content is synced
        // again; until then the folder holds it as it was.
        syncStamp = syncStamp == nil ? nil : ClipItem.staleSyncStamp
        lastUsedAt = timestamp
        sourceBundleID = clip.source?.bundleID
        sourceAppName = clip.source?.name
        sourceAppFolded = TextFolding.fold(clip.source?.name ?? "")
        isRemote = clip.isRemote
        hasRichText = clip.hasRichText
        byteSize = clip.byteSize
        if let richPreview = clip.richPreview {
            // The formatting may differ from the previous copy of the same words.
            previewRTF = richPreview.rtf
            previewBackground = richPreview.background
        } else if !clip.hasRichText {
            previewRTF = nil
            previewBackground = nil
        }
        // Otherwise the clip is HTML-only: keep the old preview on screen
        // until the converter delivers the new one.
    }
}

/// The lightweight projection of a history row that the list keeps in memory.
struct ClipSummary: Decodable, Equatable, Hashable, Identifiable, FetchableRecord {
    let id: Int64
    let kind: ClipKind
    var preview: String
    let createdAt: Date
    let lastUsedAt: Date
    let sourceBundleID: String?
    let sourceAppName: String?
    let isRemote: Bool
    let isFavorite: Bool
    let hasRichText: Bool
    let byteSize: Int
    let imageFile: String?
    let imageWidth: Int?
    let imageHeight: Int?

    static let selectedColumns = """
        id, kind, preview, createdAt, lastUsedAt, sourceBundleID, sourceAppName, \
        isRemote, isFavorite, hasRichText, byteSize, imageFile, imageWidth, imageHeight
        """
}

/// One original pasteboard representation of an item: the bytes an app put
/// on the clipboard for a given type. Restoring these is what gives a copy
/// back its original formatting.
struct ClipRepresentation: Codable, Equatable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "representation"

    var itemId: Int64
    /// Index of the pasteboard item this belongs to (several files can be copied at once).
    var itemIndex: Int
    /// Uniform type identifier, exactly as it appeared on the pasteboard.
    var type: String
    var data: Data
}

/// Everything needed to put an item back on the clipboard.
struct ClipPayload: Equatable {
    var item: ClipItem
    var representations: [ClipRepresentation]
    var imageData: Data?
}
