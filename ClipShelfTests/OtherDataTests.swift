import AppKit
import Foundation
import Testing
@testable import ClipShelf

/// Copies that are neither text, files nor pictures are kept as they are.
@Suite("Other copied data")
struct OtherDataTests {
    private let shapeType = NSPasteboard.PasteboardType("com.example.drawing.shape")
    private let shapeData = Data("native shape, opaque to everyone else".utf8)
    private let source = SourceApp(bundleID: "com.example.drawing", name: "Drawing")

    private func capture(_ scratch: ScratchPasteboard, options: CaptureOptions = CaptureOptions()) -> CaptureResult {
        PasteboardReader.capture(from: scratch.pasteboard, options: options, source: source)
    }

    // MARK: Capture

    @Test func keepsAnAppsOwnFormat() throws {
        let scratch = ScratchPasteboard()
        scratch.pasteboard.setData(shapeData, forType: shapeType)

        let clip = try #require(capture(scratch).clip)
        #expect(clip.kind == .data)
        #expect(clip.text.isEmpty)
        #expect(clip.label == "App data")
        #expect(clip.representations == [
            CapturedRepresentation(itemIndex: 0, type: shapeType.rawValue, data: shapeData),
        ])
        #expect(clip.byteSize == shapeData.count)
        #expect(clip.source == source)
        #expect(!clip.hasRichText)
    }

    @Test func keepsEveryFormatOfEveryItem() throws {
        let first = NSPasteboardItem()
        first.setData(shapeData, forType: shapeType)
        first.setData(Data("%PDF-1.4 not really".utf8), forType: .pdf)
        let second = NSPasteboardItem()
        second.setData(Data("second".utf8), forType: shapeType)
        let scratch = ScratchPasteboard()
        scratch.pasteboard.writeObjects([first, second])

        let clip = try #require(capture(scratch).clip)
        #expect(clip.kind == .data)
        #expect(clip.label == "PDF document")
        #expect(clip.representations.map(\.itemIndex) == [0, 0, 1])
        #expect(Set(clip.representations.map(\.type)) == [shapeType.rawValue, "com.adobe.pdf"])
    }

    @Test func theSameDataCopiedAgainIsTheSameItem() throws {
        let one = ScratchPasteboard()
        one.pasteboard.setData(shapeData, forType: shapeType)
        let two = ScratchPasteboard()
        two.pasteboard.setData(shapeData, forType: shapeType)
        let different = ScratchPasteboard()
        different.pasteboard.setData(Data("another shape".utf8), forType: shapeType)

        let hash = try #require(capture(one).clip).contentHash
        #expect(try #require(capture(two).clip).contentHash == hash)
        #expect(try #require(capture(different).clip).contentHash != hash)
    }

    @Test func privacyMarkersStillWin() {
        let concealed = ScratchPasteboard()
        concealed.pasteboard.setData(shapeData, forType: shapeType)
        concealed.pasteboard.setData(Data(), forType: .concealed)
        #expect(capture(concealed) == .skipped(.concealed))

        let transient = ScratchPasteboard()
        transient.pasteboard.setData(shapeData, forType: shapeType)
        transient.pasteboard.setData(Data(), forType: .transient)
        #expect(capture(transient) == .skipped(.transient))
    }

    @Test func markersAreNotStoredWithTheData() throws {
        let scratch = ScratchPasteboard()
        scratch.pasteboard.setData(shapeData, forType: shapeType)
        scratch.pasteboard.setData(Data([1]), forType: .remoteClipboard)

        let clip = try #require(capture(scratch).clip)
        #expect(clip.isRemote)
        #expect(clip.representations.map(\.type) == [shapeType.rawValue])
    }

    @Test func onlyCollectedWhenEverythingIs() {
        for mode in [CollectMode.textOnly, .textAndImages] {
            let scratch = ScratchPasteboard()
            scratch.pasteboard.setData(shapeData, forType: shapeType)
            #expect(capture(scratch, options: CaptureOptions(collectMode: mode)) == .skipped(.filteredByCollectMode))
        }
    }

    @Test func respectsTheSizeCap() {
        let scratch = ScratchPasteboard()
        scratch.pasteboard.setData(Data(count: 500), forType: shapeType)
        #expect(capture(scratch, options: CaptureOptions(maxBytes: 64)) == .skipped(.tooLarge))
    }

    @Test func blankTextIsStillNothing() {
        // Text that is only spaces, even with formatting, is not "data".
        let scratch = ScratchPasteboard()
        scratch.pasteboard.setString("  \n ", forType: .string)
        scratch.pasteboard.setData(shapeData, forType: shapeType)
        #expect(capture(scratch) == .skipped(.empty))
    }

    @Test func aPictureThatCannotBeReadIsKeptAsData() throws {
        let scratch = ScratchPasteboard()
        let broken = Data("this is not a PNG".utf8)
        scratch.pasteboard.setData(broken, forType: .png)

        let clip = try #require(capture(scratch).clip)
        #expect(clip.kind == .data)
        #expect(clip.image == nil)
        #expect(clip.representations.first?.data == broken)
    }

    @Test func anAddressOfferedOnlyAsAURLIsALink() throws {
        let scratch = ScratchPasteboard()
        scratch.pasteboard.setString("https://example.com/page", forType: .URL)

        let clip = try #require(capture(scratch).clip)
        #expect(clip.kind == .url)
        #expect(clip.text == "https://example.com/page")
    }

    // MARK: Pictures with companions

    @Test func aPictureKeepsWhatWasOfferedWithIt() throws {
        let png = TestImages.png(width: 6, height: 6)
        let tiff = try #require(NSImage(data: png)?.tiffRepresentation)
        let scratch = ScratchPasteboard()
        scratch.pasteboard.setData(shapeData, forType: shapeType)
        scratch.pasteboard.setData(png, forType: .png)
        scratch.pasteboard.setData(tiff, forType: .tiff)

        let clip = try #require(capture(scratch).clip)
        #expect(clip.kind == .image)
        #expect(clip.image?.data == png)
        // The app's own format, but not a second encoding of the picture.
        #expect(clip.representations.map(\.type) == [shapeType.rawValue])
        #expect(clip.byteSize == png.count + shapeData.count)
        // Still the same picture as far as duplicates go.
        #expect(clip.contentHash == ContentHash.image(png))
    }

    @Test func companionsThatDoNotFitAreLeftOutRatherThanLosingThePicture() throws {
        let png = TestImages.png(width: 6, height: 6)
        let scratch = ScratchPasteboard()
        scratch.pasteboard.setData(png, forType: .png)
        scratch.pasteboard.setData(Data(count: 4_000), forType: shapeType)

        let clip = try #require(capture(scratch, options: CaptureOptions(maxBytes: png.count + 100)).clip)
        #expect(clip.kind == .image)
        #expect(clip.representations.isEmpty)
        #expect(clip.byteSize == png.count)
    }

    // MARK: Store and restore

    @Test func dataComesBackExactlyAsItWasCopied() throws {
        let fixture = try StoreFixture()
        let first = NSPasteboardItem()
        first.setData(shapeData, forType: shapeType)
        first.setData(Data("%PDF-1.4 not really".utf8), forType: .pdf)
        let second = NSPasteboardItem()
        second.setData(Data("second".utf8), forType: shapeType)
        let origin = ScratchPasteboard()
        origin.pasteboard.writeObjects([first, second])

        let clip = try #require(capture(origin).clip)
        let id = try fixture.store.save(clip).id
        let payload = try #require(try fixture.store.payload(for: id))
        let destination = ScratchPasteboard()
        PasteboardWriter.write(payload, to: destination.pasteboard)

        let restored = try #require(destination.pasteboard.pasteboardItems)
        #expect(restored.count == 2)
        #expect(restored[0].data(forType: shapeType) == shapeData)
        #expect(restored[0].data(forType: .pdf) == Data("%PDF-1.4 not really".utf8))
        #expect(restored[1].data(forType: shapeType) == Data("second".utf8))
        // Its label is for the card only.
        #expect(destination.pasteboard.string(forType: .string) == nil)
    }

    @Test func copyingAsPlainTextWritesNoLabel() throws {
        let fixture = try StoreFixture()
        let origin = ScratchPasteboard()
        origin.pasteboard.setData(shapeData, forType: shapeType)
        let id = try fixture.store.save(try #require(capture(origin).clip)).id
        let payload = try #require(try fixture.store.payload(for: id))

        let destination = ScratchPasteboard()
        PasteboardWriter.write(payload, plainTextOnly: true, to: destination.pasteboard)
        #expect(destination.pasteboard.string(forType: .string) == nil)
        #expect(destination.pasteboard.data(forType: shapeType) == shapeData)
    }

    @Test func aPictureComesBackWithItsCompanions() throws {
        let fixture = try StoreFixture()
        let png = TestImages.png(width: 6, height: 6)
        let origin = ScratchPasteboard()
        origin.pasteboard.setData(shapeData, forType: shapeType)
        origin.pasteboard.setData(png, forType: .png)

        let id = try fixture.store.save(try #require(capture(origin).clip)).id
        let payload = try #require(try fixture.store.payload(for: id))
        let destination = ScratchPasteboard()
        PasteboardWriter.write(payload, to: destination.pasteboard)

        #expect(destination.pasteboard.pasteboardItems?.count == 1)
        #expect(destination.pasteboard.data(forType: .png) == png)
        #expect(destination.pasteboard.data(forType: shapeType) == shapeData)
    }

    @Test func isListedSearchableAndDescribed() throws {
        let fixture = try StoreFixture()
        let origin = ScratchPasteboard()
        origin.pasteboard.setData(Data("%PDF-1.4 not really".utf8), forType: .pdf)
        let id = try fixture.store.save(try #require(capture(origin).clip)).id

        let all = try fixture.store.summaries()
        let item = try #require(all.first { $0.id == id })
        #expect(item.kind == .data)
        #expect(item.preview == "PDF document")
        #expect(try fixture.store.summaries(matching: HistoryQuery(search: "pdf")).map(\.id) == [id])
        #expect(try fixture.store.summaries(matching: HistoryQuery(search: "drawing")).map(\.id) == [id])

        #expect(CardDescription.label(for: item) == "PDF document from Drawing")
        #expect(CardAction.available(for: item) == [.paste, .copy, .toggleFavorite, .delete])
    }

    // MARK: Labels

    @Test func flavorsAreRecognisedFromTheirTypes() {
        #expect(DataFlavor.flavor(ofTypes: ["com.adobe.pdf"]) == .pdf)
        #expect(DataFlavor.flavor(ofTypes: ["public.vcard"]) == .contact)
        #expect(DataFlavor.flavor(ofTypes: ["com.apple.ical.ics"]) == .calendarEvent)
        #expect(DataFlavor.flavor(ofTypes: ["public.mp3"]) == .audio)
        #expect(DataFlavor.flavor(ofTypes: ["public.mpeg-4"]) == .video)
        #expect(DataFlavor.flavor(ofTypes: [NSPasteboard.PasteboardType.color.rawValue]) == .color)
        #expect(DataFlavor.flavor(ofTypes: ["com.example.drawing.shape", "dyn.ah62d4rv4gu8y"]) == .other)
        // A known format next to a private one names the item.
        #expect(DataFlavor.flavor(ofTypes: ["com.example.drawing.shape", "com.adobe.pdf"]) == .pdf)
    }

    @Test func everyFlavorHasItsOwnTitleAndCanBeFoundByIt() {
        #expect(Set(DataFlavor.allCases.map(\.title)).count == DataFlavor.allCases.count)
        for flavor in DataFlavor.allCases {
            #expect(DataFlavor(title: flavor.title) == flavor)
            #expect(NSImage(systemSymbolName: flavor.symbolName, accessibilityDescription: nil) != nil)
        }
        #expect(DataFlavor(title: "something else") == .other)
    }

    @Test func appDataIsNamedAfterItsApp() {
        #expect(DataFlavor.other.cardTitle(sourceAppName: "Keynote") == "Keynote data")
        #expect(DataFlavor.other.cardTitle(sourceAppName: nil) == "App data")
        #expect(DataFlavor.other.cardTitle(sourceAppName: "") == "App data")
        #expect(DataFlavor.pdf.cardTitle(sourceAppName: "Preview") == "PDF document")
    }
}
