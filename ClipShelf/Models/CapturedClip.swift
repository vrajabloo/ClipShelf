import CryptoKit
import Foundation

/// The app a copy came from.
struct SourceApp: Equatable {
    var bundleID: String?
    var name: String?
}

struct CapturedRepresentation: Equatable {
    var itemIndex: Int
    var type: String
    var data: Data
}

struct CapturedImage: Equatable {
    var data: Data
    /// Uniform type identifier of `data`.
    var type: String
    var fileExtension: String
    var width: Int
    var height: Int
}

/// The start of a formatted item, stored in a form the list can load quickly
/// on a background thread. Derived data: it is never written back to the
/// clipboard.
struct EncodedRichPreview: Equatable {
    /// RTF of the first `RichPreviewCodec.maxCharacters` characters.
    var rtf: Data
    /// Page background as `#RRGGBBAA`, when the source specified one.
    var background: String?
}

/// A clipboard change that passed every filter and is ready to be stored.
struct CapturedClip: Equatable {
    var kind: ClipKind
    var text: String
    var representations: [CapturedRepresentation]
    var image: CapturedImage?
    var hasRichText: Bool
    var isRemote: Bool
    var source: SourceApp?
    var byteSize: Int
    var contentHash: String
    /// Present when the formatting could be read without the main thread
    /// (RTF, RTFD). HTML-only items get theirs later, from `HTMLPreviewConverter`.
    var richPreview: EncodedRichPreview? = nil
    /// What the card says about an item that has no text of its own (see
    /// `DataFlavor`). It is shown and searched, and never pasted.
    var label: String? = nil

    /// The HTML representation, if the clip has one.
    var htmlData: Data? {
        representations.first { $0.type == "public.html" }?.data
    }
}

/// Canonical content hashes used for de-duplication.
///
/// Text items hash their plain text only, so the same words copied with and
/// without formatting count as one item; the newest copy's formatting wins.
enum ContentHash {
    static func text(_ string: String) -> String {
        digest(tag: "text", Data(string.utf8))
    }

    /// A secret is a different item from the same characters copied openly,
    /// so that copying them from a note does not uncover the secret's card.
    static func secret(_ string: String) -> String {
        digest(tag: "secret", Data(string.utf8))
    }

    static func files(_ urls: [String]) -> String {
        digest(tag: "file", Data(urls.joined(separator: "\n").utf8))
    }

    static func image(_ data: Data) -> String {
        digest(tag: "image", data)
    }

    /// For content kept as it is: every format's name and bytes, in order.
    static func data(_ representations: [CapturedRepresentation]) -> String {
        var hasher = SHA256()
        hasher.update(data: Data("data:".utf8))
        for representation in representations {
            hasher.update(data: Data("\(representation.itemIndex):\(representation.type):\(representation.data.count):".utf8))
            hasher.update(data: representation.data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func digest(tag: String, _ data: Data) -> String {
        var hasher = SHA256()
        hasher.update(data: Data((tag + ":").utf8))
        hasher.update(data: data)
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
