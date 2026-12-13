import AppKit
import ApplicationServices
import Carbon.HIToolbox

@MainActor
protocol PasteDestination {
    func paste(into app: NSRunningApplication?)
}

/// Pastes into another app by sending it ⌘V.
///
/// Sending keystrokes to other apps requires the Accessibility permission.
/// The first time it is needed, the user gets an explanation of what it is
/// for before the system's own prompt appears.
@MainActor
final class PasteService: PasteDestination {
    private let defaults: UserDefaults
    private var hasExplainedThisSession = false

    private static let explainedKey = "hasExplainedAccessibilityPermission"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Whether the system currently lets this app send keystrokes.
    var isTrusted: Bool {
        AXIsProcessTrusted()
    }

    /// Sends ⌘V to `app`, bringing it to the front first if needed. The
    /// content to paste must already be on the clipboard.
    func paste(into app: NSRunningApplication?) {
        guard isTrusted else {
            explainPermission()
            return
        }

        guard let app, !app.isTerminated, app != .current else { NSSound.beep(); return }
        let count = NSPasteboard.general.changeCount
        if !app.isActive { app.activate() }
        awaitTarget(app, count: count, attempts: 30)
    }

    private func awaitTarget(_ target: NSRunningApplication, count: Int, attempts: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in
            guard !target.isTerminated, count == NSPasteboard.general.changeCount else { return }
            if target.isActive && NSWorkspace.shared.frontmostApplication == target {
                Self.postCommandV()
            } else if attempts > 0 {
                self?.awaitTarget(target, count: count, attempts: attempts - 1)
            } else { NSSound.beep() }
        }
    }

    private static func postCommandV() {
        // The key that types "v" in the user's layout; position 9 on QWERTY.
        let keyCode = KeyboardLayout.keyCode(forCharacter: "v") ?? UInt16(kVK_ANSI_V)
        let source = CGEventSource(stateID: .combinedSessionState)
        // Keys the user is still holding (Return, or the shortcut's Option)
        // must not leak into the synthesized event.
        source?.setLocalEventsFilterDuringSuppressionState(
            [.permitLocalMouseEvents, .permitSystemDefinedEvents],
            state: .eventSuppressionStateSuppressionInterval
        )

        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        else {
            Log.app.error("Could not create the paste keystroke")
            return
        }
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.post(tap: .cgSessionEventTap)
        keyUp.post(tap: .cgSessionEventTap)
    }

    /// Explains why the permission is needed, then lets the system ask for
    /// it. Shown the first time ever, and after that at most once per launch
    /// while the permission is still missing.
    private func explainPermission() {
        guard !hasExplainedThisSession else { return }
        hasExplainedThisSession = true
        let isFirstTime = !defaults.bool(forKey: Self.explainedKey)
        defaults.set(true, forKey: Self.explainedKey)

        let name = AppInfo.name
        let nextStep = isFirstTime
            ? "Choose Continue, then turn on \(name) in the list that System Settings shows."
            : "\(name) is still switched off under System Settings > Privacy & Security > Accessibility."

        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Let \(name) paste for you?"
        alert.informativeText = """
            The item is on your clipboard. Press ⌘V to paste it yourself this time.

            To paste automatically when you press Return, \(name) needs the \
            Accessibility permission. macOS requires it for any app that sends \
            keystrokes to other apps. \(name) uses it for one thing only: \
            sending ⌘V to the app you were working in.

            \(nextStep)
            """
        alert.addButton(withTitle: "Continue")
        alert.addButton(withTitle: "Not Now")

        guard alert.runModal() == .alertFirstButtonReturn else { return }

        // Adds the app to the Accessibility list and shows the system prompt
        // with its "Open System Settings" button.
        let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary)
    }
}
