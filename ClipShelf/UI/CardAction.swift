import AppKit

/// Something the user can do with one history item. The same list drives the
/// card's context menu, its VoiceOver actions and the panel's shortcuts.
enum CardAction: CaseIterable {
    /// Copy, close the panel and paste into the app the user came from.
    case paste
    /// Copy with the original formatting; the panel stays open.
    case copy
    case copyAsPlainText
    case toggleFavorite
    case delete

    /// The actions that apply to `item`, in menu order.
    static func available(for item: ClipSummary) -> [CardAction] {
        allCases.filter { $0 != .copyAsPlainText || item.hasRichText }
    }

    func title(for item: ClipSummary) -> String {
        switch self {
        case .paste: return "Paste"
        case .copy: return "Copy"
        case .copyAsPlainText: return "Copy as Plain Text"
        case .toggleFavorite: return item.isFavorite ? "Remove from Favorites" : "Add to Favorites"
        case .delete: return "Delete"
        }
    }

    /// The panel's shortcut for the action, as a menu shows it.
    var keyEquivalent: (key: String, modifiers: NSEvent.ModifierFlags) {
        switch self {
        case .paste: return ("\r", [])
        case .copy: return ("c", .command)
        case .copyAsPlainText: return ("c", [.command, .shift])
        case .toggleFavorite: return ("d", .command)
        case .delete: return ("\u{8}", [])
        }
    }
}

/// What a card looks like at normal and at increased contrast.
///
/// With "Increase contrast" switched on in System Settings, hairlines become
/// solid lines and faint controls become clearly visible.
struct CardStyle: Equatable {
    var borderWidth: CGFloat
    var borderOpacity: Double
    var highlightBorderWidth: CGFloat
    var highlightTintOpacity: Double
    /// The star offered on a card that is not a favorite.
    var faintStarOpacity: Double
    /// White behind plain text and images, in light and dark mode.
    var lightBackgroundOpacity: Double
    var darkBackgroundOpacity: Double
    var buttonBorderOpacity: Double

    static let standard = CardStyle(
        borderWidth: 0.5,
        borderOpacity: 0.1,
        highlightBorderWidth: 2,
        highlightTintOpacity: 0.10,
        faintStarOpacity: 0.25,
        lightBackgroundOpacity: 0.6,
        darkBackgroundOpacity: 0.09,
        buttonBorderOpacity: 0.16
    )

    static let increasedContrast = CardStyle(
        borderWidth: 1,
        borderOpacity: 0.6,
        highlightBorderWidth: 3,
        highlightTintOpacity: 0.14,
        faintStarOpacity: 0.6,
        lightBackgroundOpacity: 0.85,
        darkBackgroundOpacity: 0.16,
        buttonBorderOpacity: 0.7
    )

    static func style(increasedContrast: Bool) -> CardStyle {
        increasedContrast ? .increasedContrast : .standard
    }

    /// How long the "Copied to clipboard" confirmation takes to fade in and
    /// out. With "Reduce motion" on it simply appears.
    static func feedbackFadeDuration(reduceMotion: Bool) -> TimeInterval {
        reduceMotion ? 0 : 0.12
    }
}

/// The gold of a favorite's star, on cards and in the header.
enum FavoriteTint {
    /// - Parameters:
    ///   - onDark: The star sits on a dark surface (dark mode, a dark
    ///     formatted card, or a photo).
    ///   - increasedContrast: "Increase contrast" is on in System Settings.
    static func color(onDark: Bool, increasedContrast: Bool = false) -> NSColor {
        if onDark {
            return NSColor(srgbRed: 1, green: 0.82, blue: 0.2, alpha: 1)
        }
        return increasedContrast
            ? NSColor(srgbRed: 0.65, green: 0.36, blue: 0, alpha: 1)
            : NSColor(srgbRed: 0.95, green: 0.6, blue: 0.04, alpha: 1)
    }

    /// The same gold, following the appearance it is drawn in.
    static func dynamicColor(increasedContrast: Bool, alpha: CGFloat = 1) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return color(onDark: isDark, increasedContrast: increasedContrast).withAlphaComponent(alpha)
        }
    }
}

/// The user's display accommodations that the panel adapts to, from
/// System Settings › Accessibility › Display.
struct DisplayOptions: Equatable {
    var increasedContrast = false
    var reduceMotion = false

    /// The current system settings.
    static var system: DisplayOptions {
        let workspace = NSWorkspace.shared
        return DisplayOptions(
            increasedContrast: workspace.accessibilityDisplayShouldIncreaseContrast,
            reduceMotion: workspace.accessibilityDisplayShouldReduceMotion
        )
    }
}
