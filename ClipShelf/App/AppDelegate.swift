import AppKit
import Carbon.HIToolbox

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var shortcuts: [GlobalHotKey] = []
    private var resumeTimer: Timer?
    private var expiryTimer: Timer?
    private var paused = false

    private func pause(_ minutes: Int?) {
        resumeTimer?.invalidate()
        paused = minutes != nil
        statusItemController?.indicatePause(paused)
        if let minutes {
            monitor?.stop()
            if minutes > 0 {
                resumeTimer = Timer.scheduledTimer(withTimeInterval: Double(minutes * 60), repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated { self?.pause(nil) }
                }
            }
        } else { monitor?.start() }
    }

    private var settings: AppSettings?
    private var store: HistoryStore?
    private var monitor: PasteboardMonitor?
    private var sweeper: RetentionSweeper?
    private var syncController: SyncController?
    private var htmlConverter: HTMLPreviewConverter?
    private var previews: PreviewLoader?
    private var panelController: PanelController?
    private var menuController: AppMenuController?
    private var statusItemController: StatusItemController?
    private var hotKeys: HotKeyCenter?
    private var preferences: PreferencesWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // As the unit-test host the app stays inert: no monitoring, no
        // database, no menu-bar icon.
        guard !AppInfo.isRunningTests else { return }

        guard !isAnotherInstanceRunning() else {
            Log.app.notice("Another instance is already running; quitting this one")
            NSApp.terminate(nil)
            return
        }

        let settings = AppSettings()
        let store: HistoryStore
        do {
            store = try HistoryStore(directory: try AppPaths.supportDirectory(), vault: try Vault.load("history"))
        } catch {
            Log.app.fault("Could not open the history database: \(error.localizedDescription, privacy: .public)")
            presentFatalError(
                message: "\(AppInfo.name) can’t open its clipboard history.",
                details: error.localizedDescription
            )
            NSApp.terminate(nil)
            return
        }

        let monitor = PasteboardMonitor(store: store, settings: settings)
        let sweeper = RetentionSweeper(store: store, settings: settings)
        let htmlConverter = HTMLPreviewConverter(store: store)
        let previews = PreviewLoader(store: store, htmlConverter: htmlConverter)
        let panelController = PanelController(
            store: store,
            monitor: monitor,
            previews: previews,
            icons: AppIconProvider(),
            pasteService: PasteService()
        )
        let menuController = AppMenuController()
        let statusItemController = StatusItemController()
        let hotKeys = HotKeyCenter(settings: settings)
        let syncController = SyncController(store: store, settings: settings)
        let preferences = PreferencesWindowController(
            settings: settings,
            hotKeys: hotKeys,
            syncStatus: syncController.statusModel
        )

        self.settings = settings
        self.store = store
        self.monitor = monitor
        self.sweeper = sweeper
        self.syncController = syncController
        self.htmlConverter = htmlConverter
        self.previews = previews
        self.panelController = panelController
        self.menuController = menuController
        self.statusItemController = statusItemController
        self.hotKeys = hotKeys
        self.preferences = preferences

        let recognition = DispatchQueue(label: "ClipShelf.OCR", qos: .utility)
        recognition.async {
            let known = (try? store.annotations(.ocr)) ?? [:]
            for image in (try? store.summaries(matching: HistoryQuery(kinds: [.image]))) ?? [] where known[image.id] == nil {
                autoreleasepool { store.indexImage(image.id) }
            }
        }

        // Previews: formatting that exists only as HTML is converted after
        // the copy, and cards are told when a preview changes.
        monitor.onNeedsHTMLPreview = { [weak htmlConverter] id, html in
            htmlConverter?.enqueue(id: id, html: html)
        }
        monitor.onStore = { [weak previews] outcome in
            if case .inserted(let id) = outcome {
                recognition.async { if (try? store.item(id: id)?.kind) == .image { store.indexImage(id) } }
            }
            if case .movedToTop(let id) = outcome {
                previews?.richPreviewDidChange(id: id)
            }
        }
        htmlConverter.onConverted = { [weak previews] id in
            previews?.richPreviewDidChange(id: id)
        }

        // Items that arrive from the user's other Macs.
        syncController.onItemsChanged = { [weak previews] ids in
            recognition.async {
                for id in ids where (try? store.item(id: id)?.kind) == .image { store.indexImage(id) }
            }
            ids.forEach { previews?.richPreviewDidChange(id: $0) }
        }
        syncController.onNeedsHTMLPreview = { [weak htmlConverter] id, html in
            htmlConverter?.enqueue(id: id, html: html)
        }

        // Menu-bar icon, panel and menu.
        statusItemController.onClick = { [weak panelController] in
            panelController?.toggleFromStatusItem()
        }
        statusItemController.menuProvider = { [weak menuController] in
            menuController?.makeMenu() ?? NSMenu()
        }
        panelController.anchorProvider = { [weak statusItemController] in
            statusItemController?.anchorRect
        }
        panelController.menuProvider = { [weak menuController] in
            menuController?.makeMenu() ?? NSMenu()
        }
        panelController.onVisibilityChange = { [weak statusItemController] isOpen in
            statusItemController?.setHighlighted(isOpen)
        }

        menuController.onClearHistory = { [weak self] in
            self?.panelController?.authorize { self?.confirmClearHistory() }
        }
        menuController.onPaste = { [weak panelController] in panelController?.pasteSelected() }
        menuController.onToggleHistory = { [weak panelController] in panelController?.toggle() }
        menuController.canPaste = { [weak panelController] in panelController?.canPasteSelected ?? false }
        menuController.onSwitchFavorites = { [weak panelController] in panelController?.switchFavoritesFromMenu() }
        menuController.isShowingFavorites = { [weak panelController] in
            panelController.map { $0.isOpen && $0.isShowingFavorites } ?? false
        }
        menuController.onOpenPreferences = { [weak self] in self?.openPreferences() }
        menuController.shortcut = { [weak hotKeys, weak settings] action in
            switch action {
            case .showHistory:
                return hotKeys?.activeShowHistoryCombo
            case .switchFavorites:
                guard let setting = settings?.shortcut(for: action), setting.isEnabled else { return nil }
                return setting.combo
            }
        }

        menuController.extras = { [weak self, weak panelController] menu in
            guard let self else { return }
            menu.command(self.paused ? "Resume Recording" : "Private Mode    ⌃⌥⌘P") { [weak self] in
                self?.pause(self?.paused == true ? nil : 0)
            }
            if !self.paused {
                let durations = NSMenu()
                for minutes in [5, 15, 60] {
                    durations.command("For \(minutes) minutes") { [weak self] in self?.pause(minutes) }
                }
                menu.addItem(withTitle: "Pause Recording", action: nil, keyEquivalent: "").submenu = durations
            }
            panelController?.addTools(to: menu)
            menu.command("Sync Key…") { [weak self] in
                self?.panelController?.close()
                self?.panelController?.authorize(force: true) {
                    if let monitor = self?.monitor { SyncPairing.show(enabled: self?.settings?.syncEnabled == true, monitor: monitor) }
                }
            }
            menu.addItem(.separator())
        }
        func register(_ key: Int, _ action: @escaping () -> Void) {
            if let shortcut = GlobalHotKey(combo: KeyCombo(keyCode: UInt32(key), modifiers: [.command,.option,.control]), handler: action) {
                shortcuts.append(shortcut)
            }
        }
        register(kVK_ANSI_P) { [weak self] in self?.pause(self?.paused == true ? nil : 0) }
        register(kVK_ANSI_V) { [weak panelController] in panelController?.pasteNext() }
        register(kVK_ANSI_S) { [weak panelController] in panelController?.showSnippets() }
        let expire = {
            DispatchQueue.global(qos: .utility).async { try? store.expirePasswords() }
        }
        try? store.expirePasswords()
        expiryTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in expire() }

        // Shortcuts.
        panelController.shortcutProvider = { [weak settings] action in
            settings?.shortcut(for: action) ?? .default(for: action)
        }
        panelController.onOpenPreferences = { [weak self] in self?.openPreferences() }
        hotKeys.onShowHistory = { [weak panelController] in
            panelController?.toggle()
        }

        Log.app.info("Show-history shortcut registered: \(hotKeys.activeShowHistoryCombo != nil)")
        Log.app.info("Pasteboard access: \(PasteboardAccess.current().rawValue, privacy: .public)")
        sweeper.start()
        monitor.start()
        syncController.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitor?.stop()
        sweeper?.stop()
        syncController?.stop()
    }

    private func openPreferences() {
        // The window takes focus, which would close the panel anyway.
        panelController?.close()
        preferences?.show()
    }

    /// "Clear History…": asks first, then removes everything but favorites.
    private func confirmClearHistory() {
        guard let store else { return }
        // The alert takes focus, which would close the panel anyway.
        panelController?.close()

        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Clear clipboard history?"
        alert.informativeText = "Everything except your Favorites will be removed. This can’t be undone."
        let clearButton = alert.addButton(withTitle: "Clear History")
        clearButton.hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let removed = try store.clearHistory()
                Log.storage.info("Cleared \(removed) items from history")
            } catch {
                Log.storage.error("Could not clear history: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func isAnotherInstanceRunning() -> Bool {
        let current = NSRunningApplication.current
        return NSRunningApplication
            .runningApplications(withBundleIdentifier: AppInfo.bundleIdentifier)
            .contains { $0 != current && !$0.isTerminated }
    }

    private func presentFatalError(message: String, details: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = message
        alert.informativeText = details
        alert.addButton(withTitle: "Quit")
        alert.runModal()
    }
}
