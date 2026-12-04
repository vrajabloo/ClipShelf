import Foundation

enum AppPaths {
    /// `~/Library/Application Support/<AppName>/`
    static func supportDirectory() throws -> URL {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        return base.appendingPathComponent(AppInfo.name, isDirectory: true)
    }
}
