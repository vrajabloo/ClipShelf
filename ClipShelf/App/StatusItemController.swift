import AppKit

/// The menu-bar icon. A click toggles the history panel; a right-click or
/// Control-click shows the menu.
@MainActor
final class StatusItemController: NSObject {
    var onClick: (() -> Void)?
    var menuProvider: (() -> NSMenu)?

    private let statusItem: NSStatusItem

    override init() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        guard let button = statusItem.button else { return }
        button.image = MenuBarIcon.image()
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleNone
        button.toolTip = AppInfo.name
        button.setAccessibilityLabel(AppInfo.name)
        button.setAccessibilityHelp("Shows your clipboard history")
        button.target = self
        button.action = #selector(buttonClicked(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    /// The icon's rectangle in screen coordinates, or `nil` when the menu
    /// bar has no room to show it.
    func indicatePause(_ paused: Bool) {
        statusItem.button?.image = paused ? NSImage(systemSymbolName: "pause.circle", accessibilityDescription: "Recording paused") : MenuBarIcon.image()
        statusItem.button?.toolTip = paused ? "Clipboard recording paused" : AppInfo.name
    }

    var anchorRect: NSRect? {
        guard let window = statusItem.button?.window, window.isVisible else { return nil }
        return window.frame
    }

    /// Keeps the icon highlighted while the panel is open, as menus do.
    func setHighlighted(_ isHighlighted: Bool) {
        // After the click's own tracking has finished, which would otherwise
        // clear the highlight again.
        DispatchQueue.main.async { [weak self] in
            self?.statusItem.button?.highlight(isHighlighted)
        }
    }

    @objc private func buttonClicked(_ sender: Any?) {
        let event = NSApp.currentEvent
        let wantsMenu = event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true
        if wantsMenu {
            showMenu()
        } else {
            onClick?()
        }
    }

    private func showMenu() {
        guard let menu = menuProvider?() else { return }
        // Attaching the menu only for this click keeps the plain click free
        // for the panel.
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }
}
