import Combine
import Foundation

/// Where syncing stands, for the Preferences window.
enum SyncStatus: Equatable {
    case off
    /// iCloud Drive is not set up on this Mac.
    case unavailable
    case syncing
    case upToDate(Date)
    /// Some items another Mac offered have not arrived yet.
    case waiting(Int)
    case failed(String)

    /// Something the user has to look at.
    var isProblem: Bool {
        switch self {
        case .unavailable, .failed: return true
        case .off, .syncing, .upToDate, .waiting: return false
        }
    }

    var message: String? {
        switch self {
        case .off:
            return nil
        case .unavailable:
            return "iCloud Drive is not turned on on this Mac. Turn it on in System Settings, under your name › iCloud."
        case .syncing:
            return "Syncing…"
        case .upToDate(let date):
            return "Up to date at \(date.formatted(date: .omitted, time: .shortened))."
        case .waiting(let count):
            return count == 1
                ? "Waiting for 1 item to arrive from iCloud."
                : "Waiting for \(count) items to arrive from iCloud."
        case .failed(let reason):
            return "Sync is not working: \(reason)"
        }
    }
}

/// Publishes the sync status to the Preferences window.
@MainActor
final class SyncStatusModel: ObservableObject {
    @Published var status: SyncStatus = .off
}

/// Runs the sync engine while "Sync history between my Macs" is on: shortly
/// after every change to the history here, and regularly to pick up what the
/// other Macs did.
@MainActor
final class SyncController {
    /// How often the folder is checked for the other Macs' changes.
    static let pollInterval: TimeInterval = 30
    /// How long after a change here the folder is told. Long enough for a
    /// formatted item's card preview to be ready and travel with it.
    static let pushDelay: TimeInterval = 2

    let statusModel = SyncStatusModel()
    /// Rows that changed through sync, for the list to redraw.
    var onItemsChanged: (([Int64]) -> Void)?
    /// A formatted item arrived without a card preview.
    var onNeedsHTMLPreview: ((_ id: Int64, _ html: Data) -> Void)?

    private let store: HistoryStore
    private let settings: AppSettings
    private let folderLocation: () -> URL?
    private let queue = DispatchQueue(label: AppInfo.bundleIdentifier + ".sync", qos: .utility)

    private var engine: SyncEngine?
    private var timer: Timer?
    private var pendingPush: DispatchWorkItem?
    private var isRunning = false
    private var runAgain = false
    private var settingsObservation: AnyCancellable?

    init(
        store: HistoryStore,
        settings: AppSettings,
        folderLocation: @escaping () -> URL? = { SyncFolder.iCloudDriveLocation() }
    ) {
        self.store = store
        self.settings = settings
        self.folderLocation = folderLocation
    }

    deinit {
        timer?.invalidate()
    }

    /// Starts following the setting. Call once.
    func start() {
        store.onLocalChange = { [weak self] in
            DispatchQueue.main.async { self?.localHistoryDidChange() }
        }
        // `$syncEnabled` publishes the new value before the property is set.
        settingsObservation = settings.$syncEnabled
            .removeDuplicates()
            .sink { [weak self] isEnabled in
                self?.setEnabled(isEnabled)
            }
    }

    func stop() {
        settingsObservation = nil
        setEnabled(false)
    }

    private func setEnabled(_ isEnabled: Bool) {
        timer?.invalidate()
        timer = nil
        pendingPush?.cancel()
        pendingPush = nil
        engine = nil

        guard isEnabled else {
            statusModel.status = .off
            return
        }
        guard let location = folderLocation() else {
            statusModel.status = .unavailable
            Log.sync.notice("Sync is on, but iCloud Drive is not available")
            return
        }
        do {
            var folder = SyncFolder(root: location)
            if store.vault != nil {
                let key = try Vault.load("sync")
                folder = SyncFolder(root: location.appendingPathComponent("Encrypted-" + key.fingerprint), vault: key)
                if UserDefaults.standard.string(forKey: "activeSyncVault") != key.fingerprint {
                    try store.clearAllSyncStamps()
                    UserDefaults.standard.set(key.fingerprint, forKey: "activeSyncVault")
                }
            }
            engine = SyncEngine(store: store, folder: folder, deviceID: settings.syncDeviceID)
        } catch {
            statusModel.status = .failed(error.localizedDescription)
            return
        }

        let timer = Timer(timeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.syncNow() }
        }
        timer.tolerance = Self.pollInterval / 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        syncNow()
    }

    private func localHistoryDidChange() {
        guard engine != nil else { return }
        pendingPush?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in self?.syncNow() }
        }
        pendingPush = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.pushDelay, execute: work)
    }

    /// Runs one pass in the background. A request that arrives during a pass
    /// is served by one more pass after it.
    func syncNow() {
        guard let engine else { return }
        guard !isRunning else {
            runAgain = true
            return
        }
        isRunning = true
        if case .upToDate = statusModel.status {} else {
            statusModel.status = .syncing
        }

        let retention = settings.retention.interval
        queue.async { [weak self] in
            let result = Result { try engine.reconcile(retention: retention) }
            DispatchQueue.main.async {
                self?.passDidFinish(result, engine: engine)
            }
        }
    }

    /// What to tell the user when a pass fails as a whole.
    static func explanation(of error: Error) -> String {
        let error = error as NSError
        let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError
        let isPermission = (error.domain == NSCocoaErrorDomain
            && [NSFileReadNoPermissionError, NSFileWriteNoPermissionError].contains(error.code))
            || [error, underlying].contains { $0?.domain == NSPOSIXErrorDomain && [Int(EPERM), Int(EACCES)].contains($0?.code ?? 0) }
        if isPermission {
            return "\(AppInfo.name) is not allowed to use iCloud Drive. Allow it in System Settings, "
                + "under Privacy & Security › Files and Folders."
        }
        return error.localizedDescription
    }

    private func passDidFinish(_ result: Result<SyncSummary, Error>, engine finished: SyncEngine) {
        isRunning = false
        // Switched off, or to another folder, while the pass was running.
        guard finished === engine else { return }

        switch result {
        case .success(let summary):
            if summary.imported + summary.exported + summary.deletedHere + summary.failed > 0 {
                Log.sync.info("""
                    Sync pass: \(summary.imported) in, \(summary.exported) out, \
                    \(summary.deletedHere) deleted here, \(summary.waiting) waiting, \(summary.failed) failed
                    """)
            }
            if summary.failed > 0 {
                statusModel.status = .failed("\(summary.failed) items could not be read or written.")
            } else if summary.waiting > 0 {
                statusModel.status = .waiting(summary.waiting)
            } else {
                statusModel.status = .upToDate(Date())
            }
            if !summary.changedIDs.isEmpty {
                onItemsChanged?(summary.changedIDs)
            }
            for (id, html) in summary.needingHTMLPreview {
                onNeedsHTMLPreview?(id, html)
            }
        case .failure(let error):
            Log.sync.error("Sync pass failed: \(error.localizedDescription, privacy: .public)")
            statusModel.status = .failed(Self.explanation(of: error))
        }

        if runAgain {
            runAgain = false
            syncNow()
        }
    }
}
