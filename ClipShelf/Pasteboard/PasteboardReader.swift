import AppKit
import ImageIO

/// The settings that decide whether a clipboard change is stored.
struct CaptureOptions: Equatable {
    /// A single item larger than this is skipped silently.
    static let defaultMaxBytes = 20 * 1024 * 1024

    var collectMode: CollectMode = .all
    var universalClipboardEnabled: Bool = true
    /// Keep what password managers mark as secret, as hidden items.
    var recordsPasswords: Bool = false
    var maxBytes: Int = CaptureOptions.defaultMaxBytes
}

enum SkipReason: Equatable {
    /// Marked `org.nspasteboard.ConcealedType` (password managers), while
    /// keeping passwords is off; or marked so and not text.
    case concealed
    /// Marked transient or auto-generated.
    case transient
    /// From another device while Universal Clipboard collection is off.
    case universalClipboardDisabled
    /// Excluded by the "Collect from clipboard" setting.
    case filteredByCollectMode
    /// Larger than the per-item cap.
    case tooLarge
    /// Nothing storable on the pasteboard.
    case empty
}

enum CaptureResult: Equatable {
    case captured(CapturedClip)
    case skipped(SkipReason)
}

/// Turns the current contents of a pasteboard into a `CapturedClip`, applying
/// every privacy and size rule on the way.
enum PasteboardReader {
    static func capture(
        from pasteboard: NSPasteboard,
        options: CaptureOptions,
        source: SourceApp?
    ) -> CaptureResult {
        let items = pasteboard.pasteboardItems ?? []
        var declaredTypes = Set(pasteboard.types ?? [])
        for item in items {
            declaredTypes.formUnion(item.types)
        }
        guard !items.isEmpty, !declaredTypes.isEmpty else { return .skipped(.empty) }

        // Privacy markers are checked before any content is read.
        let isConcealed = !declaredTypes.isDisjoint(with: PasteboardTypeInfo.concealedMarkers)
        if isConcealed && !options.recordsPasswords {
            return .skipped(.concealed)
        }
        if !declaredTypes.isDisjoint(with: PasteboardTypeInfo.transientMarkers) {
            return .skipped(.transient)
        }

        let isRemote = declaredTypes.contains(.remoteClipboard)
        if isRemote && !options.universalClipboardEnabled {
            return .skipped(.universalClipboardDisabled)
        }
        // The frontmost app is not where a Universal Clipboard item came from.
        let context = Context(options: options, isRemote: isRemote, source: isRemote ? nil : source)

        if isConcealed {
            return captureSecret(items, context: context)
        }

        if let result = captureFiles(items, context: context) {
            return result
        }

        let plainText = items.compactMap { $0.string(forType: .string) }.joined(separator: "\n")
        let hasText = !plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        // An image wins when there is no text, or when the only text is the
        // image's address (browsers add it to "Copy Image").
        if let candidate = bestImageCandidate(in: items), !hasText || isSingleURL(plainText),
           let result = captureImage(candidate, context: context) {
            return result
        }
        if let result = captureText(items, plainText: plainText, context: context) {
            return result
        }
        // Neither files, a picture nor text: keep it as it is.
        return captureData(items, context: context)
    }

    // MARK: Secrets

    /// A secret is kept as its plain text and nothing else: no formatting to
    /// draw on a card, no second copy of it in the searchable text.
    private static func captureSecret(_ items: [NSPasteboardItem], context: Context) -> CaptureResult {
        var representations: [CapturedRepresentation] = []
        var strings: [String] = []
        var byteSize = 0

        for (index, item) in items.enumerated() {
            guard let string = item.string(forType: .string), !string.isEmpty else { continue }
            let data = Data(string.utf8)
            byteSize += data.count
            guard byteSize <= context.options.maxBytes else { return .skipped(.tooLarge) }
            strings.append(string)
            representations.append(CapturedRepresentation(
                itemIndex: index,
                type: NSPasteboard.PasteboardType.string.rawValue,
                data: data
            ))
        }

        let secret = strings.joined(separator: "\n")
        // A secret that is not text (a picture, a file) could not be hidden.
        guard !secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .skipped(.concealed)
        }
        return .captured(CapturedClip(
            kind: .secret,
            text: "",
            representations: representations,
            image: nil,
            hasRichText: false,
            isRemote: context.isRemote,
            source: context.source,
            byteSize: byteSize,
            contentHash: ContentHash.secret(secret),
            label: ClipKind.secretTitle
        ))
    }

    // MARK: Files

    private struct Context {
        var options: CaptureOptions
        var isRemote: Bool
        var source: SourceApp?
    }

    private static func captureFiles(_ items: [NSPasteboardItem], context: Context) -> CaptureResult? {
        var representations: [CapturedRepresentation] = []
        var urls: [URL] = []

        for (index, item) in items.enumerated() {
            guard let string = item.string(forType: .fileURL),
                  let url = URL(string: string),
                  url.isFileURL
            else { continue }

            urls.append(url)
            representations.append(CapturedRepresentation(
                itemIndex: index,
                type: NSPasteboard.PasteboardType.fileURL.rawValue,
                data: Data(string.utf8)
            ))
            // Finder also provides the file name as plain text; keep it so
            // pasting into a text field still gives the name.
            if let name = item.data(forType: .string) {
                representations.append(CapturedRepresentation(
                    itemIndex: index,
                    type: NSPasteboard.PasteboardType.string.rawValue,
                    data: name
                ))
            }
        }

        guard !urls.isEmpty else { return nil }
        guard context.options.collectMode == .all else { return .skipped(.filteredByCollectMode) }

        let byteSize = representations.reduce(0) { $0 + $1.data.count }
        guard byteSize <= context.options.maxBytes else { return .skipped(.tooLarge) }

        return .captured(CapturedClip(
            kind: .file,
            text: urls.map(\.path).joined(separator: "\n"),
            representations: representations,
            image: nil,
            hasRichText: false,
            isRemote: context.isRemote,
            source: context.source,
            byteSize: byteSize,
            contentHash: ContentHash.files(urls.map(\.absoluteString))
        ))
    }

    // MARK: Images

    private struct ImageCandidate {
        var item: NSPasteboardItem
        var type: NSPasteboard.PasteboardType
        var rank: Int
    }

    private static func bestImageCandidate(in items: [NSPasteboardItem]) -> ImageCandidate? {
        var best: ImageCandidate?
        for item in items {
            for type in item.types {
                guard let rank = PasteboardTypeInfo.imageRank(type) else { continue }
                if best == nil || rank < best!.rank {
                    best = ImageCandidate(item: item, type: type, rank: rank)
                }
            }
        }
        return best
    }

    /// Returns `nil` when the data cannot be read as a picture; the copy is
    /// then kept some other way.
    private static func captureImage(_ candidate: ImageCandidate, context: Context) -> CaptureResult? {
        guard context.options.collectMode != .textOnly else { return .skipped(.filteredByCollectMode) }
        guard let data = candidate.item.data(forType: candidate.type), !data.isEmpty else { return nil }
        guard data.count <= context.options.maxBytes else { return .skipped(.tooLarge) }
        guard let size = pixelSize(of: data) else { return nil }

        // What else the app offered with the picture: its own format (so a
        // shape pastes back into its app as a shape), a PDF, the address it
        // was copied from. Other encodings of the same picture are left out.
        var companions: [CapturedRepresentation] = []
        var companionBytes = 0
        for type in candidate.item.types where type != candidate.type {
            if PasteboardTypeInfo.isMarker(type) || PasteboardTypeInfo.imageRank(type) != nil { continue }
            guard let companion = candidate.item.data(forType: type), !companion.isEmpty else { continue }
            companionBytes += companion.count
            if data.count + companionBytes > context.options.maxBytes {
                // The picture alone still fits.
                companions = []
                companionBytes = 0
                break
            }
            companions.append(CapturedRepresentation(itemIndex: 0, type: type.rawValue, data: companion))
        }

        let image = CapturedImage(
            data: data,
            type: candidate.type.rawValue,
            fileExtension: PasteboardTypeInfo.fileExtension(for: candidate.type),
            width: size.width,
            height: size.height
        )
        return .captured(CapturedClip(
            kind: .image,
            text: "",
            representations: companions,
            image: image,
            hasRichText: false,
            isRemote: context.isRemote,
            source: context.source,
            byteSize: data.count + companionBytes,
            contentHash: ContentHash.image(data)
        ))
    }

    /// Reads the pixel dimensions from the image header without decoding the bitmap.
    private static func pixelSize(of data: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0, height > 0
        else { return nil }
        return (width, height)
    }

    // MARK: Text

    /// Returns `nil` when the clipboard holds no text in any form.
    private static func captureText(
        _ items: [NSPasteboardItem],
        plainText: String,
        context: Context
    ) -> CaptureResult? {
        var representations: [CapturedRepresentation] = []
        var byteSize = 0
        var hasRichText = false

        for (index, item) in items.enumerated() {
            for type in item.types {
                if PasteboardTypeInfo.isMarker(type) || PasteboardTypeInfo.isPictureRendering(type) {
                    continue
                }
                guard let data = item.data(forType: type), !data.isEmpty else { continue }

                byteSize += data.count
                guard byteSize <= context.options.maxBytes else { return .skipped(.tooLarge) }

                representations.append(CapturedRepresentation(itemIndex: index, type: type.rawValue, data: data))
                if PasteboardTypeInfo.richTextTypes.contains(type) {
                    hasRichText = true
                }
            }
        }

        var text = plainText
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            // A few apps provide formatted text without a plain-text version.
            text = plainTextFromRichRepresentations(representations) ?? ""
        }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            // An address offered only as a URL, not also as text.
            text = items.compactMap { $0.string(forType: .URL) }.joined(separator: "\n")
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        guard text.utf8.count <= context.options.maxBytes else { return .skipped(.tooLarge) }

        let kind: ClipKind
        if isSingleURL(text) {
            kind = .url
        } else if hasRichText {
            kind = .richText
        } else {
            kind = .text
        }

        return .captured(CapturedClip(
            kind: kind,
            text: text,
            representations: representations,
            image: nil,
            hasRichText: hasRichText,
            isRemote: context.isRemote,
            source: context.source,
            byteSize: max(byteSize, text.utf8.count),
            contentHash: ContentHash.text(text),
            richPreview: hasRichText ? RichPreviewCodec.encodedPreview(from: representations) : nil
        ))
    }

    // MARK: Everything else

    /// Keeps a copy that is neither files, a picture nor text, in every
    /// format the app offered: a shape from a drawing app, a PDF, a contact,
    /// a color, a track.
    private static func captureData(_ items: [NSPasteboardItem], context: Context) -> CaptureResult {
        // Text that turned out to be blank is still text, and nothing to keep.
        let offersText = items.contains { item in
            item.types.contains { $0 == .string || PasteboardTypeInfo.richTextTypes.contains($0) }
        }
        guard !offersText else { return .skipped(.empty) }
        guard context.options.collectMode == .all else { return .skipped(.filteredByCollectMode) }

        var representations: [CapturedRepresentation] = []
        var byteSize = 0
        for (index, item) in items.enumerated() {
            for type in item.types where !PasteboardTypeInfo.isMarker(type) {
                guard let data = item.data(forType: type), !data.isEmpty else { continue }
                byteSize += data.count
                guard byteSize <= context.options.maxBytes else { return .skipped(.tooLarge) }
                representations.append(CapturedRepresentation(itemIndex: index, type: type.rawValue, data: data))
            }
        }
        guard !representations.isEmpty else { return .skipped(.empty) }

        let flavor = DataFlavor.flavor(ofTypes: representations.map(\.type))
        return .captured(CapturedClip(
            kind: .data,
            text: "",
            representations: representations,
            image: nil,
            hasRichText: false,
            isRemote: context.isRemote,
            source: context.source,
            byteSize: byteSize,
            contentHash: ContentHash.data(representations),
            label: flavor.title
        ))
    }

    private static func plainTextFromRichRepresentations(_ representations: [CapturedRepresentation]) -> String? {
        func data(for type: NSPasteboard.PasteboardType) -> Data? {
            representations.first { $0.type == type.rawValue }?.data
        }

        if let rtf = data(for: .rtf), let attributed = NSAttributedString(rtf: rtf, documentAttributes: nil) {
            return attributed.string
        }
        if let rtfd = data(for: .flatRTFD) ?? data(for: .rtfd),
           let attributed = NSAttributedString(rtfd: rtfd, documentAttributes: nil) {
            return attributed.string
        }
        if let html = data(for: .html) {
            // The HTML importer uses WebKit and must run on the main thread.
            let convert = {
                NSAttributedString(html: html, documentAttributes: nil)?.string
            }
            return Thread.isMainThread ? convert() : DispatchQueue.main.sync(execute: convert)
        }
        return nil
    }

    /// True when `text` is exactly one web-style address.
    static func isSingleURL(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.count <= 2_048,
              trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased()
        else { return false }

        switch scheme {
        case "http", "https", "ftp", "sftp", "ssh":
            return !(components.host ?? "").isEmpty
        case "mailto":
            return !components.path.isEmpty
        default:
            return false
        }
    }
}
