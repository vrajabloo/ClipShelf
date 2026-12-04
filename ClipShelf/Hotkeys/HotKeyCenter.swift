import AppKit
import Combine

/// Keeps the system-wide shortcuts registered to match the settings.
@MainActor
final class HotKeyCenter {
    /// The "Show Clipboard History" shortcut was pressed.
    var onShowHistory: (() -> Void)?

    private let settings: AppSettings
    private var showHistoryHotKey: GlobalHotKey?
    private var registeredCombo: KeyCombo?
    private var subscription: AnyCancellable?

    /// While `true` no shortcut is registered, so that the keys reach the
    /// preferences window when the user records a new shortcut.
    var isSuspended = false {
        didSet {
            if isSuspended != oldValue { apply(settings.shortcut(for: .showHistory)) }
        }
    }

    init(settings: AppSettings) {
        self.settings = settings
        apply(settings.shortcut(for: .showHistory))
        // `@Published` announces a change before the property holds it, so
        // the new value is taken from the announcement.
        subscription = settings.$shortcuts.dropFirst().sink { [weak self] shortcuts in
            self?.apply(shortcuts[.showHistory] ?? .default(for: .showHistory))
        }
    }

    /// The shortcut that currently opens the history, if one is registered.
    var activeShowHistoryCombo: KeyCombo? {
        showHistoryHotKey == nil ? nil : registeredCombo
    }

    /// Whether the system accepted the shortcut the settings ask for. `true`
    /// when the shortcut is switched off or suspended.
    var isShowHistoryShortcutAvailable: Bool {
        let setting = settings.shortcut(for: .showHistory)
        return !setting.isEnabled || isSuspended || activeShowHistoryCombo == setting.combo
    }

    private func apply(_ setting: ShortcutSetting) {
        let wanted = setting.isEnabled && !isSuspended ? setting.combo : nil
        guard wanted != activeShowHistoryCombo else { return }

        // Release the old registration first; the new one may be the same
        // keys with a different meaning to the system.
        showHistoryHotKey = nil
        registeredCombo = nil
        guard let wanted else { return }

        showHistoryHotKey = GlobalHotKey(combo: wanted) { [weak self] in
            self?.onShowHistory?()
        }
        registeredCombo = showHistoryHotKey == nil ? nil : wanted
    }
}
