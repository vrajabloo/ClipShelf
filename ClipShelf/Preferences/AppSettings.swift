import Combine
import Foundation

/// What kinds of clipboard content are collected.
enum CollectMode: String, CaseIterable, Identifiable {
    case all
    case textOnly
    case textAndImages

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "All"
        case .textOnly: return "Text only"
        case .textAndImages: return "Text and images"
        }
    }
}

/// How long non-favorite items are kept.
enum Retention: String, CaseIterable, Identifiable {
    case day1
    case days7
    case days30
    case days90
    case year1
    case forever

    var id: String { rawValue }

    var title: String {
        switch self {
        case .day1: return "1 day"
        case .days7: return "7 days"
        case .days30: return "30 days"
        case .days90: return "90 days"
        case .year1: return "1 year"
        case .forever: return "Forever"
        }
    }

    /// Maximum age of an item, or `nil` when items never expire.
    var interval: TimeInterval? {
        let day: TimeInterval = 24 * 60 * 60
        switch self {
        case .day1: return day
        case .days7: return 7 * day
        case .days30: return 30 * day
        case .days90: return 90 * day
        case .year1: return 365 * day
        case .forever: return nil
        }
    }
}

/// User preferences, persisted in `UserDefaults`. Main thread only.
final class AppSettings: ObservableObject {
    private enum Key {
        static let universalClipboard = "universalClipboardEnabled"
        static let collectMode = "collectMode"
        static let retention = "retention"
        static let ignoredBundleIDs = "ignoredBundleIDs"
        static let shortcuts = "shortcuts"
        static let recordPasswords = "recordPasswords"
        static let syncEnabled = "syncEnabled"
        static let syncDeviceID = "syncDeviceID"
    }

    private let defaults: UserDefaults

    @Published var universalClipboardEnabled: Bool {
        didSet { defaults.set(universalClipboardEnabled, forKey: Key.universalClipboard) }
    }

    @Published var collectMode: CollectMode {
        didSet { defaults.set(collectMode.rawValue, forKey: Key.collectMode) }
    }

    @Published var retention: Retention {
        didSet { defaults.set(retention.rawValue, forKey: Key.retention) }
    }

    /// Bundle identifiers of apps whose copies are never stored.
    @Published var ignoredBundleIDs: [String] {
        didSet { defaults.set(ignoredBundleIDs, forKey: Key.ignoredBundleIDs) }
    }

    /// Keep what password managers mark as secret. Off until the user asks
    /// for it. Passwords expire separately from ordinary history.
    @Published var recordPasswords: Bool {
        didSet { defaults.set(recordPasswords, forKey: Key.recordPasswords) }
    }

    /// Share the history with the user's other Macs through iCloud Drive.
    /// Off until the user asks for it: it puts the history in iCloud.
    @Published var syncEnabled: Bool {
        didSet { defaults.set(syncEnabled, forKey: Key.syncEnabled) }
    }

    /// Names this Mac in the sync folder. Made up once, not derived from
    /// anything about the Mac or its user.
    let syncDeviceID: String

    /// The keyboard shortcuts, one entry per action.
    @Published var shortcuts: [ShortcutAction: ShortcutSetting] {
        didSet {
            guard shortcuts != oldValue else { return }
            let stored = Dictionary(uniqueKeysWithValues: shortcuts.map { ($0.key.rawValue, $0.value) })
            if let data = try? JSONEncoder().encode(stored) {
                defaults.set(data, forKey: Key.shortcuts)
            }
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Key.universalClipboard: true,
            Key.collectMode: CollectMode.all.rawValue,
            Key.retention: Retention.days30.rawValue,
        ])
        universalClipboardEnabled = defaults.bool(forKey: Key.universalClipboard)
        collectMode = defaults.string(forKey: Key.collectMode).flatMap(CollectMode.init(rawValue:)) ?? .all
        retention = defaults.string(forKey: Key.retention).flatMap(Retention.init(rawValue:)) ?? .days30
        ignoredBundleIDs = defaults.stringArray(forKey: Key.ignoredBundleIDs) ?? []
        recordPasswords = defaults.bool(forKey: Key.recordPasswords)
        syncEnabled = defaults.bool(forKey: Key.syncEnabled)
        if let stored = defaults.string(forKey: Key.syncDeviceID), !stored.isEmpty {
            syncDeviceID = stored
        } else {
            syncDeviceID = UUID().uuidString.lowercased()
            defaults.set(syncDeviceID, forKey: Key.syncDeviceID)
        }
        shortcuts = Self.loadShortcuts(from: defaults)
    }

    /// Stored shortcuts, with the default for any action that has none (a
    /// first launch, or an action added by a newer version).
    private static func loadShortcuts(from defaults: UserDefaults) -> [ShortcutAction: ShortcutSetting] {
        let stored = defaults.data(forKey: Key.shortcuts)
            .flatMap { try? JSONDecoder().decode([String: ShortcutSetting].self, from: $0) } ?? [:]
        var result: [ShortcutAction: ShortcutSetting] = [:]
        for action in ShortcutAction.allCases {
            result[action] = stored[action.rawValue] ?? .default(for: action)
        }
        return result
    }

    func shortcut(for action: ShortcutAction) -> ShortcutSetting {
        shortcuts[action] ?? .default(for: action)
    }

    func restoreDefaultShortcuts() {
        shortcuts = Dictionary(uniqueKeysWithValues: ShortcutAction.allCases.map { ($0, .default(for: $0)) })
    }

    /// Snapshot of the settings the pasteboard reader needs, safe to hand to
    /// a background queue.
    var captureOptions: CaptureOptions {
        CaptureOptions(
            collectMode: collectMode,
            universalClipboardEnabled: universalClipboardEnabled,
            recordsPasswords: recordPasswords
        )
    }
}
