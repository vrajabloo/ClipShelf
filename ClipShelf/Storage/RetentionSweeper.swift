import Combine
import Foundation

/// Deletes items older than the "Keep history for" setting. Runs at launch,
/// every hour, and whenever the setting changes. Favorites are never removed.
///
/// `start` and `stop` must be called on the main thread.
final class RetentionSweeper {
    static let sweepInterval: TimeInterval = 60 * 60

    private let store: HistoryStore
    private let settings: AppSettings
    private let queue = DispatchQueue(label: AppInfo.bundleIdentifier + ".retention", qos: .utility)
    private var timer: Timer?
    private var settingsObservation: AnyCancellable?

    init(store: HistoryStore, settings: AppSettings) {
        self.store = store
        self.settings = settings
    }

    deinit {
        timer?.invalidate()
    }

    func start() {
        guard timer == nil else { return }

        sweep(retention: settings.retention, includingOrphanedImages: true)

        let timer = Timer(timeInterval: Self.sweepInterval, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.sweep(retention: self.settings.retention)
        }
        timer.tolerance = 60
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer

        // `$retention` publishes the new value before the property is set,
        // so the value is taken from the publisher rather than read back.
        settingsObservation = settings.$retention
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] retention in
                self?.sweep(retention: retention)
            }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        settingsObservation = nil
    }

    private func sweep(retention: Retention, includingOrphanedImages: Bool = false) {
        let store = self.store
        queue.async {
            do {
                if let interval = retention.interval {
                    let removed = try store.purgeExpired(olderThan: Date().addingTimeInterval(-interval))
                    if removed > 0 {
                        Log.storage.info("Removed \(removed) expired items")
                    }
                }
                if includingOrphanedImages {
                    try store.removeSyncDeletions(olderThan: Date().addingTimeInterval(-SyncEngine.tombstoneLifetime))
                    try store.removeOrphanedImages()
                }
            } catch {
                Log.storage.error("Retention sweep failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}
