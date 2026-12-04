import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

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

    let panel = HistoryPanel()
    let header = HeaderBar()
    let list: HistoryListController

    private let store: HistoryStore
    private let monitor: PasteboardMonitor
    private let pasteService: PasteService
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
        pasteService: PasteService,
        pasteboard: NSPasteboard = .general
    ) {
        self.store = store
        self.monitor = monitor
        self.pasteService = pasteService
        self.pasteboard = pasteboard
        self.list = HistoryListController(previews: previews, icons: icons)
        super.init()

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
        for view in [header, scrollView, emptyHost] as [NSView] {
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

            scrollView.topAnchor.constraint(equalTo: header.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: backdrop.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: backdrop.bottomAnchor),

            emptyHost.topAnchor.constraint(equalTo: header.bottomAnchor),
            emptyHost.leadingAnchor.constraint(equalTo: backdrop.leadingAnchor),
            emptyHost.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor),
            emptyHost.bottomAnchor.constraint(equalTo: backdrop.bottomAnchor),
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

    func show() {
        guard !isOpen else { return }
        isOpen = true

        let frontmost = NSWorkspace.shared.frontmostApplication
        previousApp = frontmost?.bundleIdentifier == AppInfo.bundleIdentifier ? nil : frontmost
        copiedWhileOpen = []

        // Every opening starts from the whole history, with no search.
        query = HistoryQuery()
        header.setSearchText("")
        header.isShowingFavorites = false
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
        if panel.isVisible {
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
            show()
            setShowingFavorites(true)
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
        return Self.panelFrame(
            anchor: anchor.flatMap { screen.frame.intersects($0) ? $0 : nil },
            visibleFrame: screen.visibleFrame,
            itemCount: list.items.count
        )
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
        guard let item = list.selectedItem else { return }
        paste(item)
    }

    private func paste(_ item: ClipSummary) {
        guard writeToPasteboard(item, asPlainText: false) else {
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
                try store.delete(id: item.id)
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
