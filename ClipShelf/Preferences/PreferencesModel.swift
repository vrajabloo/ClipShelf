import AppKit
import Carbon.HIToolbox
import Combine

/// An app on the ignore list, as the preferences window shows it.
struct IgnoredApp: Identifiable, Equatable {
    let bundleID: String
    let name: String
    let icon: NSImage

    var id: String { bundleID }

    static func == (lhs: IgnoredApp, rhs: IgnoredApp) -> Bool {
        lhs.bundleID == rhs.bundleID && lhs.name == rhs.name
    }
}

/// Everything the preferences window does that is more than flipping a
/// stored setting: recording shortcuts, the ignore list, and the login item.
@MainActor
final class PreferencesModel: ObservableObject {
    let settings: AppSettings
    private let hotKeys: HotKeyCenter?
    private let loginItem: LoginItemControlling

    /// The row waiting for a key press, if any.
    @Published private(set) var recordingAction: ShortcutAction?
    /// Why the last shortcut was refused, shown under the list.
    /// Why the last shortcut was refused. Also spoken, because it appears
    /// away from where VoiceOver is.
    @Published private(set) var shortcutMessage: String? {
        didSet {
            if let shortcutMessage, shortcutMessage != oldValue {
                say(shortcutMessage)
            }
        }
    }
    /// Speaks a message through VoiceOver. Replaced in tests.
    var announce: ((String) -> Void)?
    @Published var selectedIgnoredBundleID: String?
    @Published private(set) var ignoredApps: [IgnoredApp] = []
    @Published private(set) var loginItemState: LoginItemState
    /// What the user needs to know about the login item, if anything.
    @Published private(set) var loginItemMessage: String?

    /// The "Done" button was pressed.
    var onDone: (() -> Void)?
    /// Asks the user to pick applications, then calls back with their
    /// locations. Provided by the window, which owns the open panel.
    var chooseApplications: ((@escaping ([URL]) -> Void) -> Void)?

    private var keyMonitor: Any?
    private var subscription: AnyCancellable?

    init(settings: AppSettings, hotKeys: HotKeyCenter?, loginItem: LoginItemControlling) {
        self.settings = settings
        self.hotKeys = hotKeys
        self.loginItem = loginItem
        loginItemState = loginItem.state
        updateLoginItemMessage()
        ignoredApps = Self.resolve(settings.ignoredBundleIDs)
        subscription = settings.$ignoredBundleIDs.dropFirst().sink { [weak self] bundleIDs in
            self?.ignoredApps = Self.resolve(bundleIDs)
        }
    }

    // MARK: Shortcuts

    func toggleRecording(for action: ShortcutAction) {
        if recordingAction == action {
            stopRecording()
        } else {
            startRecording(for: action)
        }
    }

    private func say(_ message: String) {
        if let announce {
            announce(message)
        } else if let window = NSApp.keyWindow {
            NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [
                .announcement: message,
                .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ])
        }
    }

    func startRecording(for action: ShortcutAction) {
        stopRecording()
        recordingAction = action
        shortcutMessage = nil
        say("Press the new shortcut, or Escape to cancel.")
        // Otherwise pressing the current shortcut would open the panel
        // instead of being recorded.
        hotKeys?.isSuspended = true
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.recordingAction != nil else { return event }
            self.handleRecordingKey(event)
            return nil
        }
    }

    func stopRecording() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        keyMonitor = nil
        recordingAction = nil
        hotKeys?.isSuspended = false
    }

    private func handleRecordingKey(_ event: NSEvent) {
        guard let action = recordingAction else { return }
        let combo = KeyCombo(event: event)
        // A bare Escape backs out; with modifiers it can be a shortcut.
        if combo == KeyCombo(keyCode: UInt32(kVK_Escape), modifiers: []) {
            stopRecording()
            return
        }
        record(combo, for: action)
    }

    /// Makes `combo` the shortcut of `action` if it is usable. Otherwise
    /// explains why not and keeps listening. Returns whether it was accepted.
    @discardableResult
    func record(_ combo: KeyCombo, for action: ShortcutAction) -> Bool {
        if let problem = ShortcutRules.problem(with: combo, for: action, current: settings.shortcuts) {
            shortcutMessage = problem.message
            return false
        }
        let previous = settings.shortcut(for: action)
        settings.shortcuts[action] = ShortcutSetting(isEnabled: true, combo: combo)
        stopRecording()

        if !isRegistered(action) {
            // The system refused it; another app holds these keys.
            settings.shortcuts[action] = previous
            shortcutMessage = "\(combo.displayString) is not available. Another app may be using it."
            return false
        }
        shortcutMessage = nil
        return true
    }

    func setEnabled(_ isEnabled: Bool, for action: ShortcutAction) {
        var setting = settings.shortcut(for: action)
        guard setting.isEnabled != isEnabled else { return }
        setting.isEnabled = isEnabled
        settings.shortcuts[action] = setting
        shortcutMessage = isRegistered(action)
            ? nil
            : "\(setting.combo.displayString) is not available. Another app may be using it."
    }

    func restoreDefaultShortcuts() {
        stopRecording()
        settings.restoreDefaultShortcuts()
        shortcutMessage = isRegistered(.showHistory)
            ? nil
            : "\(KeyCombo.showHistoryDefault.displayString) is not available. Another app may be using it."
    }

    var shortcutsAreDefault: Bool {
        ShortcutAction.allCases.allSatisfy { settings.shortcut(for: $0) == .default(for: $0) }
    }

    /// Whether the system accepted a global shortcut. Shortcuts that only
    /// work inside the panel need no registration.
    private func isRegistered(_ action: ShortcutAction) -> Bool {
        guard action.isGlobal, let hotKeys else { return true }
        return hotKeys.isShowHistoryShortcutAvailable
    }

    // MARK: Ignored apps

    private static func resolve(_ bundleIDs: [String]) -> [IgnoredApp] {
        bundleIDs
            .map { bundleID -> IgnoredApp in
                guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
                    // Not installed (any more): show what is known.
                    return IgnoredApp(
                        bundleID: bundleID,
                        name: bundleID,
                        icon: NSWorkspace.shared.icon(for: .applicationBundle)
                    )
                }
                return IgnoredApp(
                    bundleID: bundleID,
                    name: FileManager.default.displayName(atPath: url.path).replacingOccurrences(
                        of: ".app", with: "", options: [.anchored, .backwards]
                    ),
                    icon: NSWorkspace.shared.icon(forFile: url.path)
                )
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The "+" button: lets the user pick apps and adds them.
    func addIgnoredApps() {
        chooseApplications? { [weak self] urls in
            self?.addIgnoredApps(at: urls)
        }
    }

    /// Adds the apps at `urls`. Anything that is not an app is skipped.
    func addIgnoredApps(at urls: [URL]) {
        var bundleIDs = settings.ignoredBundleIDs
        var lastAdded: String?
        for url in urls {
            guard let bundleID = Bundle(url: url)?.bundleIdentifier, !bundleID.isEmpty else { continue }
            if !bundleIDs.contains(bundleID) {
                bundleIDs.append(bundleID)
            }
            lastAdded = bundleID
        }
        guard let lastAdded else { return }
        settings.ignoredBundleIDs = bundleIDs
        selectedIgnoredBundleID = lastAdded
    }

    /// The "−" button: removes the selected app and selects its neighbour.
    func removeSelectedIgnoredApp() {
        guard let selected = selectedIgnoredBundleID,
              let index = ignoredApps.firstIndex(where: { $0.bundleID == selected })
        else { return }
        let remaining = ignoredApps.filter { $0.bundleID != selected }
        settings.ignoredBundleIDs.removeAll { $0 == selected }
        selectedIgnoredBundleID = remaining.isEmpty ? nil : remaining[min(index, remaining.count - 1)].bundleID
    }

    // MARK: Login item

    /// Whether the checkbox is on. An item waiting for approval counts: the
    /// user asked for it.
    var opensAtLogin: Bool {
        loginItemState == .enabled || loginItemState == .requiresApproval
    }

    func setOpensAtLogin(_ isEnabled: Bool) {
        var failure: String?
        do {
            try loginItem.setEnabled(isEnabled)
        } catch {
            Log.app.error("Could not change the login item: \(error.localizedDescription, privacy: .public)")
            failure = "\(AppInfo.name) couldn’t be \(isEnabled ? "added to" : "removed from") your login items. \(error.localizedDescription)"
        }
        loginItemState = loginItem.state
        updateLoginItemMessage()
        if let failure {
            loginItemMessage = failure
        }
    }

    /// The system's setting can change behind the app's back (in System
    /// Settings), so it is read again whenever the window appears.
    func refreshLoginItem() {
        loginItemState = loginItem.state
        updateLoginItemMessage()
    }

    private func updateLoginItemMessage() {
        switch loginItemState {
        case .requiresApproval:
            loginItemMessage = "Allow \(AppInfo.name) in System Settings › General › Login Items."
        case .enabled, .disabled, .unavailable:
            loginItemMessage = nil
        }
    }
}
