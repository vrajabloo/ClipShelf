import AppKit

/// Watches the general pasteboard and stores each new copy.
///
/// `NSPasteboard` has no change notification, so the monitor polls
/// `changeCount`, which is a cheap integer read. The contents are read and
/// stored on a background queue so a large copy, or a Universal Clipboard
/// transfer from another device, never stalls the UI.
///
/// `start`, `stop` and `noteOwnWrite` must be called on the main thread.
final class PasteboardMonitor {
    static let pollInterval: TimeInterval = 0.3

    /// Processes that can be frontmost without being where a copy came from:
    /// this app itself, and the login window while the screen is locked (a
    /// script or another device can still change the clipboard then).
    private static let nonSourceBundleIDs: Set<String> = [
        AppInfo.bundleIdentifier,
        "com.apple.loginwindow",
    ]

    /// Called on the main thread after a clip was stored.
    var onStore: ((SaveOutcome) -> Void)?
    /// Called on the main thread when a stored clip has formatting only as
    /// HTML, which needs the main thread to be turned into a card preview.
    var onNeedsHTMLPreview: ((_ id: Int64, _ html: Data) -> Void)?

    private let pasteboard: NSPasteboard
    private let store: HistoryStore
    private let settings: AppSettings
    private let captureQueue = DispatchQueue(label: AppInfo.bundleIdentifier + ".capture", qos: .utility)

    private var timer: Timer?
    private var activity: NSObjectProtocol?
    private var lastChangeCount = 0

    init(pasteboard: NSPasteboard = .general, store: HistoryStore, settings: AppSettings) {
        self.pasteboard = pasteboard
        self.store = store
        self.settings = settings
    }

    deinit {
        timer?.invalidate()
        if let activity {
            ProcessInfo.processInfo.endActivity(activity)
        }
    }

    func start() {
        guard timer == nil else { return }

        // Whatever is on the clipboard at launch was copied before the app
        // was watching, so it is not recorded.
        lastChangeCount = pasteboard.changeCount

        // Without this, App Nap stretches the timer of a windowless app to
        // several seconds and quick successive copies get missed.
        activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep,
            reason: "Watching the clipboard"
        )

        let timer = Timer(timeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            self?.poll()
        }
        timer.tolerance = Self.pollInterval / 5
        // .common keeps the timer firing while a menu is open.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
    }

    /// Tells the monitor that the app itself just wrote to the pasteboard, so
    /// that write is not recorded as a new copy.
    func noteOwnWrite(changeCount: Int) {
        lastChangeCount = changeCount
    }

    func clearSecret(after count: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now()+30) { [weak self] in
            guard let self, self.pasteboard.changeCount == count,
                  self.pasteboard.types?.contains(.concealed) == true else { return }
            self.pasteboard.clearContents()
        }
    }

    private func poll() {
        let changeCount = pasteboard.changeCount
        guard changeCount != lastChangeCount else { return }
        lastChangeCount = changeCount

        let isRemote = pasteboard.types?.contains(.remoteClipboard) ?? false
        var source: SourceApp?
        if !isRemote, let frontmost = NSWorkspace.shared.frontmostApplication {
            if let bundleID = frontmost.bundleIdentifier, settings.ignoredBundleIDs.contains(bundleID) {
                Log.capture.debug("Skipped a copy from an ignored app")
                return
            }
            if !Self.nonSourceBundleIDs.contains(frontmost.bundleIdentifier ?? "") {
                source = SourceApp(bundleID: frontmost.bundleIdentifier, name: frontmost.localizedName)
            }
        }

        let options = settings.captureOptions
        captureQueue.async { [weak self] in
            self?.capture(changeCount: changeCount, options: options, source: source)
        }
    }

    private func capture(changeCount: Int, options: CaptureOptions, source: SourceApp?) {
        let result = PasteboardReader.capture(from: pasteboard, options: options, source: source)

        // If the clipboard changed again while it was being read, the data
        // may be a mix of two copies. Drop it; the next poll picks up the
        // newer content.
        guard pasteboard.changeCount == changeCount else { return }

        switch result {
        case .skipped(let reason):
            Log.capture.debug("Skipped a copy: \(String(describing: reason), privacy: .public)")
        case .captured(let clip):
            do {
                let outcome = try store.save(clip)
                Log.capture.debug("Stored a \(clip.kind.rawValue, privacy: .public) clip of \(clip.byteSize) bytes")
                let htmlToConvert = clip.hasRichText && clip.richPreview == nil ? clip.htmlData : nil
                DispatchQueue.main.async { [weak self] in
                    if clip.kind == .secret { self?.clearSecret(after: changeCount) }
                    self?.onStore?(outcome)
                    if let htmlToConvert {
                        self?.onNeedsHTMLPreview?(outcome.id, htmlToConvert)
                    }
                }
            } catch {
                Log.capture.error("Could not store a clip: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}
