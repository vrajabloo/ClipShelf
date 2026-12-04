import AppKit

/// Builds the attributed string a card draws for unformatted text.
///
/// Text is monospaced, as copied code and addresses usually are. Each
/// paragraph gets its own direction: a Persian or Arabic paragraph is laid
/// out right-to-left and right-aligned. Arabic-script text is always set in
/// the system font, because the monospaced fallback draws its letters
/// disconnected.
enum PlainTextStyler {
    static let monospacedFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
    static let arabicScriptFont = NSFont.systemFont(ofSize: 12)

    /// Only this much of a preview is laid out; a card shows far less.
    static let maxCharacters = 600

    static func attributedString(for text: String) -> NSAttributedString {
        let limited = String(text.prefix(maxCharacters))
        let result = NSMutableAttributedString()

        // Split on line breaks, keeping them, so every paragraph can carry
        // its own direction.
        let string = limited as NSString
        string.enumerateSubstrings(
            in: NSRange(location: 0, length: string.length),
            options: [.byParagraphs, .substringNotRequired]
        ) { _, _, enclosingRange, _ in
            let paragraph = string.substring(with: enclosingRange)
            result.append(attributedParagraph(paragraph))
        }
        return result
    }

    private static func attributedParagraph(_ paragraph: String) -> NSAttributedString {
        let direction = TextDirection.of(paragraph)

        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byWordWrapping
        switch direction {
        case .leftToRight:
            style.baseWritingDirection = .leftToRight
            style.alignment = .left
        case .rightToLeft:
            style.baseWritingDirection = .rightToLeft
            style.alignment = .right
        }

        let baseFont = direction == .rightToLeft ? arabicScriptFont : monospacedFont
        let attributed = NSMutableAttributedString(
            string: paragraph,
            attributes: [
                .font: baseFont,
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: style,
            ]
        )

        if direction == .leftToRight {
            // Arabic-script words inside a left-to-right line still need a
            // font that joins their letters.
            for range in arabicScriptRanges(in: paragraph) {
                attributed.addAttribute(.font, value: arabicScriptFont, range: range)
            }
        }
        return attributed
    }

    /// UTF-16 ranges of the runs of Arabic-script characters in `text`.
    static func arabicScriptRanges(in text: String) -> [NSRange] {
        var ranges: [NSRange] = []
        var runStart: Int?
        var offset = 0

        for scalar in text.unicodeScalars {
            let length = scalar.utf16.count
            if TextDirection.isArabicScript(scalar) {
                if runStart == nil { runStart = offset }
            } else if let start = runStart {
                ranges.append(NSRange(location: start, length: offset - start))
                runStart = nil
            }
            offset += length
        }
        if let start = runStart {
            ranges.append(NSRange(location: start, length: offset - start))
        }
        return ranges
    }

    /// File items list file names, one per line, rather than full paths.
    static func fileNames(fromPaths paths: String) -> String {
        paths
            .split(whereSeparator: \.isNewline)
            .map { ($0 as NSString).lastPathComponent }
            .joined(separator: "\n")
    }
}
