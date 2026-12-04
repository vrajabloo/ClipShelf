import AppKit
import Carbon.HIToolbox

/// The commands whose keyboard shortcut the user can change.
enum ShortcutAction: String, CaseIterable, Codable, Identifiable {
    /// Opens or closes the history panel, from any app.
    case showHistory
    /// Switches the open panel between the whole history and Favorites.
    case switchFavorites

    var id: String { rawValue }

    var title: String {
        switch self {
        case .showHistory: return "Show Clipboard History"
        case .switchFavorites: return "Switch to/from Favorites"
        }
    }

    var defaultCombo: KeyCombo {
        switch self {
        case .showHistory: return .showHistoryDefault
        case .switchFavorites: return .switchFavoritesDefault
        }
    }

    /// A global shortcut works in every app; the others only in the panel.
    var isGlobal: Bool {
        self == .showHistory
    }
}

/// One row of the Shortcuts list: whether the shortcut is on, and its keys.
struct ShortcutSetting: Equatable, Codable {
    var isEnabled = true
    var combo: KeyCombo

    static func `default`(for action: ShortcutAction) -> ShortcutSetting {
        ShortcutSetting(isEnabled: true, combo: action.defaultCombo)
    }

    /// How the shortcut is written in the preferences and the menu. The
    /// default Favorites shortcut is a pair: → goes there, ← comes back.
    func displayString(for action: ShortcutAction) -> String {
        if action == .switchFavorites, combo == .switchFavoritesDefault {
            return "→ (←)"
        }
        return combo.displayString
    }

    func spokenDescription(for action: ShortcutAction) -> String {
        if action == .switchFavorites, combo == .switchFavoritesDefault {
            return "Right Arrow, and Left Arrow to go back"
        }
        return combo.spokenDescription
    }
}

/// Why a recorded shortcut cannot be used.
enum ShortcutProblem: Equatable {
    /// A shortcut that works in every app must not be a key people type.
    case needsModifier
    /// Inside the panel, plain keys type into the search field.
    case typesText
    /// The panel already uses these keys for something else.
    case reservedByPanel
    /// Another command in the list has this shortcut.
    case usedBy(ShortcutAction)

    var message: String {
        switch self {
        case .needsModifier:
            return "Include ⌘, ⌥ or ⌃ in the shortcut, or use a function key."
        case .typesText:
            return "That key types into the search field. Add ⌘, ⌥ or ⌃, or use an arrow or function key."
        case .reservedByPanel:
            return "The panel already uses that shortcut."
        case .usedBy(let action):
            return "“\(action.title)” already uses that shortcut."
        }
    }
}

enum ShortcutRules {
    private static let commandLike: NSEvent.ModifierFlags = [.command, .option, .control]

    /// What the panel does with keys that are not configurable.
    private static let panelKeys: Set<KeyCombo> = {
        var combos: Set<KeyCombo> = []
        let plain = [
            kVK_UpArrow, kVK_DownArrow, kVK_Return, kVK_ANSI_KeypadEnter, kVK_Escape, kVK_Delete,
            kVK_ForwardDelete, kVK_Tab, kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown,
        ]
        for key in plain {
            combos.insert(KeyCombo(keyCode: UInt32(key), modifiers: []))
        }
        combos.insert(KeyCombo(keyCode: UInt32(kVK_Tab), modifiers: .shift))
        combos.insert(KeyCombo(keyCode: UInt32(kVK_Return), modifiers: .control))
        combos.insert(KeyCombo(keyCode: UInt32(kVK_UpArrow), modifiers: .command))
        combos.insert(KeyCombo(keyCode: UInt32(kVK_DownArrow), modifiers: .command))
        return combos
    }()

    /// ⌘-letter shortcuts of the panel, compared by the letter typed so they
    /// are right on every keyboard layout.
    private static let panelCommandLetters: Set<String> = ["a", "c", "d", "f", "v", "x", "z", ","]

    /// Returns what is wrong with using `combo` for `action`, or `nil` if it
    /// is fine. `current` holds the shortcuts of all actions.
    static func problem(
        with combo: KeyCombo,
        for action: ShortcutAction,
        current: [ShortcutAction: ShortcutSetting]
    ) -> ShortcutProblem? {
        let flags = combo.modifierFlags
        let hasCommandLike = !flags.intersection(commandLike).isEmpty

        if action.isGlobal {
            guard hasCommandLike || combo.isFunctionKey else { return .needsModifier }
        } else {
            if panelKeys.contains(combo) { return .reservedByPanel }
            let letter = KeyboardLayout.character(forKeyCode: UInt16(combo.keyCode)) ?? ""
            if flags.subtracting(.shift) == .command, panelCommandLetters.contains(letter) {
                return .reservedByPanel
            }
            let isArrow = [kVK_LeftArrow, kVK_RightArrow].contains(Int(combo.keyCode))
            guard hasCommandLike || combo.isFunctionKey || (isArrow && flags.isEmpty) else { return .typesText }
        }

        for (other, setting) in current where other != action && setting.combo == combo {
            return .usedBy(other)
        }
        return nil
    }
}
