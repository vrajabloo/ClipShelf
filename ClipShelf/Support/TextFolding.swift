import Foundation

/// Normalizes text so that search is insensitive to case, diacritics, width
/// and the common Persian/Arabic spelling variants of the same letter.
///
/// Both the stored text and the search query go through `fold`, so matching
/// is a plain substring test on the folded forms.
enum TextFolding {
    /// Upper bound on how much of an item's text is indexed for search.
    static let maxSearchLength = 50_000

    static func fold(_ string: String, full: Bool = false) -> String {
        let limited = !full && string.count > maxSearchLength ? String(string.prefix(maxSearchLength)) : string
        let folded = limited.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: nil
        )

        var result = String.UnicodeScalarView()
        for scalar in folded.unicodeScalars {
            switch scalar.value {
            case 0x200C, 0x200D, 0x200E, 0x200F, 0x0640, 0x00AD, 0xFEFF:
                // ZWNJ, ZWJ, LRM, RLM, tatweel, soft hyphen, BOM: invisible or decorative.
                continue
            case 0x064B...0x065F, 0x0670:
                // Arabic harakat that survive generic diacritic folding.
                continue
            case 0x0622, 0x0623, 0x0625, 0x0671:
                // Alef with madda, hamza or wasla -> bare alef. Foundation's
                // diacritic folding leaves these precomposed letters alone.
                result.append("\u{0627}")
            case 0x0624:
                // Waw with hamza -> waw.
                result.append("\u{0648}")
            case 0x064A, 0x0649, 0x0626:
                // Arabic yeh, alef maksura, yeh with hamza -> Persian yeh.
                result.append("\u{06CC}")
            case 0x0643:
                // Arabic kaf -> Persian keheh.
                result.append("\u{06A9}")
            case 0x0629, 0x06C0, 0x06C1, 0x06D5:
                // Teh marbuta and heh variants -> heh.
                result.append("\u{0647}")
            case 0x0660...0x0669:
                // Arabic-Indic digits -> ASCII digits.
                result.append(Unicode.Scalar(UInt8(0x30 + scalar.value - 0x0660)))
            case 0x06F0...0x06F9:
                // Persian digits -> ASCII digits.
                result.append(Unicode.Scalar(UInt8(0x30 + scalar.value - 0x06F0)))
            default:
                result.append(scalar)
            }
        }
        return String(result)
    }

    /// Splits a search query into folded tokens. Every token must match for
    /// an item to be a hit.
    static func searchTokens(_ query: String) -> [String] {
        fold(query)
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
    }

    /// Escapes `%`, `_` and `\` so a token can be embedded in a SQL `LIKE`
    /// pattern that uses `\` as its escape character.
    static func escapeForLike(_ token: String) -> String {
        var escaped = ""
        escaped.reserveCapacity(token.count)
        for character in token {
            if character == "\\" || character == "%" || character == "_" {
                escaped.append("\\")
            }
            escaped.append(character)
        }
        return escaped
    }
}
