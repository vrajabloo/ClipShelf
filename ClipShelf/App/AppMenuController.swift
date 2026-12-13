import AppKit
import Carbon.HIToolbox

/// Builds the app's menu, shown by the panel's gear button and by a
/// right-click on the menu-bar icon.
@MainActor
final class AppMenuController: NSObject {
    var onClearHistory: (() -> Void)?
    var extras: ((NSMenu) -> Void)?
    var onPaste: (() -> Void)?
    var onToggleHistory: (() -> Void)?
    var onSwitchFavorites: (() -> Void)?
    var onOpenPreferences: (() -> Void)?
    /// Whether "Paste" has something to act on right now.
    var canPaste: (() -> Bool)?
    /// Whether the panel is open on Favorites right now.
    var isShowingFavorites: (() -> Bool)?
    /// The shortcut to display next to a command, or `nil` if it has none
    /// at the moment (switched off, or refused by the system).
    var shortcut: ((ShortcutAction) -> KeyCombo?)?

    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        menu.addItem(item("Clear History…", #selector(clearHistory)))
        menu.addItem(.separator())

        let paste = item("Paste", #selector(paste), key: "v", modifiers: .command)
        paste.isEnabled = canPaste?() ?? false
        menu.addItem(paste)

        let show = item("Show Clipboard History", #selector(toggleHistory))
        display(shortcut?(.showHistory), on: show)
        menu.addItem(show)

        let showingFavorites = isShowingFavorites?() ?? false
        let favorites = item(
            showingFavorites ? "Switch from Favorites" : "Switch to Favorites",
            #selector(switchFavorites)
        )
        var favoritesCombo = shortcut?(.switchFavorites)
        if favoritesCombo == .switchFavoritesDefault, showingFavorites {
            // The default shortcut is a pair: → goes there, ← comes back.
            favoritesCombo = KeyCombo(keyCode: UInt32(kVK_LeftArrow), modifiers: [])
        }
        display(favoritesCombo, on: favorites)
        menu.addItem(favorites)

        menu.addItem(.separator())
        extras?(menu)
        menu.addItem(item("Preferences…", #selector(openPreferences), key: ",", modifiers: .command))
        let quit = NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        quit.target = NSApp
        menu.addItem(quit)
        return menu
    }

    private func item(
        _ title: String,
        _ action: Selector,
        key: String = "",
        modifiers: NSEvent.ModifierFlags = []
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.target = self
        return item
    }

    private func display(_ combo: KeyCombo?, on item: NSMenuItem) {
        guard let combo, let key = combo.menuKeyEquivalent else { return }
        item.keyEquivalent = key
        item.keyEquivalentModifierMask = combo.modifierFlags
    }

    @objc private func clearHistory() { onClearHistory?() }
    @objc private func paste() { onPaste?() }
    @objc private func toggleHistory() { onToggleHistory?() }
    @objc private func switchFavorites() { onSwitchFavorites?() }
    @objc private func openPreferences() { onOpenPreferences?() }
}
