import AppKit

/// Icons of the apps items were copied from, looked up once per app.
@MainActor
final class AppIconProvider {
    static let iconSize = NSSize(width: 16, height: 16)

    private var cache: [String: NSImage?] = [:]

    /// The app's icon, or `nil` if the app is no longer installed.
    func icon(forBundleID bundleID: String?) -> NSImage? {
        guard let bundleID else { return nil }
        if let cached = cache[bundleID] { return cached }

        var icon: NSImage?
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let image = NSWorkspace.shared.icon(forFile: url.path)
            image.size = Self.iconSize
            icon = image
        }
        cache[bundleID] = .some(icon)
        return icon
    }
}
