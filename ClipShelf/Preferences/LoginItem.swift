import ServiceManagement

/// Whether the app starts when the user logs in.
enum LoginItemState: Equatable {
    case enabled
    case disabled
    /// Registered, but the user has to allow it in System Settings.
    case requiresApproval
    /// The system cannot register this copy of the app.
    case unavailable
}

/// The system's "open at login" switch for this app. A protocol so that
/// tests never touch the real login items.
protocol LoginItemControlling {
    var state: LoginItemState { get }
    func setEnabled(_ isEnabled: Bool) throws
}

/// The real thing: `SMAppService.mainApp`, which shows the app under
/// System Settings › General › Login Items.
struct MainAppLoginItem: LoginItemControlling {
    var state: LoginItemState {
        switch SMAppService.mainApp.status {
        case .enabled: return .enabled
        case .notRegistered: return .disabled
        case .requiresApproval: return .requiresApproval
        case .notFound: return .unavailable
        @unknown default: return .unavailable
        }
    }

    func setEnabled(_ isEnabled: Bool) throws {
        if isEnabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }

    /// Opens the Login Items pane, where a pending item is approved.
    static func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
