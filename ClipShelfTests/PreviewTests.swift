import AppKit
import Testing
@testable import ClipShelf

@Suite("Text direction")
struct TextDirectionTests {
    @Test("The first strong character decides", arguments: [
        ("Hello world", TextDirection.leftToRight),
        ("سلام دنیا", .rightToLeft),
        ("שלום", .rightToLeft),
        ("123 سلام", .rightToLeft),
        ("۱۲۳ hello", .leftToRight),
        ("(…) → سلام", .rightToLeft),
        ("hello سلام", .leftToRight),
        ("سلام hello", .rightToLeft),
        ("12345", .leftToRight),
        ("", .leftToRight),
    ])
    func firstStrongCharacter(text: String, expected: TextDirection) {
        #expect(TextDirection.of(text) == expected)
    }

    @Test("Persian and Arabic digits are not strong characters")
    func digitsAreNeutral() {
        #expect(!TextDirection.isStrongRightToLeft("۵"))
        #expect(!TextDirection.isStrongRightToLeft("٥"))
        #expect(TextDirection.isStrongRightToLeft("پ"))
        #expect(TextDirection.isStrongRightToLeft("א"))
        #expect(!TextDirection.isStrongRightToLeft("a"))
    }
}

@Suite("Plain text previews")
struct PlainTextStylerTests {
    private func paragraphStyle(of text: NSAttributedString, at location: Int) -> NSParagraphStyle? {
        text.attribute(.paragraphStyle, at: location, effectiveRange: nil) as? NSParagraphStyle
    }

    private func font(of text: NSAttributedString, at location: Int) -> NSFont? {
        text.attribute(.font, at: location, effectiveRange: nil) as? NSFont
    }

    @Test("Latin text is monospaced and left-aligned")
    func latinText() {
        let styled = PlainTextStyler.attributedString(for: "let x = 1")
        #expect(styled.string == "let x = 1")
        #expect(font(of: styled, at: 0) == PlainTextStyler.monospacedFont)
        #expect(paragraphStyle(of: styled, at: 0)?.baseWritingDirection == .leftToRight)
        #expect(paragraphStyle(of: styled, at: 0)?.alignment == .left)
    }

    @Test("Persian text is right-to-left in a font that joins its letters")
    func persianText() {
        let styled = PlainTextStyler.attributedString(for: "سلام دنیا")
        #expect(font(of: styled, at: 0) == PlainTextStyler.arabicScriptFont)
        #expect(paragraphStyle(of: styled, at: 0)?.baseWritingDirection == .rightToLeft)
        #expect(paragraphStyle(of: styled, at: 0)?.alignment == .right)
    }

    @Test("Each paragraph gets its own direction")
    func mixedParagraphs() {
        let text = "first line\nخط دوم\nthird"
        let styled = PlainTextStyler.attributedString(for: text)
        #expect(styled.string == text)

        let second = (text as NSString).range(of: "خط").location
        let third = (text as NSString).range(of: "third").location
        #expect(paragraphStyle(of: styled, at: 0)?.baseWritingDirection == .leftToRight)
        #expect(paragraphStyle(of: styled, at: second)?.baseWritingDirection == .rightToLeft)
        #expect(paragraphStyle(of: styled, at: third)?.baseWritingDirection == .leftToRight)
    }

    @Test("A Persian word inside a left-to-right line keeps a joining font")
    func persianWordInLatinLine() {
        let text = "name = سلام;"
        let styled = PlainTextStyler.attributedString(for: text)
        let word = (text as NSString).range(of: "سلام")

        #expect(PlainTextStyler.arabicScriptRanges(in: text) == [word])
        #expect(font(of: styled, at: 0) == PlainTextStyler.monospacedFont)
        #expect(font(of: styled, at: word.location) == PlainTextStyler.arabicScriptFont)
        #expect(font(of: styled, at: NSMaxRange(word)) == PlainTextStyler.monospacedFont)
        #expect(paragraphStyle(of: styled, at: 0)?.baseWritingDirection == .leftToRight)
    }

    @Test("Only the beginning of a long text is styled")
    func longTextIsLimited() {
        let styled = PlainTextStyler.attributedString(for: String(repeating: "a", count: 5_000))
        #expect(styled.length == PlainTextStyler.maxCharacters)
    }

    @Test("File items show names, not paths")
    func fileNames() {
        #expect(PlainTextStyler.fileNames(fromPaths: "/Users/me/Notes.txt\n/tmp/Photo 1.png") == "Notes.txt\nPhoto 1.png")
        #expect(PlainTextStyler.fileNames(fromPaths: "/Applications/Safari.app") == "Safari.app")
    }
}

@Suite("HTML sanitizing")
struct HTMLSanitizerTests {
    @Test("Scripts and their contents are removed")
    func scripts() {
        let html = "<p>Hello</p><script src=\"https://example.com/a.js\">alert(1)</script><p>World</p>"
        let result = HTMLSanitizer.strippingExternalResources(html)
        #expect(!result.localizedCaseInsensitiveContains("script"))
        #expect(!result.contains("alert"))
        #expect(result.contains("<p>Hello</p>"))
        #expect(result.contains("<p>World</p>"))
    }

    @Test("Nothing that loads from the network survives")
    func externalResources() {
        let html = """
            <html><head><link rel="stylesheet" href="https://example.com/a.css">\
            <base href="https://example.com/"><style>@import url("https://example.com/b.css"); \
            p { background: url(https://example.com/c.png); color: red }</style></head>\
            <body background="https://example.com/d.png" onload="track()">\
            <img src="https://example.com/e.png"><iframe src="https://example.com/f"></iframe>\
            <p style="color: blue">Kept</p></body></html>
            """
        let result = HTMLSanitizer.strippingExternalResources(html)
        #expect(!result.contains("example.com"))
        #expect(!result.localizedCaseInsensitiveContains("onload"))
        #expect(!result.localizedCaseInsensitiveContains("<img"))
        #expect(!result.localizedCaseInsensitiveContains("<iframe"))
        #expect(result.contains("color: red"))
        #expect(result.contains("<p style=\"color: blue\">Kept</p>"))
    }

    @Test("Ordinary links keep their text")
    func links() {
        let result = HTMLSanitizer.strippingExternalResources("<a href=\"https://example.com\">a link</a>")
        #expect(result.contains("a link"))
    }

    @Test("Long HTML is cut after a complete tag")
    func truncation() {
        let html = Data("<p>one</p><p>two</p><p>three</p>".utf8)
        let cut = HTMLSanitizer.truncated(html, maxBytes: 14)
        #expect(String(decoding: cut, as: UTF8.self) == "<p>one</p><p>")
        #expect(HTMLSanitizer.truncated(html, maxBytes: 1_000) == html)
    }
}

@Suite("Rich text previews")
struct RichPreviewCodecTests {
    private func rtf(_ attributed: NSAttributedString, background: NSColor? = nil) throws -> Data {
        var documentAttributes: [NSAttributedString.DocumentAttributeKey: Any] = [.documentType: NSAttributedString.DocumentType.rtf]
        if let background {
            documentAttributes[.backgroundColor] = background
        }
        return try #require(attributed.rtf(
            from: NSRange(location: 0, length: attributed.length),
            documentAttributes: documentAttributes
        ))
    }

    @Test("Fonts and colors survive encoding and decoding")
    func roundTrip() throws {
        let source = NSMutableAttributedString(
            string: "Bold title",
            attributes: [.font: NSFont.boldSystemFont(ofSize: 18), .foregroundColor: NSColor.red]
        )
        source.append(NSAttributedString(string: " and body", attributes: [.font: NSFont(name: "Times New Roman", size: 13)!]))

        let encoded = try #require(RichPreviewCodec.encodedPreview(fromRTF: try rtf(source)))
        let decoded = try #require(RichPreviewCodec.decode(encoded))

        #expect(decoded.text.string == "Bold title and body")
        let titleFont = try #require(decoded.text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        #expect(titleFont.pointSize == 18)
        #expect(titleFont.fontDescriptor.symbolicTraits.contains(.bold))
        let bodyFont = try #require(decoded.text.attribute(.font, at: 12, effectiveRange: nil) as? NSFont)
        #expect(bodyFont.familyName == "Times New Roman")
        let color = try #require(decoded.text.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor)
        #expect(RichPreviewCodec.hexString(from: color) == "#FF0000FF")
    }

    @Test("The document background is kept")
    func background() throws {
        let source = NSAttributedString(string: "On dark paper", attributes: [.foregroundColor: NSColor.white])
        let data = try rtf(source, background: NSColor(srgbRed: 0.1, green: 0.2, blue: 0.3, alpha: 1))

        let encoded = try #require(RichPreviewCodec.encodedPreview(fromRTF: data))
        let decoded = try #require(RichPreviewCodec.decode(encoded))
        let background = try #require(decoded.background?.usingColorSpace(.sRGB))

        // RTF stores colors in its own color space, so allow for rounding.
        #expect(abs(background.redComponent - 0.1) < 0.02)
        #expect(abs(background.greenComponent - 0.2) < 0.02)
        #expect(abs(background.blueComponent - 0.3) < 0.02)
        #expect(background.alphaComponent == 1)
    }

    @Test("Leading blank lines are dropped and long text is cut")
    func leadingPart() throws {
        let long = "\n\n  \nFirst real line\n" + String(repeating: "x", count: 5_000)
        let encoded = try #require(RichPreviewCodec.encode(NSAttributedString(string: long), background: nil))
        let decoded = try #require(RichPreviewCodec.decode(encoded))

        #expect(decoded.text.string.hasPrefix("First real line\n"))
        #expect(decoded.text.length == RichPreviewCodec.maxCharacters)
    }

    @Test("Text that is only blank has no preview")
    func blankText() {
        #expect(RichPreviewCodec.encode(NSAttributedString(string: " \n\n\t"), background: nil) == nil)
        #expect(RichPreviewCodec.encodedPreview(fromRTF: Data("not rtf".utf8)) == nil)
    }

    @Test("RTF is preferred among the copied representations")
    func representations() throws {
        let source = NSAttributedString(string: "From RTF", attributes: [.font: NSFont.systemFont(ofSize: 20)])
        let representations = [
            CapturedRepresentation(itemIndex: 0, type: NSPasteboard.PasteboardType.string.rawValue, data: Data("From RTF".utf8)),
            CapturedRepresentation(itemIndex: 0, type: NSPasteboard.PasteboardType.html.rawValue, data: Data("<b>From HTML</b>".utf8)),
            CapturedRepresentation(itemIndex: 0, type: NSPasteboard.PasteboardType.rtf.rawValue, data: try rtf(source)),
        ]
        let encoded = try #require(RichPreviewCodec.encodedPreview(from: representations))
        #expect(RichPreviewCodec.decode(encoded)?.text.string == "From RTF")

        // HTML alone is left for the main-thread converter.
        #expect(RichPreviewCodec.encodedPreview(from: Array(representations.prefix(2))) == nil)
    }

    @Test("HTML becomes a preview with its formatting")
    @MainActor
    func html() throws {
        let html = Data("""
            <html><body style="background-color: #102030"><script>ignored()</script>\
            <p><b style="font-size: 20px; color: #00ff00">Green</b> text</p>\
            <img src="https://example.invalid/pixel.png"></body></html>
            """.utf8)
        let encoded = try #require(RichPreviewCodec.encodedPreview(fromHTML: html))
        let decoded = try #require(RichPreviewCodec.decode(encoded))

        #expect(decoded.text.string.hasPrefix("Green text"))
        #expect(!decoded.text.string.contains("ignored"))
        let font = try #require(decoded.text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        #expect(font.fontDescriptor.symbolicTraits.contains(.bold))
        let color = try #require(decoded.text.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor)
        #expect(RichPreviewCodec.hexString(from: color) == "#00FF00FF")
    }

    @Test("Colors convert to and from hex", arguments: [
        ("#000000FF", true), ("#FFFFFFFF", true), ("#1A334D80", true),
        ("1A334DFF", false), ("#1A334D", false), ("#GGGGGGGG", false), ("", false),
    ])
    func hexColors(hex: String, isValid: Bool) {
        let color = RichPreviewCodec.color(fromHex: hex)
        #expect((color != nil) == isValid)
        if let color {
            #expect(RichPreviewCodec.hexString(from: color) == hex)
        }
    }
}

@Suite("Thumbnails")
struct ThumbnailerTests {
    private func makeStore() throws -> (ImageFileStore, URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClipShelfTests-" + UUID().uuidString, isDirectory: true)
        let images = root.appendingPathComponent("Images", isDirectory: true)
        let thumbnails = root.appendingPathComponent("Thumbnails", isDirectory: true)
        return (try ImageFileStore(directory: images, thumbnailDirectory: thumbnails), root)
    }

    @Test("The thumbnail covers a card on a Retina display without being larger than needed", arguments: [
        (4_000.0, 3_000.0), (3_000.0, 4_000.0), (6_000.0, 600.0), (500.0, 5_000.0), (2_000.0, 2_000.0),
    ])
    func coversCard(width: Double, height: Double) {
        let longest = Double(Thumbnailer.longestSideToCoverCard(imageWidth: width, imageHeight: height))
        let scale = longest / max(width, height)
        let covered = Thumbnailer.coveredPixelSize

        #expect(longest <= Double(Thumbnailer.maxPixelSize))
        if longest < Double(Thumbnailer.maxPixelSize) {
            // Scaled to fill: both sides reach the card, one of them exactly.
            #expect(width * scale >= covered.width - 1)
            #expect(height * scale >= covered.height - 1)
            #expect(min(width * scale - covered.width, height * scale - covered.height) < 2)
        }
    }

    @Test("A large image gets a small thumbnail file")
    func createsThumbnail() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let name = "big.png"
        try TestImages.png(width: 2_400, height: 1_200).write(to: store.directory.appendingPathComponent(name))

        #expect(Thumbnailer.createThumbnail(forImageNamed: name, in: store))
        #expect(FileManager.default.fileExists(atPath: store.thumbnailURL(for: name).path))

        let thumbnail = try #require(Thumbnailer.thumbnail(forImageNamed: name, in: store))
        #expect(thumbnail.width < 2_400)
        #expect(thumbnail.width >= Int(Thumbnailer.coveredPixelSize.width))
        #expect(thumbnail.height >= Int(Thumbnailer.coveredPixelSize.height))
        #expect(abs(Double(thumbnail.width) / Double(thumbnail.height) - 2) < 0.05)
    }

    @Test("A missing thumbnail is rebuilt from the image")
    func rebuildsThumbnail() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let name = "small.png"
        try TestImages.png(width: 40, height: 30).write(to: store.directory.appendingPathComponent(name))
        #expect(!FileManager.default.fileExists(atPath: store.thumbnailURL(for: name).path))

        let thumbnail = try #require(Thumbnailer.thumbnail(forImageNamed: name, in: store))
        // Small images are not enlarged.
        #expect(thumbnail.width == 40)
        #expect(thumbnail.height == 30)
    }

    @Test("A file that is not an image has no thumbnail")
    func notAnImage() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }

        try Data("not an image".utf8).write(to: store.directory.appendingPathComponent("broken.png"))
        #expect(!Thumbnailer.createThumbnail(forImageNamed: "broken.png", in: store))
        #expect(Thumbnailer.thumbnail(forImageNamed: "broken.png", in: store) == nil)
        #expect(Thumbnailer.thumbnail(forImageNamed: "missing.png", in: store) == nil)
    }
}
