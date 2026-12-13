import AppKit
import Foundation
@testable import ClipShelf

/// A clock tests can move by hand.
final class TestClock {
    var date = Date(timeIntervalSince1970: 1_800_000_000)

    func advance(by interval: TimeInterval) {
        date = date.addingTimeInterval(interval)
    }
}

/// A `HistoryStore` in a throwaway folder, removed when the fixture goes away.
final class StoreFixture {
    let directory: URL
    let clock = TestClock()
    let store: HistoryStore

    init(vault: Vault? = nil) throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClipShelfTests-" + UUID().uuidString, isDirectory: true)
        let clock = self.clock
        store = try HistoryStore(directory: directory, vault: vault, now: { clock.date })
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }
}

/// A private pasteboard, so tests never touch the real clipboard.
final class ScratchPasteboard {
    let pasteboard: NSPasteboard

    init() {
        pasteboard = NSPasteboard(name: NSPasteboard.Name("ClipShelfTests-" + UUID().uuidString))
        pasteboard.clearContents()
    }

    deinit {
        pasteboard.releaseGlobally()
    }
}

/// Real files in a throwaway folder, for tests that copy file references.
final class TemporaryFiles {
    let directory: URL
    let urls: [URL]

    init(names: [String]) throws {
        // Resolve /var -> /private/var so paths compare equal after a
        // round trip through the pasteboard.
        let directory = FileManager.default.temporaryDirectory
            .resolvingSymlinksInPath()
            .appendingPathComponent("ClipShelfTests-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let urls = names.map { directory.appendingPathComponent($0, isDirectory: false) }
        for url in urls {
            try Data("test".utf8).write(to: url)
        }
        self.directory = directory
        self.urls = urls
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }
}

extension CapturedClip {
    /// A plain-text clip, as the reader would produce it.
    static func plainText(_ text: String, from app: String? = nil, bundleID: String? = nil) -> CapturedClip {
        let data = Data(text.utf8)
        return CapturedClip(
            kind: .text,
            text: text,
            representations: [
                CapturedRepresentation(itemIndex: 0, type: NSPasteboard.PasteboardType.string.rawValue, data: data)
            ],
            image: nil,
            hasRichText: false,
            isRemote: false,
            source: app == nil && bundleID == nil ? nil : SourceApp(bundleID: bundleID, name: app),
            byteSize: data.count,
            contentHash: ContentHash.text(text)
        )
    }
}

extension CapturedClip {
    /// A formatted-text clip carrying RTF, as the reader would produce it.
    static func richText(
        _ text: String,
        font: NSFont = .boldSystemFont(ofSize: 16),
        color: NSColor = .systemRed,
        from app: String? = nil,
        bundleID: String? = nil
    ) -> CapturedClip {
        let attributed = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        let rtf = attributed.rtf(
            from: NSRange(location: 0, length: attributed.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )!
        let representations = [
            CapturedRepresentation(itemIndex: 0, type: NSPasteboard.PasteboardType.string.rawValue, data: Data(text.utf8)),
            CapturedRepresentation(itemIndex: 0, type: NSPasteboard.PasteboardType.rtf.rawValue, data: rtf),
        ]
        return CapturedClip(
            kind: .richText,
            text: text,
            representations: representations,
            image: nil,
            hasRichText: true,
            isRemote: false,
            source: app == nil && bundleID == nil ? nil : SourceApp(bundleID: bundleID, name: app),
            byteSize: representations.reduce(0) { $0 + $1.data.count },
            contentHash: ContentHash.text(text),
            richPreview: RichPreviewCodec.encodedPreview(from: representations)
        )
    }

    /// A formatted-text clip whose only formatting is HTML.
    static func htmlText(_ text: String, html: String) -> CapturedClip {
        let representations = [
            CapturedRepresentation(itemIndex: 0, type: NSPasteboard.PasteboardType.string.rawValue, data: Data(text.utf8)),
            CapturedRepresentation(itemIndex: 0, type: NSPasteboard.PasteboardType.html.rawValue, data: Data(html.utf8)),
        ]
        return CapturedClip(
            kind: .richText,
            text: text,
            representations: representations,
            image: nil,
            hasRichText: true,
            isRemote: false,
            source: nil,
            byteSize: representations.reduce(0) { $0 + $1.data.count },
            contentHash: ContentHash.text(text)
        )
    }

    /// An image clip, as the reader would produce it.
    static func image(width: Int, height: Int, color: NSColor = .systemBlue) -> CapturedClip {
        let data = TestImages.png(width: width, height: height, color: color)
        return CapturedClip(
            kind: .image,
            text: "",
            representations: [],
            image: CapturedImage(data: data, type: "public.png", fileExtension: "png", width: width, height: height),
            hasRichText: false,
            isRemote: false,
            source: nil,
            byteSize: data.count,
            contentHash: ContentHash.image(data)
        )
    }
}

/// Waits, letting the main run loop work, until `condition` holds.
@MainActor
func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() {
        if Date() > deadline { return false }
        try? await Task.sleep(nanoseconds: 20_000_000)
    }
    return true
}

enum TestImages {
    /// PNG data for a solid-color image of the given pixel size.
    static func png(width: Int, height: Int, color: NSColor = .systemBlue) -> Data {
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        color.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.representation(using: .png, properties: [:])!
    }
}

extension CaptureResult {
    var clip: CapturedClip? {
        if case .captured(let clip) = self { return clip }
        return nil
    }
}
