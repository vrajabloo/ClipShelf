import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI
import LocalAuthentication

/// Owns the history panel: showing and hiding it, placing and sizing it,
/// routing the keyboard, and carrying out what the user does with an item.
@MainActor
final class PanelController: NSObject, NSWindowDelegate {
    /// Screen rectangle of the menu-bar icon, which the panel opens under.
    var anchorProvider: (() -> NSRect?)?
    /// The menu the gear button shows.
    var menuProvider: (() -> NSMenu)?
    /// Called after the panel opened (`true`) or closed (`false`).
    var onVisibilityChange: ((Bool) -> Void)?
    /// The user's setting for a configurable shortcut. Without a provider
    /// the defaults apply.
    var shortcutProvider: ((ShortcutAction) -> ShortcutSetting)?
    /// ⌘, was pressed in the panel.
    var onOpenPreferences: (() -> Void)?
    /// Speaks a message through VoiceOver. Replaced in tests.
    var announce: ((String) -> Void)?
    /// Increase Contrast and Reduce Motion. Follows System Settings.
    var displayOptions = DisplayOptions.system {
        didSet { applyDisplayOptions() }
    }

    private(set) var isOpen = false
    /// What the list is showing: the search text and whether only Favorites.
    private(set) var query = HistoryQuery()

    private let filters = NSSegmentedControl(labels: ["All", "Text", "Images", "Links", "Files"], trackingMode: .selectOne, target: nil, action: nil)
    private let footer = NSTextField(labelWithString: "")
    private let tools = NSButton(title: "Tools", target: nil, action: nil)
    private var queue: [Int64] = []
    private var undoItem: (ClipPayload, [HistoryStore.Field: String])?
    private var authenticating = false
    private var locked: Bool { UserDefaults.standard.bool(forKey: "lockHistory") }
    let panel = HistoryPanel()
    let header = HeaderBar()
    let list: HistoryListController

    private let store: HistoryStore
    private let monitor: PasteboardMonitor
    private let pasteService: PasteDestination
    private let pasteboard: NSPasteboard

    private let emptyHost = NSHostingView(rootView: EmptyStateView())
    /// Set when the query changed: the next results start with the first
    /// card selected.
    private var selectsFirstOnNextResults = false
    /// What changed the query, so VoiceOver can be told what the list now
    /// shows. `nil` when the panel has just opened.
    private var pendingResultsAnnouncement: QueryChange?

    private enum QueryChange {
        case search, favorites, allItems
    }
    /// Set while a deletion is on its way to the list.
    private var announcesDeletionOnNextResults = false

    private var observation: AnyCancellable?
    private var globalMouseMonitor: Any?
    private var localKeyMonitor: Any?
    private var displayOptionsObserver: NSObjectProtocol?
    /// The app that was frontmost when the panel opened: the paste target.
    private var previousApp: NSRunningApplication?
    /// Items copied from the panel. They move to the top of the history when
    /// the panel closes, not while the user is looking at the list.
    private var copiedWhileOpen: [Int64] = []
    /// Uptime at which the panel last closed because it lost focus.
    private var lastFocusLossClose: TimeInterval = 0
    private let writeQueue = DispatchQueue(label: AppInfo.bundleIdentifier + ".panel-writes", qos: .userInitiated)

    init(
        store: HistoryStore,
        monitor: PasteboardMonitor,
        previews: PreviewLoader,
        icons: AppIconProvider,
        pasteService: PasteDestination,
        pasteboard: NSPasteboard = .general
    ) {
        self.store = store
        self.monitor = monitor
        self.pasteService = pasteService
        self.pasteboard = pasteboard
        self.list = HistoryListController(previews: previews, icons: icons)
        super.init()

        list.grouped = true
        list.compact = UserDefaults.standard.bool(forKey: "compactHistory")
        list.onMark = { [weak self] in self?.mark($0) }
        list.extendMenu = { [weak self] in self?.cardTools($0, item: $1) }
        buildContent()
        panel.delegate = self

        header.onMenu = { [weak self] in self?.showMenu() }
        header.onToggleFavorites = { [weak self] in self?.toggleFavorites() }
        header.onSearchChange = { [weak self] text in self?.searchTextDidChange(text) }

        list.onAction = { [weak self] action, item in
            self?.perform(action, on: item)
        }
        previews.onReady = { [weak self] id in
            self?.list.refreshRow(forID: id)
        }

        applyDisplayOptions()
        displayOptionsObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.displayOptions = .system
            }
        }
    }

    deinit {
        if let displayOptionsObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(displayOptionsObserver)
        }
    }

    private func applyDisplayOptions() {
        list.displayOptions = displayOptions
        header.increasedContrast = displayOptions.increasedContrast
        emptyHost.rootView.increasedContrast = displayOptions.increasedContrast
    }

    private func buildContent() {
        let backdrop = panel.backdrop
        let scrollView = list.scrollView
        filters.selectedSegment = 0
        filters.controlSize = .small
        filters.target = self
        filters.action = #selector(filterChanged)
        filters.setAccessibilityLabel("Filter by content")
        footer.font = .systemFont(ofSize: 10.5)
        footer.textColor = .secondaryLabelColor
        footer.lineBreakMode = .byTruncatingTail
        tools.controlSize = .small
        tools.target = self
        tools.action = #selector(openTools)
        for view in [header, scrollView, emptyHost, filters, footer, tools] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            // Under the panel's outline, which is drawn over the content.
            backdrop.addSubview(view, positioned: .below, relativeTo: panel.outline)
        }
        emptyHost.sizingOptions = []

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: backdrop.topAnchor),
            header.leadingAnchor.constraint(equalTo: backdrop.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: PanelMetrics.headerHeight),

            filters.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 3),
            filters.leadingAnchor.constraint(equalTo: backdrop.leadingAnchor, constant: 14),
            filters.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor, constant: -14),
            filters.heightAnchor.constraint(equalToConstant: 24),
            tools.bottomAnchor.constraint(equalTo: backdrop.bottomAnchor, constant: -6),
            tools.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor, constant: -14),
            tools.widthAnchor.constraint(equalToConstant: 56),
            tools.heightAnchor.constraint(equalToConstant: 21),
            footer.leadingAnchor.constraint(equalTo: backdrop.leadingAnchor, constant: 16),
            footer.trailingAnchor.constraint(equalTo: tools.leadingAnchor, constant: -3),
            footer.centerYAnchor.constraint(equalTo: tools.centerYAnchor),
            scrollView.topAnchor.constraint(equalTo: filters.bottomAnchor, constant: 4),
            scrollView.leadingAnchor.constraint(equalTo: backdrop.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: tools.topAnchor, constant: -3),

            emptyHost.topAnchor.constraint(equalTo: scrollView.topAnchor),
            emptyHost.leadingAnchor.constraint(equalTo: backdrop.leadingAnchor),
            emptyHost.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor),
            emptyHost.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor),
        ])
    }

    // MARK: Showing and hiding

    func toggle() {
        isOpen ? close() : show()
    }

    /// Toggle for a click on the menu-bar icon. If that same click already
    /// closed the panel by taking focus away from it, it must not reopen it.
    func toggleFromStatusItem() {
        let sinceFocusLoss = ProcessInfo.processInfo.systemUptime - lastFocusLossClose
        if !isOpen && sinceFocusLoss < 0.3 { return }
        toggle()
    }

    func show() { openHistory() }

    private func openHistory(snippets: Bool = false, favorites: Bool = false) {
        guard !isOpen else { return }
        let target = NSWorkspace.shared.frontmostApplication
        authorize { [weak self] in self?.present(target, snippets: snippets, favorites: favorites) }
    }

    private func present(_ frontmost: NSRunningApplication?, snippets: Bool, favorites: Bool) {
        guard !isOpen else { return }
        isOpen = true

        previousApp = frontmost?.bundleIdentifier == AppInfo.bundleIdentifier ? nil : frontmost
        copiedWhileOpen = []

        // Every opening starts from the whole history, with no search.
        query = HistoryQuery(favoritesOnly: favorites, snippets: snippets)
        filters.selectedSegment = 0
        list.names = (try? store.annotations(.snippet)) ?? [:]
        header.setSearchText("")
        header.isShowingFavorites = favorites
        pendingResultsAnnouncement = nil
        // Delivers the current history synchronously, then live updates for
        // as long as the panel is open.
        observe(immediately: true)
        list.refreshVisibleRows()

        panel.setFrame(panelFrame(), display: true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(list.tableView)
        installEventMonitors()
        onVisibilityChange?(true)
    }

    func close() {
        guard isOpen else { return }
        isOpen = false

        removeEventMonitors()
        panel.orderOut(nil)
        observation = nil
        list.marked = []
        list.resetTransientState()
        header.resetTransientState()
        onVisibilityChange?(false)

        // Now that nobody is looking, move what was used to the top.
        let used = copiedWhileOpen
        copiedWhileOpen = []
        if !used.isEmpty {
            let store = self.store
            writeQueue.async {
                for id in used {
                    try? store.touch(id: id)
                }
            }
        }
    }

    /// (Re)starts the live query behind the list.
    private func observe(immediately: Bool) {
        selectsFirstOnNextResults = true
        observation = store.observeSummaries(matching: query, immediately: immediately) { [weak self] items in
            self?.apply(items)
        }
    }

    private func apply(_ items: [ClipSummary]) {
        list.setItems(items)
        let visible = Set(items.map(\.id))
        list.loadFileSizes(from: store)
        list.marked.removeAll { !visible.contains($0) }
        updateFooter()
        if selectsFirstOnNextResults {
            selectsFirstOnNextResults = false
            list.selectFirst()
        }
        if items.isEmpty {
            emptyHost.rootView = EmptyStateView(
                kind: .kind(for: query),
                increasedContrast: displayOptions.increasedContrast
            )
        }
        emptyHost.isHidden = !items.isEmpty
        list.scrollView.isHidden = items.isEmpty
        if let change = pendingResultsAnnouncement {
            pendingResultsAnnouncement = nil
            say(Self.resultsAnnouncement(for: change, count: items.count, query: query))
        }
        if announcesDeletionOnNextResults {
            // The highlight moved to a neighbour without the row number
            // changing, which VoiceOver would not report.
            announcesDeletionOnNextResults = false
            let next = list.selectedItem.map { ". " + CardDescription.label(for: $0) } ?? ""
            say("Deleted" + next)
        }
        if panel.isVisible && !panel.inLiveResize {
            // Keep the top edge under the menu bar while the height follows
            // the content.
            panel.setFrame(panelFrame(), display: true)
        }
    }

    // MARK: Search and Favorites

    var isShowingFavorites: Bool { query.favoritesOnly }

    /// Switches between the whole history and Favorites.
    func setShowingFavorites(_ showFavorites: Bool) {
        guard showFavorites != query.favoritesOnly else { return }
        query.favoritesOnly = showFavorites
        header.isShowingFavorites = showFavorites
        if isOpen {
            pendingResultsAnnouncement = showFavorites ? .favorites : .allItems
            observe(immediately: true)
        }
    }

    func toggleFavorites() {
        setShowingFavorites(!isShowingFavorites)
    }

    /// The menu's "Switch to Favorites" / "Switch from Favorites". From the
    /// menu-bar icon's menu the panel may still be closed.
    func switchFavoritesFromMenu() {
        if isOpen {
            toggleFavorites()
        } else {
            openHistory(favorites: true)
        }
    }

    /// Replaces the search text, as if it had been typed.
    func setSearchText(_ text: String) {
        header.setSearchText(text)
    }

    private func searchTextDidChange(_ text: String) {
        guard text != query.search else { return }
        // Only a change in the words searched for needs a new query.
        let wordsChanged = TextFolding.searchTokens(text) != TextFolding.searchTokens(query.search)
        query.search = text
        if isOpen && wordsChanged {
            pendingResultsAnnouncement = .search
            observe(immediately: false)
        }
    }

    // MARK: VoiceOver

    /// Speaks `message` if VoiceOver is running. What is on screen already
    /// says the same to someone who can see it.
    private func say(_ message: String) {
        if let announce {
            announce(message)
            return
        }
        NSAccessibility.post(element: panel, notification: .announcementRequested, userInfo: [
            .announcement: message,
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }

    /// What the list shows after the search or the view changed.
    private static func resultsAnnouncement(for change: QueryChange, count: Int, query: HistoryQuery) -> String {
        let isSearching = !TextFolding.searchTokens(query.search).isEmpty
        let items = count == 1 ? "1 item" : "\(count) items"
        switch change {
        case .search where isSearching:
            return count == 0 ? "No results" : (count == 1 ? "1 result" : "\(count) results")
        case .search:
            return query.favoritesOnly ? "Favorites, \(items)" : items
        case .favorites:
            return count == 0 && !isSearching ? "Favorites. No favorites yet" : "Favorites, \(items)"
        case .allItems:
            return "All items, \(items)"
        }
    }

    /// Moves the highlight and, where VoiceOver would not notice by itself,
    /// reads the newly highlighted card. VoiceOver follows the table's
    /// selected row only while the table has keyboard focus.
    private func moveSelection(_ move: () -> Void) {
        let before = list.selectedID
        move()
        guard panel.firstResponder !== list.tableView,
              list.selectedID != before,
              let item = list.selectedItem
        else { return }
        say(CardDescription.label(for: item))
    }

    /// Stars or unstars an item. The list updates through the store's
    /// change observation.
    func setFavorite(_ isFavorite: Bool, for item: ClipSummary) {
        let store = self.store
        writeQueue.async {
            do {
                try store.setFavorite(isFavorite, id: item.id)
            } catch {
                Log.storage.error("Could not change a favorite: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    // MARK: Geometry

    /// Where the panel goes: centered under the menu-bar icon, kept on
    /// screen, as tall as its content up to the maximum.
    private func panelFrame() -> NSRect {
        let anchor = anchorProvider?()
        let screen = anchor.flatMap { anchor in NSScreen.screens.first { $0.frame.intersects(anchor) } }
            ?? NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
            ?? NSScreen.main
        guard let screen else {
            return NSRect(origin: .zero, size: NSSize(width: PanelMetrics.panelWidth, height: PanelMetrics.maxPanelHeight))
        }
        var frame = Self.panelFrame(
            anchor: anchor.flatMap { screen.frame.intersects($0) ? $0 : nil },
            visibleFrame: screen.visibleFrame,
            itemCount: list.items.count
        )
        let top = frame.maxY
        let custom = UserDefaults.standard.double(forKey: "historyHeight")
        frame.size.height = min(top - screen.visibleFrame.minY - 8, custom > 0 ? custom : PanelMetrics.historyHeight(forItemCount: list.items.count, compact: list.compact))
        frame.origin.y = top - frame.height
        return frame
    }

    nonisolated static func panelFrame(anchor: NSRect?, visibleFrame: NSRect, itemCount: Int) -> NSRect {
        let width = PanelMetrics.panelWidth
        let margin = PanelMetrics.screenMargin

        // With the menu bar hidden (full screen) the icon sits above the
        // visible area; the panel then hangs from the top of the screen.
        let top = min(anchor?.minY ?? visibleFrame.maxY, visibleFrame.maxY) - PanelMetrics.menuBarGap
        let height = PanelMetrics.panelHeight(
            forItemCount: itemCount,
            availableHeight: top - visibleFrame.minY - margin
        )

        let preferredX = (anchor?.midX ?? visibleFrame.maxX - margin - width / 2) - width / 2
        let x = min(max(preferredX, visibleFrame.minX + margin), visibleFrame.maxX - margin - width)
        return NSRect(x: x.rounded(), y: (top - height).rounded(), width: width, height: height.rounded())
    }

    // MARK: Events

    private func installEventMonitors() {
        // A click in any other app closes the panel. Clicks in this app's own
        // windows (the panel, the menu-bar icon) are not seen by a global
        // monitor.
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] _ in
            self?.close()
        }
        // Keys are routed here before any view sees them, so navigation works
        // the same whatever has focus inside the panel.
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.panel else { return event }
            return self.handleKeyDown(event) ? nil : event
        }
    }

    private func removeEventMonitors() {
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
        }
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
        }
        globalMouseMonitor = nil
        localKeyMonitor = nil
    }

    func windowDidResignKey(_ notification: Notification) {
        // ⌘Tab, Mission Control, or another window taking focus.
        guard isOpen else { return }
        lastFocusLossClose = ProcessInfo.processInfo.systemUptime
        close()
    }

    /// Routes a key press in the panel. Returns `true` if it was handled,
    /// `false` to let it continue to whatever has focus (in practice, the
    /// search field).
    func handleKeyDown(_ event: NSEvent) -> Bool {
        // An input method that is composing text owns every key.
        if header.isComposingText { return false }

        let modifiers = event.modifierFlags.intersection(KeyCombo.relevantModifiers)
        let isSearching = header.isSearchFocused

        // A header button that has keyboard focus is pressed like any button.
        if let button = panel.firstResponder as? HeaderButton, modifiers.isEmpty,
           [kVK_Space, kVK_Return, kVK_ANSI_KeypadEnter].contains(Int(event.keyCode)) {
            button.performClick(nil)
            return true
        }

        if modifiers == .command, let n = event.charactersIgnoringModifiers?.first?.wholeNumberValue,
           (1...9).contains(n), list.items.indices.contains(n-1) {
            paste(list.items[n-1])
            return true
        }
        if modifiers == .shift && [kVK_Return, kVK_ANSI_KeypadEnter].contains(Int(event.keyCode)) {
            if let item = list.selectedItem { paste(item, plain: [.richText,.text,.url].contains(item.kind)) }
            return true
        }
        if event.keyCode == kVK_Space && !isSearching, let item = list.selectedItem {
            if modifiers == .shift { mark(item); return true }
            if modifiers.isEmpty { preview(item); return true }
        }
        if !isSearching && modifiers == .command {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "z": undoDelete(); return true
            case "e": if let item = list.selectedItem { edit(item) }; return true
            case "j": startQueue(); return true
            default: break
            }
        }

        if let handled = handleFavoritesShortcut(event, isSearching: isSearching) {
            return handled
        }

        switch Int(event.keyCode) {
        case kVK_Escape:
            // First Escape clears a search, the next one closes the panel.
            if header.searchText.isEmpty {
                close()
            } else {
                header.setSearchText("")
            }
            return true
        case kVK_UpArrow where modifiers.isEmpty:
            moveSelection { list.moveSelection(by: -1) }
            return true
        case kVK_DownArrow where modifiers.isEmpty:
            moveSelection { list.moveSelection(by: 1) }
            return true
        case kVK_UpArrow where modifiers == .command, kVK_Home:
            moveSelection { list.moveSelection(by: -list.items.count) }
            return true
        case kVK_DownArrow where modifiers == .command, kVK_End:
            moveSelection { list.selectLast() }
            return true
        case kVK_PageUp:
            moveSelection { list.moveSelection(by: -list.rowsPerPage) }
            return true
        case kVK_PageDown:
            moveSelection { list.moveSelection(by: list.rowsPerPage) }
            return true
        case kVK_Return where modifiers == .control:
            // The system's own key for "show the context menu".
            list.showMenuForSelectedItem()
            return true
        case kVK_Return, kVK_ANSI_KeypadEnter:
            guard modifiers.isEmpty else { return false }
            pasteSelected()
            return true
        case kVK_Delete, kVK_ForwardDelete:
            // In the search field these edit the text.
            guard modifiers.isEmpty, !isSearching else { return false }
            deleteSelected()
            return true
        case kVK_Tab:
            guard modifiers.subtracting(.shift).isEmpty else { return false }
            moveFocus(forward: !modifiers.contains(.shift))
            return true
        default:
            break
        }

        // Compare characters, not key positions, so shortcuts are right on
        // every keyboard layout.
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if modifiers == .command {
            switch key {
            case "v":
                pasteSelected()
                return true
            case "c":
                // Selected search text is copied as text; otherwise the card.
                if isSearching && header.hasSelectedSearchText {
                    return header.performEditCommand(.copy)
                }
                copySelected()
                return true
            case "f":
                header.focusSearch(selectAll: true)
                return true
            case "d":
                if let item = list.selectedItem {
                    perform(.toggleFavorite, on: item)
                }
                return true
            case ",":
                onOpenPreferences?()
                return true
            case "a" where isSearching:
                return header.performEditCommand(.selectAll)
            case "x" where isSearching:
                return header.performEditCommand(.cut)
            case "z" where isSearching:
                return header.performEditCommand(.undo)
            default:
                return false
            }
        }
        if modifiers == [.command, .shift], key == "z", isSearching {
            return header.performEditCommand(.redo)
        }
        if modifiers == [.command, .shift], key == "c" {
            if let item = list.selectedItem {
                perform(.copyAsPlainText, on: item)
            }
            return true
        }

        // Typing anywhere starts a search: move focus to the field and let
        // this same key press continue into it.
        if !isSearching, Self.isTextInput(event, modifiers: modifiers) {
            header.focusSearch(selectAll: false)
        }
        return false
    }

    /// The "Switch to/from Favorites" shortcut, which the user can change or
    /// switch off. Returns `nil` if the key press is not that shortcut.
    private func handleFavoritesShortcut(_ event: NSEvent, isSearching: Bool) -> Bool? {
        let setting = shortcutProvider?(.switchFavorites) ?? .default(for: .switchFavorites)
        guard setting.isEnabled else { return nil }

        let pressed = KeyCombo(event: event)
        // The default is a pair of keys: → goes to Favorites, ← comes back.
        let isDefault = setting.combo == .switchFavoritesDefault
        let goesBack = isDefault && pressed == KeyCombo(keyCode: UInt32(kVK_LeftArrow), modifiers: [])
        guard pressed == setting.combo || goesBack else { return nil }

        // While there is search text to edit, a plain arrow moves the
        // insertion point instead.
        let isPlainArrow = pressed.modifierFlags.isEmpty
            && [kVK_LeftArrow, kVK_RightArrow].contains(Int(pressed.keyCode))
        if isPlainArrow, isSearching, !header.searchText.isEmpty {
            return false
        }

        if isDefault {
            setShowingFavorites(!goesBack)
        } else {
            toggleFavorites()
        }
        return true
    }

    // MARK: Keyboard focus

    /// Where Tab stops, in the order the controls appear.
    enum FocusStop: CaseIterable {
        case search, favorites, menu, list
    }

    var focusStop: FocusStop {
        if header.isSearchFocused { return .search }
        if panel.firstResponder === header.favoritesButton { return .favorites }
        if panel.firstResponder === header.menuButton { return .menu }
        return .list
    }

    /// Tab and Shift-Tab: every control in the panel takes keyboard focus in
    /// turn, whatever the system's "Keyboard navigation" setting, because
    /// the panel has no menu bar to fall back on.
    private func moveFocus(forward: Bool) {
        let stops = FocusStop.allCases
        let index = stops.firstIndex(of: focusStop) ?? 0
        let next = stops[(index + (forward ? 1 : stops.count - 1)) % stops.count]
        switch next {
        case .search: header.focusSearch(selectAll: true)
        case .favorites: panel.makeFirstResponder(header.favoritesButton)
        case .menu: panel.makeFirstResponder(header.menuButton)
        case .list: panel.makeFirstResponder(list.tableView)
        }
    }

    /// Whether a key press types a character (as opposed to a command, an
    /// arrow or a function key).
    static func isTextInput(_ event: NSEvent, modifiers: NSEvent.ModifierFlags) -> Bool {
        guard modifiers.subtracting([.shift, .option]).isEmpty,
              let scalar = event.characters?.unicodeScalars.first
        else { return false }
        // Function and arrow keys arrive as private-use characters.
        if (0xF700...0xF8FF).contains(scalar.value) { return false }
        return !CharacterSet.controlCharacters.contains(scalar)
    }

    // MARK: Actions

    /// Puts an item on the clipboard. Returns `false` if the item is gone.
    @discardableResult
    private func writeToPasteboard(_ item: ClipSummary, asPlainText: Bool) -> Bool {
        do {
            guard let payload = try store.payload(for: item.id) else { return false }
            let changeCount = PasteboardWriter.write(payload, plainTextOnly: asPlainText, to: pasteboard)
            // The app's own write is not a new copy.
            monitor.noteOwnWrite(changeCount: changeCount)
            if item.kind == .secret { monitor.clearSecret(after: changeCount) }
            copiedWhileOpen.removeAll { $0 == item.id }
            copiedWhileOpen.append(item.id)
            return true
        } catch {
            Log.app.error("Could not copy an item back: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// Carries out an action on a card, whichever way it was asked for: a
    /// click, a shortcut, the context menu or VoiceOver.
    func perform(_ action: CardAction, on item: ClipSummary) {
        switch action {
        case .paste:
            paste(item)
        case .copy:
            copy(item, asPlainText: false)
        case .copyAsPlainText:
            copy(item, asPlainText: item.hasRichText)
        case .toggleFavorite:
            setFavorite(!item.isFavorite, for: item)
            say(item.isFavorite ? "Removed from Favorites" : "Added to Favorites")
        case .delete:
            delete(item)
        }
    }

    /// Click on a card: copy it and confirm on the card. The panel stays open.
    private func copy(_ item: ClipSummary, asPlainText: Bool) {
        guard writeToPasteboard(item, asPlainText: asPlainText) else {
            NSSound.beep()
            return
        }
        list.select(id: item.id, scrollToVisible: false)
        list.showCopied(id: item.id)
        say(asPlainText ? "Copied as plain text" : "Copied to clipboard")
    }

    func copySelected() {
        guard let item = list.selectedItem else { return }
        copy(item, asPlainText: false)
    }

    /// Return: copy the selected item, close the panel, paste into the app
    /// the user came from.
    func pasteSelected() {
        if !list.marked.isEmpty { pasteMarked(); return }
        guard let item = list.selectedItem else { return }
        paste(item)
    }

    private func paste(_ item: ClipSummary, plain: Bool = false) {
        guard writeToPasteboard(item, asPlainText: plain) else {
            NSSound.beep()
            return
        }
        let target = previousApp
        close()
        pasteService.paste(into: target)
    }

    var canPasteSelected: Bool {
        isOpen && list.selectedItem != nil
    }

    func deleteSelected() {
        guard let item = list.selectedItem else { return }
        delete(item)
    }

    private func delete(_ item: ClipSummary) {
        announcesDeletionOnNextResults = true
        let store = self.store
        // The list updates through the store's change observation.
        writeQueue.async { [weak self] in
            do {
                let saved = item.kind == .secret ? nil : try store.payload(for: item.id)
                var fields: [HistoryStore.Field: String] = [:]
                if saved != nil {
                    for field in HistoryStore.Field.allCases { fields[field] = try store.annotations(field)[item.id] }
                }
                try store.delete(id: item.id)
                if let saved {
                    let metadata = fields
                    DispatchQueue.main.async {
                        self?.undoItem = (saved, metadata)
                        self?.updateFooter()
                        DispatchQueue.main.asyncAfter(deadline: .now()+15) {
                            if self?.undoItem?.0.item.id == item.id { self?.undoItem = nil; self?.updateFooter() }
                        }
                    }
                }
            } catch {
                Log.storage.error("Could not delete an item: \(error.localizedDescription, privacy: .public)")
                DispatchQueue.main.async {
                    self?.announcesDeletionOnNextResults = false
                }
            }
        }
    }

    private func showMenu() {
        guard let menu = menuProvider?() else { return }
        menu.popUp(positioning: nil, at: header.menuOrigin, in: header)
    }
}

extension PanelController {
    func authorize(force: Bool = false, _ action: @escaping () -> Void) {
        guard locked || force else { action(); return }
        guard !authenticating else { return }
        authenticating = true
        LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Unlock ClipShelf") { [weak self] success, _ in
            DispatchQueue.main.async {
                self?.authenticating = false
                if success { action() }
            }
        }
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        UserDefaults.standard.set(panel.frame.height, forKey: "historyHeight")
    }

    @objc private func filterChanged() {
        let kinds: [[ClipKind]] = [[], [.text, .richText], [.image], [.url], [.file]]
        guard kinds.indices.contains(filters.selectedSegment) else { return }
        query.kinds = kinds[filters.selectedSegment]
        query.collection = nil
        query.snippets = false
        observe(immediately: false)
    }

    private func updateFooter() {
        let scope = query.collection ?? (query.snippets ? "Snippets" : list.items.count == 1 ? "1 item" : "\(list.items.count) items")
        footer.stringValue = !list.marked.isEmpty ? "\(list.marked.count) selected   ↵ Paste   ⌘J Queue"
            : undoItem != nil ? "Deleted    ⌘Z Undo"
            : !queue.isEmpty ? "\(queue.count) queued    ⌃⌥⌘V Next"
            : scope + "   ↵ Paste   Space Preview"
    }

    @objc private func openTools() {
        let menu = NSMenu()
        if let item = list.selectedItem { cardTools(menu, item: item) }
        addTools(to: menu)
        menu.popUp(positioning: nil, at: .zero, in: tools)
    }

    func addTools(to menu: NSMenu) {
        menu.command("Snippets    ⌃⌥⌘S") { [weak self] in self?.showSnippets() }
        if isOpen {
            let groups = NSMenu()
            groups.command("All Collections") { [weak self] in self?.filterChanged() }
            for name in Set((try? store.annotations(.collection))?.values.map { $0 } ?? []).sorted() {
                groups.command(name, checked: query.collection == name) { [weak self] in
                    self?.query.snippets = false
                    self?.query.collection = name
                    self?.observe(immediately: false)
                }
            }
            menu.addItem(withTitle: "Collections", action: nil, keyEquivalent: "").submenu = groups
            if undoItem != nil { menu.command("Undo Delete    ⌘Z") { [weak self] in self?.undoDelete() } }
            if !list.marked.isEmpty {
                menu.command("Paste Selected Together") { [weak self] in self?.pasteMarked() }
                menu.command("Start Paste Queue    ⌘J") { [weak self] in self?.startQueue() }
                menu.command("Clear Selection") { [weak self] in self?.list.marked = []; self?.updateFooter() }
            }
        }
        if !queue.isEmpty {
            menu.command("Paste Next    ⌃⌥⌘V") { [weak self] in self?.pasteNext() }
            menu.command("Cancel Queue") { [weak self] in self?.queue = []; self?.updateFooter() }
        }
        menu.command("Compact View", checked: list.compact) { [weak self] in
            guard let self else { return }
            list.compact.toggle()
            if isOpen { panel.setFrame(panelFrame(), display: true) }
            UserDefaults.standard.set(list.compact, forKey: "compactHistory")
        }
        menu.command("Automatic Panel Height") { [weak self] in
            UserDefaults.standard.removeObject(forKey: "historyHeight")
            if let self, isOpen { panel.setFrame(panelFrame(), display: true) }
        }
        menu.command("Require Touch ID or Mac Password", checked: locked) { [weak self] in
            guard let self else { return }
            close()
            authorize(force: true) {
                UserDefaults.standard.set(!self.locked, forKey: "lockHistory")
            }
        }
    }

    func showSnippets() {
        if !isOpen { openHistory(snippets: true); return }
        filters.selectedSegment = 0
        query = HistoryQuery(snippets: true)
        header.setSearchText("")
        header.isShowingFavorites = false
        observe(immediately: false)
    }

    private func mark(_ item: ClipSummary) {
        guard item.kind != .secret else { NSSound.beep(); return }
        if let index = list.marked.firstIndex(of: item.id) { list.marked.remove(at: index) }
        else { list.marked.append(item.id) }
        updateFooter()
    }

    private func startQueue() {
        guard !list.marked.isEmpty else { NSSound.beep(); return }
        queue = list.marked
        close()
    }

    func pasteNext() {
        guard !queue.isEmpty else { NSSound.beep(); return }
        let target = isOpen ? previousApp : NSWorkspace.shared.frontmostApplication
        let send = { [weak self] in
            guard let self else { return }
            while let id = queue.first {
                queue.removeFirst()
                guard let payload = try? store.payload(for: id), payload.item.kind != .secret else { continue }
                monitor.noteOwnWrite(changeCount: PasteboardWriter.write(payload, to: pasteboard))
                close()
                pasteService.paste(into: target)
                return
            }
            NSSound.beep()
        }
        if isOpen { send() } else { authorize(send) }
    }

    private func pasteMarked() {
        let payloads = list.marked.compactMap { try? store.payload(for: $0) }
        guard payloads.count == list.marked.count, !payloads.isEmpty,
              !payloads.contains(where: { $0.item.kind == .secret }) else { NSSound.beep(); return }
        if payloads.allSatisfy({ [.text,.url,.richText].contains($0.item.kind) }) {
            send(payloads.map { $0.item.text }.joined(separator: "\n"))
            return
        }
        var entries: [NSPasteboardItem] = []
        for value in payloads {
            let groups = Dictionary(grouping: value.representations, by: \.itemIndex)
            for index in Set(groups.keys).union(value.imageData == nil ? [] : [0]).sorted() {
                let entry = NSPasteboardItem()
                for rep in groups[index] ?? [] { entry.setData(rep.data, forType: .init(rep.type)) }
                if index == 0, let image = value.imageData, let type = value.item.imageType {
                    entry.setData(image, forType: .init(type))
                }
                entries.append(entry)
            }
        }
        pasteboard.clearContents()
        guard pasteboard.writeObjects(entries) else { NSSound.beep(); return }
        finishPaste()
    }

    private func send(_ text: String) {
        pasteboard.clearContents()
        guard pasteboard.setString(text, forType: .string) else { NSSound.beep(); return }
        finishPaste()
    }

    private func finishPaste() {
        monitor.noteOwnWrite(changeCount: pasteboard.changeCount)
        close()
        pasteService.paste(into: previousApp)
    }

    private func undoDelete() {
        guard let (payload, fields) = undoItem else { NSSound.beep(); return }
        undoItem = nil
        updateFooter()
        writeQueue.async { [store] in
            do {
                let id = try store.restore(payload)
                for (field, value) in fields { try store.annotate(field, id: id, value: value) }
            } catch { DispatchQueue.main.async { NSAlert(error: error).runModal() } }
        }
    }
}

extension PanelController {
    private func cardTools(_ menu: NSMenu, item: ClipSummary) {
        guard item.kind != .secret else { return }
        menu.addItem(.separator())
        menu.command("Preview    Space") { [weak self] in self?.preview(item) }
        menu.command("Select    ⇧Space", checked: list.marked.contains(item.id)) { [weak self] in self?.mark(item) }
        menu.command("Set Collection…") { [weak self] in self?.assign(.collection, to: item) }
        if [.text,.richText,.url].contains(item.kind) {
            menu.command("Save as Snippet…") { [weak self] in self?.assign(.snippet, to: item) }
            menu.command("Edit Before Paste…    ⌘E") { [weak self] in self?.edit(item) }
            menu.command("Paste Plain Text    ⇧↵") { [weak self] in self?.paste(item, plain: true) }
            let actions = NSMenu()
            func transform(_ name: String, _ block: @escaping (String) throws -> String) {
                actions.command(name) { [weak self] in
                    guard let self, let value = try? store.item(id: item.id) else { return }
                    do { editor(try block(value.text), title: name) }
                    catch { close(); NSApp.activate(ignoringOtherApps: true); NSAlert(error: error).runModal() }
                }
            }
            transform("Validate & Format JSON", SmartActions.json)
            transform("Persian Digits") { SmartActions.digits($0, persian: true) }
            transform("Latin Digits") { SmartActions.digits($0, persian: false) }
            transform("Persian Half-Spaces", SmartActions.spacing)
            if let (color, output) = SmartActions.color(item.preview) {
                transform("Convert to " + output) { _ in output }
                actions.items.last?.image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
                    color.setFill(); NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill(); return true
                }
            }
            if item.kind == .url || SmartActions.cleanURL(item.preview) != nil {
                transform("Remove Tracking Parameters") { SmartActions.cleanURL($0) ?? $0 }
                actions.command("Open Web Link") { [weak self] in
                    guard let self, let text = try? store.item(id: item.id)?.text,
                          SmartActions.cleanURL(text) != nil, let url = URL(string: text) else { NSSound.beep(); return }
                    close()
                    NSWorkspace.shared.open(url)
                }
                actions.command("Create QR Code") { [weak self] in
                    guard let self, let value = try? store.item(id: item.id), let image = SmartActions.qr(value.text) else { NSSound.beep(); return }
                    imageDialog(image, title: "QR Code")
                }
            }
            menu.addItem(withTitle: "Smart Actions", action: nil, keyEquivalent: "").submenu = actions
        }
        if item.kind == .image {
            menu.command("Extract Text…") { [weak self] in self?.extract(item) }
            menu.command("Resize Image…") { [weak self] in self?.imageAction(item, resize: true) }
            menu.command("Paste as JPEG") { [weak self] in self?.imageAction(item, resize: false) }
        }
        menu.addItem(.separator())
    }

    private func ask(_ title: String, initial: String, note: String) -> String? {
        close()
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = note
        let field = NSTextField(string: initial)
        field.frame.size = NSSize(width: 300, height: 24)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "Apply")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func assign(_ field: HistoryStore.Field, to item: ClipSummary) {
        let name = (try? store.annotations(field)[item.id]) ?? ""
        guard let value = ask(field == .snippet ? "Snippet Name" : "Collection Name", initial: name,
            note: "Leave blank to remove. Names are local to this Mac.") else { return }
        do {
            try store.annotate(field, id: item.id, value: value.isEmpty ? nil : value)
            if field == .snippet && !value.isEmpty { try store.setFavorite(true, id: item.id) }
        } catch { NSAlert(error: error).runModal() }
        previousApp?.activate()
    }

    private func edit(_ item: ClipSummary) {
        guard [.text,.richText,.url].contains(item.kind), let value = try? store.item(id: item.id) else { NSSound.beep(); return }
        editor(value.text, title: "Edit Before Paste")
    }

    private func preview(_ item: ClipSummary) {
        guard item.kind != .secret, let payload = try? store.payload(for: item.id) else { NSSound.beep(); return }
        if let data = payload.imageData, let image = NSImage(data: data) {
            imageDialog(image, title: "Image Preview")
        } else {
            editor(payload.item.text.isEmpty ? item.preview : payload.item.text, title: "Preview", readOnly: true)
        }
    }

    private func editor(_ text: String, title: String, readOnly: Bool = false) {
        close()
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        let scroll = NSScrollView(frame: NSRect(x: 0,y: 0,width: 560,height: 340))
        scroll.hasVerticalScroller = true
        let view = NSTextView(frame: scroll.bounds)
        view.textContainerInset = NSSize(width: 10, height: 10)
        view.isVerticallyResizable = true
        view.textContainer?.widthTracksTextView = true
        view.autoresizingMask = .width
        view.isRichText = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isEditable = !readOnly
        view.allowsUndo = true
        view.textStorage?.setAttributedString(SmartActions.highlight(text))
        scroll.documentView = view
        alert.accessoryView = scroll
        alert.window.initialFirstResponder = view
        alert.addButton(withTitle: readOnly ? "Done" : "Paste")
        alert.addButton(withTitle: "Copy")
        if !readOnly { alert.addButton(withTitle: "Cancel") }
        let result = alert.runModal()
        if result == .alertFirstButtonReturn && !readOnly { send(view.string) }
        else {
            if result == .alertSecondButtonReturn {
                pasteboard.clearContents()
                pasteboard.setString(view.string, forType: .string)
                monitor.noteOwnWrite(changeCount: pasteboard.changeCount)
            }
            previousApp?.activate()
        }
    }

    private func imageDialog(_ image: NSImage, title: String) {
        close()
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        let view = NSImageView(frame: NSRect(x: 0,y: 0,width: 520,height: 380))
        view.image = image
        view.imageScaling = .scaleProportionallyUpOrDown
        alert.accessoryView = view
        alert.addButton(withTitle: "Done")
        alert.addButton(withTitle: "Copy PNG")
        if alert.runModal() == .alertSecondButtonReturn, let data = SmartActions.render(image, width: nil, jpeg: false) {
            pasteboard.clearContents()
            pasteboard.setData(data, forType: .png)
            monitor.noteOwnWrite(changeCount: pasteboard.changeCount)
        }
        previousApp?.activate()
    }

    private func imageAction(_ item: ClipSummary, resize: Bool) {
        guard let data = try? store.payload(for: item.id)?.imageData, let image = NSImage(data: data) else { return }
        var width: Int?
        if resize {
            guard let answer = ask("Resize Image", initial: String(item.imageWidth ?? 800), note: "New width in pixels. The aspect ratio is preserved.") else { return }
            guard let n = Int(answer), (1...16384).contains(n) else { NSSound.beep(); return }
            width = n
        }
        guard let output = SmartActions.render(image, width: width, jpeg: !resize) else { NSSound.beep(); return }
        pasteboard.clearContents()
        pasteboard.setData(output, forType: resize ? .png : .init("public.jpeg"))
        finishPaste()
    }

    private func extract(_ item: ClipSummary) {
        footer.stringValue = "Recognizing text…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self, store] in
            store.indexImage(item.id)
            let text = try? store.annotations(.ocr)[item.id]
            DispatchQueue.main.async {
                guard let self, self.isOpen, self.list.items.contains(where: { $0.id == item.id }) else { return }
                guard let text, !text.isEmpty else { self.footer.stringValue = "No text recognized"; return }
                self.editor(text, title: "Recognized Text")
            }
        }
    }
}
