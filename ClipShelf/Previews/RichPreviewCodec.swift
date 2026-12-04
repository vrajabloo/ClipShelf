import AppKit

/// The decoded card preview of a formatted item.
final class RichPreview {
    let text: NSAttributedString
    /// Page background the source specified, if any.
    let background: NSColor?

    init(text: NSAttributedString, background: NSColor?) {
        self.text = text
        self.background = background
    }
}

/// Converts between an item's formatted representations and the compact
/// preview stored with it.
enum RichPreviewCodec {
    /// A card shows a few lines; this leaves room for small fonts.
    static let maxCharacters = 1_200
    /// HTML beyond this is not parsed for a preview.
    static let maxHTMLBytes = 128 * 1024

    // MARK: Encoding

    /// Builds a preview from RTF or RTFD. Safe on any thread.
    static func encodedPreview(from representations: [CapturedRepresentation]) -> EncodedRichPreview? {
        func data(for type: NSPasteboard.PasteboardType) -> Data? {
            representations.first { $0.type == type.rawValue }?.data
        }
        if let rtf = data(for: .rtf) {
            return encodedPreview(fromRTF: rtf)
        }
        if let rtfd = data(for: .flatRTFD) ?? data(for: .rtfd) {
            return encodedPreview(fromRTFD: rtfd)
        }
        return nil
    }

    static func encodedPreview(fromRTF rtf: Data) -> EncodedRichPreview? {
        var documentAttributes: NSDictionary?
        guard let attributed = NSAttributedString(rtf: rtf, documentAttributes: &documentAttributes) else {
            return nil
        }
        return encode(attributed, background: documentAttributes?[NSAttributedString.DocumentAttributeKey.backgroundColor] as? NSColor)
    }

    static func encodedPreview(fromRTFD rtfd: Data) -> EncodedRichPreview? {
        var documentAttributes: NSDictionary?
        guard let attributed = NSAttributedString(rtfd: rtfd, documentAttributes: &documentAttributes) else {
            return nil
        }
        return encode(attributed, background: documentAttributes?[NSAttributedString.DocumentAttributeKey.backgroundColor] as? NSColor)
    }

    /// Builds a preview from HTML. Main thread only: the system importer is
    /// built on WebKit and spins the run loop while it works.
    static func encodedPreview(fromHTML html: Data) -> EncodedRichPreview? {
        dispatchPrecondition(condition: .onQueue(.main))

        let limited = HTMLSanitizer.truncated(html, maxBytes: maxHTMLBytes)
        let sanitized = HTMLSanitizer.strippingExternalResources(String(decoding: limited, as: UTF8.self))
        guard let data = sanitized.data(using: .utf8) else { return nil }

        var documentAttributes: NSDictionary?
        guard let attributed = try? NSAttributedString(
            data: data,
            options: [
                .documentType: NSAttributedString.DocumentType.html,
                .characterEncoding: String.Encoding.utf8.rawValue,
            ],
            documentAttributes: &documentAttributes
        ) else { return nil }
        return encode(attributed, background: documentAttributes?[NSAttributedString.DocumentAttributeKey.backgroundColor] as? NSColor)
    }

    static func encode(_ attributed: NSAttributedString, background: NSColor?) -> EncodedRichPreview? {
        let trimmed = leadingPart(of: attributed)
        guard trimmed.length > 0,
              let rtf = trimmed.rtf(
                  from: NSRange(location: 0, length: trimmed.length),
                  documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
              )
        else { return nil }
        return EncodedRichPreview(rtf: rtf, background: background.flatMap(hexString(from:)))
    }

    /// Drops leading blank lines and attachments, and keeps the first
    /// `maxCharacters` characters.
    private static func leadingPart(of attributed: NSAttributedString) -> NSAttributedString {
        let string = attributed.string as NSString
        var start = 0
        var lineStart = 0
        var index = 0
        let newlines = CharacterSet.newlines
        let blanks = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FFFC}"))
        while index < string.length {
            let unit = string.character(at: index)
            guard let scalar = Unicode.Scalar(unit) else { start = lineStart; break }
            if newlines.contains(scalar) {
                lineStart = index + 1
            } else if !blanks.contains(scalar) {
                start = lineStart
                break
            }
            index += 1
        }
        if index >= string.length { return NSAttributedString() }

        let length = min(string.length - start, maxCharacters)
        let result = NSMutableAttributedString(
            attributedString: attributed.attributedSubstring(from: NSRange(location: start, length: length))
        )
        // Attachments (inline images) cannot be stored as RTF; remove the
        // placeholder characters they leave behind.
        result.removeAttribute(.attachment, range: NSRange(location: 0, length: result.length))
        result.mutableString.replaceOccurrences(
            of: "\u{FFFC}",
            with: "",
            options: [],
            range: NSRange(location: 0, length: result.length)
        )
        return result
    }

    // MARK: Decoding

    /// Safe on any thread.
    static func decode(_ encoded: EncodedRichPreview) -> RichPreview? {
        guard let text = NSAttributedString(rtf: encoded.rtf, documentAttributes: nil), text.length > 0 else {
            return nil
        }
        return RichPreview(text: text, background: encoded.background.flatMap(color(fromHex:)))
    }

    // MARK: Colors

    static func hexString(from color: NSColor) -> String? {
        guard let rgb = color.usingColorSpace(.sRGB) else { return nil }
        func byte(_ component: CGFloat) -> Int { Int((min(max(component, 0), 1) * 255).rounded()) }
        return String(
            format: "#%02X%02X%02X%02X",
            byte(rgb.redComponent), byte(rgb.greenComponent), byte(rgb.blueComponent), byte(rgb.alphaComponent)
        )
    }

    static func color(fromHex hex: String) -> NSColor? {
        guard hex.hasPrefix("#"), hex.count == 9, let value = UInt32(hex.dropFirst(), radix: 16) else {
            return nil
        }
        return NSColor(
            srgbRed: CGFloat((value >> 24) & 0xFF) / 255,
            green: CGFloat((value >> 16) & 0xFF) / 255,
            blue: CGFloat((value >> 8) & 0xFF) / 255,
            alpha: CGFloat(value & 0xFF) / 255
        )
    }
}
