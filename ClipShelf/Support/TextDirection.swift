import Foundation

/// Writing direction of a piece of text.
enum TextDirection: Equatable {
    case leftToRight
    case rightToLeft

    /// The direction of a paragraph, decided by its first strongly directional
    /// character (rules P2 and P3 of the Unicode Bidirectional Algorithm).
    /// Digits, punctuation and spaces are neutral and skipped. Text with no
    /// strong character is left-to-right.
    static func of<S: StringProtocol>(_ text: S) -> TextDirection {
        for scalar in text.unicodeScalars {
            if isStrongRightToLeft(scalar) { return .rightToLeft }
            if scalar.properties.isAlphabetic { return .leftToRight }
        }
        return .leftToRight
    }

    /// Hebrew, Arabic, Syriac, Thaana, N'Ko and the other scripts whose
    /// letters have bidirectional class R or AL.
    static func isStrongRightToLeft(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0660...0x0669, 0x06F0...0x06F9:
            // Arabic-Indic and Persian digits are numbers, not strong characters.
            return false
        case 0x0590...0x08FF,
             0xFB1D...0xFDFF,
             0xFE70...0xFEFC,
             0x10800...0x10FFF,
             0x1E800...0x1EFFF:
            return scalar.properties.isAlphabetic
        default:
            return false
        }
    }

    /// Letters and marks written in the Arabic script (Arabic, Persian, Urdu,
    /// Pashto, Kurdish and others), which need a font with contextual shaping.
    static func isArabicScript(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0600...0x06FF,
             0x0750...0x077F,
             0x0870...0x08FF,
             0xFB50...0xFDFF,
             0xFE70...0xFEFF:
            return true
        default:
            return false
        }
    }
}
