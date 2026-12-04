import AppKit
import Foundation
import Testing
@testable import ClipShelf

/// Copy -> store -> copy back: what lands on the clipboard must be what the
/// original app put there.
@Suite("Capture and restore round trip")
struct RoundTripTests {
    private func storeAndRestore(
        from origin: ScratchPasteboard,
        plainTextOnly: Bool = false,
        fixture: StoreFixture
    ) throws -> ScratchPasteboard {
        let clip = try #require(
            PasteboardReader.capture(from: origin.pasteboard, options: CaptureOptions(), source: nil).clip
        )
        let id = try fixture.store.save(clip).id
        let payload = try #require(try fixture.store.payload(for: id))

        let destination = ScratchPasteboard()
        let before = destination.pasteboard.changeCount
        let after = PasteboardWriter.write(payload, plainTextOnly: plainTextOnly, to: destination.pasteboard)
        #expect(after != before)
        #expect(after == destination.pasteboard.changeCount)
        return destination
    }

    @Test func richTextComesBackWithItsFormatting() throws {
        let fixture = try StoreFixture()
        let origin = ScratchPasteboard()
        let attributed = NSAttributedString(
            string: "Styled",
            attributes: [.font: NSFont(name: "Georgia", size: 24) ?? NSFont.systemFont(ofSize: 24)]
        )
        let rtf = try #require(attributed.rtf(from: NSRange(location: 0, length: attributed.length)))
        origin.pasteboard.setString("Styled", forType: .string)
        origin.pasteboard.setData(rtf, forType: .rtf)

        let restored = try storeAndRestore(from: origin, fixture: fixture)
        #expect(restored.pasteboard.string(forType: .string) == "Styled")
        #expect(restored.pasteboard.data(forType: .rtf) == rtf)
    }

    @Test func copyAsPlainTextDropsFormatting() throws {
        let fixture = try StoreFixture()
        let origin = ScratchPasteboard()
        let attributed = NSAttributedString(string: "Styled")
        let rtf = try #require(attributed.rtf(from: NSRange(location: 0, length: attributed.length)))
        origin.pasteboard.setString("Styled", forType: .string)
        origin.pasteboard.setData(rtf, forType: .rtf)

        let restored = try storeAndRestore(from: origin, plainTextOnly: true, fixture: fixture)
        #expect(restored.pasteboard.string(forType: .string) == "Styled")
        #expect(restored.pasteboard.data(forType: .rtf) == nil)
    }

    @Test func imagesComeBackByteForByte() throws {
        let fixture = try StoreFixture()
        let origin = ScratchPasteboard()
        let png = TestImages.png(width: 10, height: 10, color: .systemRed)
        origin.pasteboard.setData(png, forType: .png)

        let restored = try storeAndRestore(from: origin, fixture: fixture)
        #expect(restored.pasteboard.data(forType: .png) == png)
    }

    @Test func fileReferencesComeBackAsFiles() throws {
        let fixture = try StoreFixture()
        let origin = ScratchPasteboard()
        let files = try TemporaryFiles(names: ["one.txt", "two.txt"])
        let urls = files.urls
        origin.pasteboard.writeObjects(urls.map { $0 as NSURL })

        let restored = try storeAndRestore(from: origin, fixture: fixture)
        let readBack = restored.pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL]
        #expect(readBack?.map(\.path) == urls.map(\.path))
    }

    @Test func persianTextSurvivesUnchanged() throws {
        let fixture = try StoreFixture()
        let origin = ScratchPasteboard()
        let text = "سلام، می‌خواهم این متن را نگه دارم."
        origin.pasteboard.setString(text, forType: .string)

        let restored = try storeAndRestore(from: origin, fixture: fixture)
        #expect(restored.pasteboard.string(forType: .string) == text)
    }
}
