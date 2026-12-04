import AppKit

/// Supplies what cards draw: styled plain text, decoded rich text, and image
/// thumbnails.
///
/// Requests return immediately with whatever is cached. Anything missing is
/// loaded on a background queue; `onReady` then fires on the main thread so
/// the card can be refreshed. Nothing here blocks scrolling.
@MainActor
final class PreviewLoader {
    /// Called on the main thread when more content for an item is available.
    var onReady: ((Int64) -> Void)?

    private let store: HistoryStore
    private let htmlConverter: HTMLPreviewConverter

    private let plainCache = NSCache<NSNumber, NSAttributedString>()
    private let richCache = NSCache<NSNumber, RichPreview>()
    private let thumbnailCache = NSCache<NSNumber, NSImage>()

    private var loadingRich = Set<Int64>()
    private var loadingThumbnails = Set<Int64>()
    /// Items known to have no rich preview (yet), so they are not retried on
    /// every redraw.
    private var withoutRichPreview = Set<Int64>()
    private var withoutThumbnail = Set<Int64>()

    private let workQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = AppInfo.bundleIdentifier + ".previews"
        queue.maxConcurrentOperationCount = 2
        queue.qualityOfService = .userInitiated
        return queue
    }()

    init(store: HistoryStore, htmlConverter: HTMLPreviewConverter) {
        self.store = store
        self.htmlConverter = htmlConverter
        plainCache.countLimit = 600
        richCache.countLimit = 300
        thumbnailCache.countLimit = 200
    }

    // MARK: Plain text

    func plainText(for item: ClipSummary) -> NSAttributedString {
        let key = NSNumber(value: item.id)
        if let cached = plainCache.object(forKey: key) { return cached }

        let text = item.kind == .file ? PlainTextStyler.fileNames(fromPaths: item.preview) : item.preview
        let attributed = PlainTextStyler.attributedString(for: text)
        plainCache.setObject(attributed, forKey: key)
        return attributed
    }

    // MARK: Rich text

    /// The formatted preview, or `nil` while it is loading or if the item has
    /// none. The card shows plain text in the meantime.
    func richText(for item: ClipSummary) -> RichPreview? {
        guard item.hasRichText else { return nil }
        let id = item.id
        if let cached = richCache.object(forKey: NSNumber(value: id)) { return cached }
        guard !loadingRich.contains(id), !withoutRichPreview.contains(id) else { return nil }

        loadingRich.insert(id)
        let store = self.store
        workQueue.addOperation { [weak self] in
            let result = Self.loadRichPreview(id: id, store: store)
            DispatchQueue.main.async {
                self?.finishRichLoad(id: id, result: result)
            }
        }
        return nil
    }

    private enum RichLoadResult {
        case loaded(RichPreview)
        /// Only HTML is available; it has to be converted on the main thread.
        case needsHTMLConversion(Data)
        case unavailable
    }

    private nonisolated static func loadRichPreview(id: Int64, store: HistoryStore) -> RichLoadResult {
        do {
            if let encoded = try store.richPreview(for: id), let preview = RichPreviewCodec.decode(encoded) {
                return .loaded(preview)
            }
            // No stored preview: build one from the item's own formatting.
            let rtfTypes = [
                NSPasteboard.PasteboardType.rtf.rawValue,
                NSPasteboard.PasteboardType.flatRTFD.rawValue,
                NSPasteboard.PasteboardType.rtfd.rawValue,
            ]
            if let (type, data) = try store.representationData(for: id, types: rtfTypes) {
                let encoded = type == NSPasteboard.PasteboardType.rtf.rawValue
                    ? RichPreviewCodec.encodedPreview(fromRTF: data)
                    : RichPreviewCodec.encodedPreview(fromRTFD: data)
                if let encoded, let preview = RichPreviewCodec.decode(encoded) {
                    try store.setRichPreview(encoded, id: id)
                    return .loaded(preview)
                }
            }
            if let (_, html) = try store.representationData(for: id, types: ["public.html"]) {
                return .needsHTMLConversion(html)
            }
        } catch {
            Log.storage.error("Could not load a preview: \(error.localizedDescription, privacy: .public)")
        }
        return .unavailable
    }

    private func finishRichLoad(id: Int64, result: RichLoadResult) {
        loadingRich.remove(id)
        switch result {
        case .loaded(let preview):
            richCache.setObject(preview, forKey: NSNumber(value: id))
            onReady?(id)
        case .needsHTMLConversion(let html):
            withoutRichPreview.insert(id)
            htmlConverter.enqueue(id: id, html: html)
        case .unavailable:
            withoutRichPreview.insert(id)
        }
    }

    /// Call when an item's stored preview changed (a conversion finished, or
    /// the same words were copied again with different formatting).
    func richPreviewDidChange(id: Int64) {
        richCache.removeObject(forKey: NSNumber(value: id))
        withoutRichPreview.remove(id)
        onReady?(id)
    }

    // MARK: Thumbnails

    /// The thumbnail of an image item, or `nil` while it is loading.
    func thumbnail(for item: ClipSummary) -> NSImage? {
        guard let imageFile = item.imageFile else { return nil }
        let id = item.id
        if let cached = thumbnailCache.object(forKey: NSNumber(value: id)) { return cached }
        guard !loadingThumbnails.contains(id), !withoutThumbnail.contains(id) else { return nil }

        loadingThumbnails.insert(id)
        let images = store.images
        workQueue.addOperation { [weak self] in
            let thumbnail = Thumbnailer.thumbnail(forImageNamed: imageFile, in: images)
            DispatchQueue.main.async {
                self?.finishThumbnailLoad(id: id, thumbnail: thumbnail)
            }
        }
        return nil
    }

    private func finishThumbnailLoad(id: Int64, thumbnail: CGImage?) {
        loadingThumbnails.remove(id)
        guard let thumbnail else {
            withoutThumbnail.insert(id)
            return
        }
        let image = NSImage(cgImage: thumbnail, size: NSSize(width: thumbnail.width, height: thumbnail.height))
        thumbnailCache.setObject(image, forKey: NSNumber(value: id))
        onReady?(id)
    }
}
