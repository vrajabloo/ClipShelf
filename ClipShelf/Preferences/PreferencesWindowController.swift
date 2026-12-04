import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The preferences window: a small, button-less window that closes with
/// "Done", Escape or ⌘W.
@MainActor
final class PreferencesWindowController: NSObject, NSWindowDelegate {
    let model: PreferencesModel
    let window: PreferencesWindow

    /// The app to hand keyboard focus back to when the window closes.
    private var previousApp: NSRunningApplication?

    init(
        settings: AppSettings,
        hotKeys: HotKeyCenter?,
        loginItem: LoginItemControlling = MainAppLoginItem(),
        syncStatus: SyncStatusModel? = nil
    ) {
        model = PreferencesModel(settings: settings, hotKeys: hotKeys, loginItem: loginItem)

        let hosting = NSHostingController(
            rootView: PreferencesView(model: model, settings: settings, syncStatus: syncStatus ?? SyncStatusModel())
        )
        // The window follows the content's height, which changes when a
        // message appears under a control.
        hosting.sizingOptions = [.preferredContentSize]
        // The content reaches under the (invisible) title bar.
        hosting.safeAreaRegions = []
        window = PreferencesWindow(content: hosting)
        // Sized before it is first shown, so it can be centered.
        window.setContentSize(hosting.sizeThatFits(in: NSSize(width: PreferencesView.width, height: 10_000)))
        super.init()

        window.delegate = self
        window.onCancel = { [weak self] in self?.close() }
        model.onDone = { [weak self] in self?.close() }
        model.chooseApplications = { [weak self] completion in
            self?.chooseApplications(completion)
        }
    }

    var isOpen: Bool { window.isVisible }

    func show() {
        if !window.isVisible {
            let frontmost = NSWorkspace.shared.frontmostApplication
            previousApp = frontmost?.bundleIdentifier == AppInfo.bundleIdentifier ? nil : frontmost
            model.refreshLoginItem()
            window.layoutIfNeeded()
            window.center()
        }
        // A menu-bar app is not active just because its menu was used.
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func close() {
        window.close()
    }

    func windowWillClose(_ notification: Notification) {
        model.stopRecording()
        // Give the keyboard back to the app the user came from.
        if let previousApp, !previousApp.isTerminated {
            NSApp.yieldActivation(to: previousApp)
            previousApp.activate()
        }
        previousApp = nil
    }

    func windowDidResignKey(_ notification: Notification) {
        // A shortcut is only recorded while the window can see the keys.
        if window.attachedSheet == nil {
            model.stopRecording()
        }
    }

    private func chooseApplications(_ completion: @escaping ([URL]) -> Void) {
        model.stopRecording()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.prompt = "Ignore"
        panel.message = "Choose apps whose copied data should never be stored."
        panel.beginSheetModal(for: window) { response in
            if response == .OK {
                completion(panel.urls)
            }
        }
    }
}

/// A titled window without title-bar buttons, on a translucent backdrop.
final class PreferencesWindow: NSWindow {
    /// Escape or ⌘W was pressed.
    var onCancel: (() -> Void)?

    init(content: NSViewController) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: PreferencesView.width, height: 600),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: true
        )
        // The title is drawn by the content; this one is for Mission Control
        // and VoiceOver.
        title = "Clipboard History"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            standardWindowButton(button)?.isHidden = true
        }
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]

        contentViewController = content
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }

    // The app has no main menu to provide ⌘W.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection(KeyCombo.relevantModifiers)
        if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "w" {
            onCancel?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
