import AppKit
import Combine
import Testing
@testable import ClipShelf

@Suite("Preview storage")
struct PreviewStorageTests {
    @Test("A formatted clip stores its card preview")
    func richPreviewIsStored() throws {
        let fixture = try StoreFixture()
        let id = try fixture.store.save(.richText("Styled words")).id

        let encoded = try #require(try fixture.store.richPreview(for: id))
        #expect(RichPreviewCodec.decode(encoded)?.text.string == "Styled words")
    }

    @Test("Plain text has no rich preview")
    func plainTextHasNoRichPreview() throws {
        let fixture = try StoreFixture()
        let id = try fixture.store.save(.plainText("Plain words")).id
        #expect(try fixture.store.richPreview(for: id) == nil)
        #expect(try fixture.store.richPreview(for: 9_999) == nil)
    }

    @Test("A converted HTML preview can be added later")
    func setRichPreview() throws {
        let fixture = try StoreFixture()
        let id = try fixture.store.save(.htmlText("From the web", html: "<b>From the web</b>")).id
        #expect(try fixture.store.richPreview(for: id) == nil)

        let preview = try #require(RichPreviewCodec.encode(
            NSAttributedString(string: "From the web", attributes: [.font: NSFont.boldSystemFont(ofSize: 14)]),
            background: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        ))
        try fixture.store.setRichPreview(preview, id: id)
        #expect(try fixture.store.richPreview(for: id) == preview)
    }

    @Test("Copying the same words again updates the preview to the new formatting")
    func recopyReplacesPreview() throws {
        let fixture = try StoreFixture()
        let id = try fixture.store.save(.richText("Same words", font: .systemFont(ofSize: 12))).id
        let first = try #require(try fixture.store.richPreview(for: id))

        #expect(try fixture.store.save(.richText("Same words", font: .boldSystemFont(ofSize: 30))) == .movedToTop(id))
        let second = try #require(try fixture.store.richPreview(for: id))
        #expect(second != first)
        let font = try #require(RichPreviewCodec.decode(second)?.text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        #expect(font.pointSize == 30)
    }

    @Test("Copying the same words as plain text drops the preview")
    func recopyAsPlainTextDropsPreview() throws {
        let fixture = try StoreFixture()
        let id = try fixture.store.save(.richText("Same words")).id
        #expect(try fixture.store.save(.plainText("Same words")) == .movedToTop(id))
        #expect(try fixture.store.richPreview(for: id) == nil)
        #expect(try fixture.store.item(id: id)?.hasRichText == false)
    }

    @Test("Copying the same words as HTML keeps the old preview until the new one is ready")
    func recopyAsHTMLKeepsPreview() throws {
        let fixture = try StoreFixture()
        let id = try fixture.store.save(.richText("Same words")).id
        let first = try #require(try fixture.store.richPreview(for: id))

        #expect(try fixture.store.save(.htmlText("Same words", html: "<i>Same words</i>")) == .movedToTop(id))
        #expect(try fixture.store.richPreview(for: id) == first)
    }

    @Test("The first available representation is returned in order of preference")
    func representationData() throws {
        let fixture = try StoreFixture()
        let id = try fixture.store.save(.htmlText("Words", html: "<b>Words</b>")).id

        let rtf = NSPasteboard.PasteboardType.rtf.rawValue
        let html = NSPasteboard.PasteboardType.html.rawValue
        #expect(try fixture.store.representationData(for: id, types: [rtf]) == nil)

        let found = try #require(try fixture.store.representationData(for: id, types: [rtf, html]))
        #expect(found.type == html)
        #expect(found.data == Data("<b>Words</b>".utf8))
    }

    @Test("An image gets a thumbnail that is removed with it")
    func thumbnailLifecycle() throws {
        let fixture = try StoreFixture()
        let images = fixture.store.images
        let id = try fixture.store.save(.image(width: 1_200, height: 900)).id
        let fileName = try #require(try fixture.store.item(id: id)?.imageFile)

        #expect(images.allThumbnailedNames() == [fileName])
        let thumbnail = try #require(Thumbnailer.thumbnail(forImageNamed: fileName, in: images))
        #expect(thumbnail.width < 1_200)

        try fixture.store.delete(id: id)
        #expect(images.allFileNames().isEmpty)
        #expect(images.allThumbnailedNames().isEmpty)
    }

    @Test("Thumbnails without an image are swept away")
    func orphanedThumbnails() throws {
        let fixture = try StoreFixture()
        let images = fixture.store.images
        let id = try fixture.store.save(.image(width: 600, height: 400)).id
        let fileName = try #require(try fixture.store.item(id: id)?.imageFile)
        try Data("stray".utf8).write(to: images.thumbnailURL(for: "gone.png"))

        try fixture.store.removeOrphanedImages()
        #expect(images.allThumbnailedNames() == [fileName])
        #expect(images.allFileNames() == [fileName])
    }

    @Test("Observation delivers the history at once and again after each change")
    @MainActor
    func observation() async throws {
        let fixture = try StoreFixture()
        try fixture.store.save(.plainText("first"))

        var deliveries: [[String]] = []
        let token = fixture.store.observeSummaries(matching: HistoryQuery()) { items in
            deliveries.append(items.map(\.preview))
        }
        // The first value arrives before `observeSummaries` returns.
        #expect(deliveries == [["first"]])

        fixture.clock.advance(by: 1)
        let store = fixture.store
        _ = try await Task.detached { try store.save(.plainText("second")) }.value
        #expect(await waitUntil { deliveries.count == 2 })
        #expect(deliveries.last == ["second", "first"])

        // Asked not to block, the first value arrives a moment later.
        var later: [[String]] = []
        let lateToken = fixture.store.observeSummaries(
            matching: HistoryQuery(search: "SECOND"), immediately: false
        ) { items in
            later.append(items.map(\.preview))
        }
        #expect(later.isEmpty)
        #expect(await waitUntil { later == [["second"]] })
        lateToken.cancel()

        // After cancelling, changes are no longer reported.
        token.cancel()
        fixture.clock.advance(by: 1)
        try fixture.store.save(.plainText("third"))
        try await Task.sleep(nanoseconds: 200_000_000)
        #expect(deliveries.count == 2)
    }
}
