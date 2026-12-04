import AppKit
import Carbon.HIToolbox

/// A key plus modifiers: a keyboard shortcut.
struct KeyCombo: Equatable, Hashable, Codable {
    /// Virtual key code (`kVK_…`), which identifies a physical key.
    var keyCode: UInt32
    /// Raw value of the `NSEvent.ModifierFlags` involved.
    var modifiers: UInt

    init(keyCode: UInt32, modifiers: NSEvent.ModifierFlags) {
        self.keyCode = keyCode
        self.modifiers = modifiers.intersection(Self.relevantModifiers).rawValue
    }

    static let relevantModifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    /// ⌥⌘V
    static let showHistoryDefault = KeyCombo(keyCode: UInt32(kVK_ANSI_V), modifiers: [.command, .option])
    /// →
    static let switchFavoritesDefault = KeyCombo(keyCode: UInt32(kVK_RightArrow), modifiers: [])

    /// The shortcut a key press amounts to.
    init(event: NSEvent) {
        self.init(keyCode: UInt32(event.keyCode), modifiers: event.modifierFlags)
    }

    func matches(_ event: NSEvent) -> Bool {
        self == KeyCombo(event: event)
    }

    var modifierFlags: NSEvent.ModifierFlags {
        NSEvent.ModifierFlags(rawValue: modifiers)
    }

    /// The modifiers in the form Carbon's hot-key API expects.
    var carbonModifiers: UInt32 {
        var result: UInt32 = 0
        let flags = modifierFlags
        if flags.contains(.command) { result |= UInt32(cmdKey) }
        if flags.contains(.option) { result |= UInt32(optionKey) }
        if flags.contains(.control) { result |= UInt32(controlKey) }
        if flags.contains(.shift) { result |= UInt32(shiftKey) }
        return result
    }
}

// MARK: Display

extension KeyCombo {
    /// Keys that are named or drawn rather than typed.
    private static let namedKeys: [Int: String] = {
        var names: [Int: String] = [
            kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
            kVK_Return: "↩", kVK_ANSI_KeypadEnter: "⌤", kVK_Tab: "⇥", kVK_Space: "Space",
            kVK_Delete: "⌫", kVK_ForwardDelete: "⌦", kVK_Escape: "⎋",
            kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        ]
        let functionKeys = [
            kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
            kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
        ]
        for (index, key) in functionKeys.enumerated() {
            names[key] = "F\(index + 1)"
        }
        return names
    }()

    /// Characters AppKit uses for keys without a printable character, for
    /// menu key equivalents.
    private static let menuCharacters: [Int: Int] = [
        kVK_LeftArrow: NSLeftArrowFunctionKey, kVK_RightArrow: NSRightArrowFunctionKey,
        kVK_UpArrow: NSUpArrowFunctionKey, kVK_DownArrow: NSDownArrowFunctionKey,
        kVK_Home: NSHomeFunctionKey, kVK_End: NSEndFunctionKey,
        kVK_PageUp: NSPageUpFunctionKey, kVK_PageDown: NSPageDownFunctionKey,
        kVK_ForwardDelete: NSDeleteFunctionKey,
        kVK_F1: NSF1FunctionKey, kVK_F2: NSF2FunctionKey, kVK_F3: NSF3FunctionKey, kVK_F4: NSF4FunctionKey,
        kVK_F5: NSF5FunctionKey, kVK_F6: NSF6FunctionKey, kVK_F7: NSF7FunctionKey, kVK_F8: NSF8FunctionKey,
        kVK_F9: NSF9FunctionKey, kVK_F10: NSF10FunctionKey, kVK_F11: NSF11FunctionKey, kVK_F12: NSF12FunctionKey,
        kVK_F13: NSF13FunctionKey, kVK_F14: NSF14FunctionKey, kVK_F15: NSF15FunctionKey, kVK_F16: NSF16FunctionKey,
        kVK_F17: NSF17FunctionKey, kVK_F18: NSF18FunctionKey, kVK_F19: NSF19FunctionKey, kVK_F20: NSF20FunctionKey,
    ]

    /// True for F1 to F20, which make sense as shortcuts on their own.
    var isFunctionKey: Bool {
        Self.namedKeys[Int(keyCode)]?.hasPrefix("F") == true
    }

    /// The modifier symbols in the order macOS shows them: ⌃⌥⇧⌘.
    var modifierSymbols: String {
        let flags = modifierFlags
        var symbols = ""
        if flags.contains(.control) { symbols += "⌃" }
        if flags.contains(.option) { symbols += "⌥" }
        if flags.contains(.shift) { symbols += "⇧" }
        if flags.contains(.command) { symbols += "⌘" }
        return symbols
    }

    /// The key's name: its symbol, or the letter it types on the user's
    /// Latin layout.
    var keyName: String {
        if let name = Self.namedKeys[Int(keyCode)] { return name }
        if let character = KeyboardLayout.character(forKeyCode: UInt16(keyCode)),
           !character.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return character.uppercased()
        }
        return "Key \(keyCode)"
    }

    /// For example "⌥⌘V".
    var displayString: String {
        modifierSymbols + keyName
    }

    /// The same shortcut spelled out, for VoiceOver.
    var spokenDescription: String {
        let flags = modifierFlags
        var words: [String] = []
        if flags.contains(.control) { words.append("Control") }
        if flags.contains(.option) { words.append("Option") }
        if flags.contains(.shift) { words.append("Shift") }
        if flags.contains(.command) { words.append("Command") }
        let spokenKeys: [Int: String] = [
            kVK_LeftArrow: "Left Arrow", kVK_RightArrow: "Right Arrow", kVK_UpArrow: "Up Arrow",
            kVK_DownArrow: "Down Arrow", kVK_Return: "Return", kVK_ANSI_KeypadEnter: "Enter", kVK_Tab: "Tab",
            kVK_Delete: "Delete", kVK_ForwardDelete: "Forward Delete", kVK_Escape: "Escape",
            kVK_Home: "Home", kVK_End: "End", kVK_PageUp: "Page Up", kVK_PageDown: "Page Down",
        ]
        words.append(spokenKeys[Int(keyCode)] ?? keyName)
        return words.joined(separator: " ")
    }

    /// The character to give an `NSMenuItem` so that it shows this shortcut.
    var menuKeyEquivalent: String? {
        if let code = Self.menuCharacters[Int(keyCode)], let scalar = UnicodeScalar(code) {
            return String(Character(scalar))
        }
        switch Int(keyCode) {
        case kVK_Return: return "\r"
        case kVK_Tab: return "\t"
        case kVK_Space: return " "
        case kVK_Delete: return "\u{8}"
        case kVK_Escape: return "\u{1B}"
        default: return KeyboardLayout.character(forKeyCode: UInt16(keyCode))
        }
    }
}

/// Lookups in the keyboard layout that keyboard shortcuts use.
///
/// With a non-Latin layout active (Persian, for example) macOS resolves
/// ⌘-shortcuts against the user's Latin layout, so that is the one consulted.
enum KeyboardLayout {
    /// The character a key produces without modifiers, lower-cased.
    static func character(forKeyCode keyCode: UInt16) -> String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }
        let layoutData = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data

        return layoutData.withUnsafeBytes { buffer -> String? in
            guard let layout = buffer.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return nil }
            var deadKeyState: UInt32 = 0
            var length = 0
            var characters = [UniChar](repeating: 0, count: 4)
            let status = UCKeyTranslate(
                layout,
                keyCode,
                UInt16(kUCKeyActionDisplay),
                0,
                UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysBit),
                &deadKeyState,
                characters.count,
                &length,
                &characters
            )
            guard status == noErr, length > 0 else { return nil }
            return String(utf16CodeUnits: characters, count: length).lowercased()
        }
    }

    /// The key that produces `character` in the shortcut layout. On a Dvorak
    /// keyboard, for example, "v" is not on the key QWERTY users expect.
    static func keyCode(forCharacter character: String) -> UInt16? {
        let wanted = character.lowercased()
        return (0..<UInt16(128)).first { self.character(forKeyCode: $0) == wanted }
    }
}
