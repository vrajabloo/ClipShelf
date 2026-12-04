import AppKit

/// The system's pasteboard-privacy decision for this app.
///
/// Since macOS 15.4 the system can require the user's consent before an app
/// reads the general pasteboard without a paste gesture, which is exactly what
/// a clipboard manager does. Where the system enforces this, the user decides
/// per app in System Settings > Privacy & Security.
enum PasteboardAccess: String {
    /// No restriction, or a system that predates pasteboard privacy.
    case unrestricted
    /// The system asks the user each time the app reads the pasteboard.
    case ask
    /// The user chose to always allow this app.
    case alwaysAllow
    /// The user denied access; the app cannot record anything.
    case alwaysDeny

    static func current(for pasteboard: NSPasteboard = .general) -> PasteboardAccess {
        guard #available(macOS 15.4, *) else { return .unrestricted }
        switch pasteboard.accessBehavior {
        case .ask: return .ask
        case .alwaysAllow: return .alwaysAllow
        case .alwaysDeny: return .alwaysDeny
        case .default: return .unrestricted
        @unknown default: return .unrestricted
        }
    }
}
