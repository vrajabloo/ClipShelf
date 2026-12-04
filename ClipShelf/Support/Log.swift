import os

/// Unified-logging channels. Clipboard contents are never logged, only
/// counts, kinds and sizes.
enum Log {
    static let app = Logger(subsystem: AppInfo.bundleIdentifier, category: "app")
    static let capture = Logger(subsystem: AppInfo.bundleIdentifier, category: "capture")
    static let storage = Logger(subsystem: AppInfo.bundleIdentifier, category: "storage")
    static let sync = Logger(subsystem: AppInfo.bundleIdentifier, category: "sync")
}
