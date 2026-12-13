import AppKit
import SwiftUI

/// The scrolling list of cards.
///
/// The list is an `NSTableView` rather than a SwiftUI lazy stack: it recycles
/// a screenful of row views however long the history is, and it can scroll
/// to any row exactly, which keyboard navigation depends on. Each row hosts a
/// SwiftUI `CardView`.
///
/// The card that is highlighted is also the table's selected row. Nothing is
/// drawn for that, but it is how VoiceOver learns which card the arrow keys
/// moved to, and how a card VoiceOver selects becomes the highlighted one.
@MainActor
final class HistoryListController: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    /// The user asked for an action on a card: by clicking it or one of its
    /// buttons, from its context menu, or through VoiceOver.
    var extendMenu: ((NSMenu, ClipSummary) -> Void)?
    var onMark: ((ClipSummary) -> Void)?
    var marked: [Int64] = [] { didSet { refreshVisibleRows() } }
    var names: [Int64: String] = [:]
    var compact = false { didSet { tableView.reloadData() } }
    var grouped = false
    private var height: CGFloat { compact ? 68 : PanelMetrics.cardSize.height }

    private func day(_ row: Int) -> String? {
        guard grouped, items.indices.contains(row) else { return nil }
        let date = items[row].lastUsedAt
        let calendar = Calendar.current
        if row > 0 && calendar.isDate(date, inSameDayAs: items[row-1].lastUsedAt) { return nil }
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        height + (day(row) == nil ? 0 : 20)
    }

    var onAction: ((CardAction, ClipSummary) -> Void)?

    let scrollView = NSScrollView()
    let tableView = HistoryTableView()

    private(set) var items: [ClipSummary] = []
    private var rowByID: [Int64: Int] = [:]

    private(set) var selectedID: Int64?
    private var hoveredID: Int64?
    private var copiedID: Int64?
    private var copiedResetWork: DispatchWorkItem?
    /// Set while this controller changes the table's selected row itself.
    private var isSyncingSelection = false

    private let previews: PreviewLoader
    private let icons: AppIconProvider

    /// Increase Contrast and Reduce Motion, which the cards adapt to.
    var displayOptions = DisplayOptions() {
        didSet {
            guard displayOptions != oldValue else { return }
            items.forEach { refreshRow(forID: $0.id) }
        }
    }

    private static let cellIdentifier = NSUserInterfaceItemIdentifier("card")
    private static let rowIdentifier = NSUserInterfaceItemIdentifier("row")
    /// How long the "Copied to clipboard" confirmation stays up.
    static let copiedFeedbackDuration: TimeInterval = 1.0

    init(previews: PreviewLoader, icons: AppIconProvider) {
        self.previews = previews
        self.icons = icons
        super.init()
        configureViews()
    }

    private func configureViews() {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("cards"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.style = .plain
        tableView.backgroundColor = .clear
        tableView.rowHeight = PanelMetrics.cardSize.height
        tableView.intercellSpacing = NSSize(width: 0, height: PanelMetrics.cardSpacing)
        tableView.usesAutomaticRowHeights = false
        tableView.selectionHighlightStyle = .none
        tableView.allowsEmptySelection = true
        tableView.allowsMultipleSelection = false
        tableView.gridStyleMask = []
        tableView.focusRingType = .none
        tableView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        tableView.dataSource = self
        tableView.delegate = self
        tableView.onHoverChange = { [weak self] row in
            self?.setHoveredRow(row)
        }
        tableView.menuProvider = { [weak self] row in
            self?.menuForRightClick(onRow: row)
        }
        tableView.setAccessibilityLabel("Clipboard history")

        scrollView.documentView = tableView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: PanelMetrics.listBottomInset, right: 0)
        scrollView.verticalScrollElasticity = .allowed
        scrollView.horizontalScrollElasticity = .none

        // The card under a stationary pointer changes while the list scrolls.
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(clipViewBoundsDidChange(_:)),
            name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )
    }

    @objc private func clipViewBoundsDidChange(_ notification: Notification) {
        tableView.refreshHoverFromPointerLocation()
    }

    // MARK: Data

    /// Replaces the list contents, keeping the selection on the same item
    /// where possible, otherwise on its neighbour.
    func setItems(_ newItems: [ClipSummary]) {
        guard newItems != items else { return }
        lastClick = nil

        let previousRow = selectedID.flatMap { rowByID[$0] }
        items = newItems
        rowByID = Dictionary(uniqueKeysWithValues: newItems.enumerated().map { ($1.id, $0) })

        if let selectedID, rowByID[selectedID] == nil {
            // The selected item is gone (deleted or expired): select whatever
            // took its place.
            if items.isEmpty {
                self.selectedID = nil
            } else {
                self.selectedID = items[min(previousRow ?? 0, items.count - 1)].id
            }
        }
        if let hoveredID, rowByID[hoveredID] == nil { self.hoveredID = nil }
        if let copiedID, rowByID[copiedID] == nil { self.copiedID = nil }

        isSyncingSelection = true
        tableView.reloadData()
        isSyncingSelection = false
        syncTableSelection()
        tableView.refreshHoverFromPointerLocation()
    }

    var selectedItem: ClipSummary? {
        selectedID.flatMap { rowByID[$0] }.map { items[$0] }
    }

    // MARK: Selection

    func select(id: Int64?, scrollToVisible: Bool = true) {
        let old = selectedID
        selectedID = id
        if old != id {
            refreshRow(forID: old)
            refreshRow(forID: id)
        }
        syncTableSelection()
        if scrollToVisible, let id, let row = rowByID[id] {
            scrollRowToVisible(row)
        }
    }

    /// Makes the highlighted card the table's selected row.
    private func syncTableSelection() {
        let row = selectedID.flatMap { rowByID[$0] }
        let wanted = row.map { IndexSet(integer: $0) } ?? IndexSet()
        guard tableView.selectedRowIndexes != wanted else { return }
        isSyncingSelection = true
        tableView.selectRowIndexes(wanted, byExtendingSelection: false)
        isSyncingSelection = false
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isSyncingSelection else { return }
        // Not our doing: VoiceOver or another assistive app selected a row.
        let row = tableView.selectedRow
        guard row >= 0, row < items.count else {
            // The panel always has a highlighted card while it has any.
            syncTableSelection()
            return
        }
        tableView.suspendHoverUntilPointerMoves()
        select(id: items[row].id, scrollToVisible: false)
    }

    func selectFirst() {
        select(id: items.first?.id)
        scrollToTop()
    }

    /// Moves the selection by `delta` rows, stopping at the ends.
    func moveSelection(by delta: Int) {
        guard !items.isEmpty else { return }
        let current = selectedID.flatMap { rowByID[$0] }
        let target: Int
        if let current {
            target = min(max(current + delta, 0), items.count - 1)
        } else {
            target = delta >= 0 ? 0 : items.count - 1
        }
        // The pointer may still rest on a card; while the keyboard drives,
        // only the keyboard's card is highlighted.
        tableView.suspendHoverUntilPointerMoves()
        select(id: items[target].id)
    }

    func selectLast() {
        tableView.suspendHoverUntilPointerMoves()
        select(id: items.last?.id)
    }

    /// Number of whole cards visible at once, for Page Up and Page Down.
    var rowsPerPage: Int {
        max(1, Int(scrollView.contentView.bounds.height / (height + PanelMetrics.cardSpacing)))
    }

    func scrollToTop() {
        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    private func scrollRowToVisible(_ row: Int) {
        // Include the gap above and below so the card is never flush against
        // the header or the bottom edge.
        let rect = tableView.rect(ofRow: row)
        tableView.scrollToVisible(rect)
    }

    // MARK: Hover and feedback

    private func setHoveredRow(_ row: Int?) {
        let id = row.flatMap { $0 >= 0 && $0 < items.count ? items[$0].id : nil }
        guard id != hoveredID else { return }
        let old = hoveredID
        hoveredID = id
        refreshRow(forID: old)
        refreshRow(forID: id)
    }

    /// Shows "Copied to clipboard" on a card for a moment.
    func showCopied(id: Int64) {
        copiedResetWork?.cancel()
        let old = copiedID
        copiedID = id
        refreshRow(forID: old)
        refreshRow(forID: id)

        let work = DispatchWorkItem { [weak self] in
            guard let self, self.copiedID == id else { return }
            self.copiedID = nil
            self.refreshRow(forID: id)
        }
        copiedResetWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.copiedFeedbackDuration, execute: work)
    }

    /// Clears hover and feedback, for when the panel closes.
    func resetTransientState() {
        lastClick = nil
        copiedResetWork?.cancel()
        let ids = [hoveredID, copiedID]
        hoveredID = nil
        copiedID = nil
        ids.forEach(refreshRow(forID:))
    }

    // MARK: Rows

    /// Redraws every card on screen. The cards show how long ago things were
    /// copied, which goes out of date while the panel is closed.
    func refreshVisibleRows() {
        let rows = tableView.rows(in: tableView.visibleRect)
        guard rows.length > 0 else { return }
        for row in rows.location..<min(rows.location + rows.length, items.count) {
            refreshRow(forID: items[row].id)
        }
    }

    /// Redraws one card, if it is on screen.
    func refreshRow(forID id: Int64?) {
        guard let id, let row = rowByID[id],
              let cell = tableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? CardCellView
        else { return }
        configure(cell, for: items[row])
    }

    private func makeCard(for item: ClipSummary) -> CardView {
        let content: CardContent
        if item.kind == .image {
            content = .image(previews.thumbnail(for: item))
        } else if item.kind == .secret {
            content = .secret
        } else if item.kind == .data {
            let flavor = DataFlavor(title: item.preview)
            content = .data(flavor, title: flavor.cardTitle(sourceAppName: item.isRemote ? nil : item.sourceAppName))
        } else if let rich = previews.richText(for: item) {
            content = .richText(rich)
        } else {
            content = .text(previews.plainText(for: item))
        }

        return CardView(
            item: item,
            state: CardState(
                isSelected: item.id == selectedID,
                isHovered: item.id == hoveredID,
                isShowingCopied: item.id == copiedID
            ),
            content: content,
            appIcon: item.isRemote ? nil : icons.icon(forBundleID: item.sourceBundleID),
            caption: caption(for: item),
            compact: compact,
            marked: marked.contains(item.id),
            shortcut: rowByID[item.id].flatMap { $0 < 9 ? $0 + 1 : nil },
            onCopy: { [weak self] in self?.cardClicked(item) },
            onCopyAsPlainText: { [weak self] in self?.onAction?(.copyAsPlainText, item) },
            onToggleFavorite: { [weak self] in self?.onAction?(.toggleFavorite, item) },
            display: displayOptions
        )
    }

    private var fileSizes: [Int64: String] = [:]
    private let sizeQueue = DispatchQueue(label: "ClipShelf.fileSizes", qos: .utility)

    func loadFileSizes(from store: HistoryStore) {
        for file in items where file.kind == .file && fileSizes[file.id] == nil {
            let id = file.id
            fileSizes[id] = "…"
            sizeQueue.async { [weak self] in
                guard let text = try? store.item(id: id)?.text else { return }
                let paths = text.split(separator: "\n")
                let sizes = paths.compactMap { path -> Int? in
                    let url = URL(fileURLWithPath: String(path))
                    guard let info = try? url.resourceValues(forKeys: [.fileSizeKey,.isRegularFileKey]),
                          info.isRegularFile == true else { return nil }
                    return info.fileSize
                }
                let label = sizes.count == paths.count && !paths.isEmpty
                    ? ByteCountFormatter.string(fromByteCount: Int64(sizes.reduce(0,+)), countStyle: .file)
                    : "Size unavailable"
                DispatchQueue.main.async {
                    self?.fileSizes[id] = label
                    self?.refreshRow(forID: id)
                }
            }
        }
    }

    private func caption(for item: ClipSummary) -> String {
        let base = names[item.id] ?? CardCaption.text(for: item)
        guard item.kind == .image || item.kind == .file else { return base }
        let size = ByteCountFormatter.string(fromByteCount: Int64(item.byteSize), countStyle: .file)
        return (item.kind == .file ? (fileSizes[item.id] ?? "…") : size) + " · " + base
    }

    // Keep click state outside the SwiftUI card. Copy feedback and hover
    // updates can replace the hosted view between the two clicks.
    private var lastClick: (id: Int64, time: TimeInterval, point: NSPoint)?

    private func cardClicked(_ item: ClipSummary) {
        let previous = lastClick
        lastClick = nil
        let event = NSApp.currentEvent
        let flags = (event?.modifierFlags ?? NSEvent.modifierFlags).intersection(KeyCombo.relevantModifiers)
        if flags.contains(.command) {
            onMark?(item)
            return
        }
        // A Control-click is a right-click.
        if flags.contains(.control) {
            showMenu(for: item)
            return
        }
        if flags.isEmpty, [.text, .richText, .url].contains(item.kind) {
            let time = event?.timestamp ?? ProcessInfo.processInfo.systemUptime
            let point = event?.locationInWindow ?? tableView.window?.mouseLocationOutsideOfEventStream ?? .zero
            if let previous, previous.id == item.id, time >= previous.time,
               time - previous.time <= max(0.5, NSEvent.doubleClickInterval),
               hypot(point.x - previous.point.x, point.y - previous.point.y) <= 10 {
                onAction?(.paste, item)
                return
            }
            lastClick = (item.id, time, point)
        }
        onAction?(.copy, item)
    }

    private func configure(_ cell: CardCellView, for item: ClipSummary) {
        cell.dayLabel.stringValue = rowByID[item.id].flatMap(day) ?? ""
        cell.dayLabel.isHidden = cell.dayLabel.stringValue.isEmpty
        cell.hostingView.frame.size.height = height
        cell.hostingView.rootView = makeCard(for: item)
        cell.needsLayout = true
        cell.item = item
        cell.onAction = { [weak self] action in self?.onAction?(action, item) }
        cell.onShowMenu = { [weak self] in self?.showMenu(for: item) }
    }

    // MARK: Context menu

    /// The menu of everything that can be done with `item`, with the panel's
    /// shortcut next to each command.
    func makeMenu(for item: ClipSummary) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for action in CardAction.available(for: item) {
            if action == .toggleFavorite || action == .delete {
                menu.addItem(.separator())
            }
            let equivalent = action.keyEquivalent
            let menuItem = CardMenuItem(
                title: action.title(for: item),
                action: #selector(cardMenuItemChosen(_:)),
                keyEquivalent: equivalent.key
            )
            menuItem.keyEquivalentModifierMask = equivalent.modifiers
            menuItem.target = self
            menuItem.cardAction = action
            menuItem.itemID = item.id
            menu.addItem(menuItem)
        }
        extendMenu?(menu, item)
        return menu
    }

    @objc private func cardMenuItemChosen(_ sender: CardMenuItem) {
        // The item as it is now; it may have changed while the menu was open.
        guard let action = sender.cardAction, let row = rowByID[sender.itemID] else { return }
        onAction?(action, items[row])
    }

    private func menuForRightClick(onRow row: Int) -> NSMenu? {
        guard row >= 0, row < items.count else { return nil }
        // The menu acts on the card under the pointer, so highlight that one.
        select(id: items[row].id, scrollToVisible: false)
        return makeMenu(for: items[row])
    }

    /// Opens the context menu on a card, for the keyboard and VoiceOver.
    func showMenu(for item: ClipSummary) {
        guard let row = rowByID[item.id] else { return }
        select(id: item.id)
        let rowRect = tableView.rect(ofRow: row)
        let origin = NSPoint(x: PanelMetrics.cardLeading + 16, y: rowRect.midY)
        makeMenu(for: item).popUp(positioning: nil, at: origin, in: tableView)
    }

    func showMenuForSelectedItem() {
        guard let item = selectedItem else { return }
        showMenu(for: item)
    }

    // MARK: NSTableViewDataSource / NSTableViewDelegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        items.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = items[row]
        if let cell = tableView.makeView(withIdentifier: Self.cellIdentifier, owner: nil) as? CardCellView {
            configure(cell, for: item)
            return cell
        }
        let cell = CardCellView(card: makeCard(for: item))
        cell.identifier = Self.cellIdentifier
        configure(cell, for: item)
        return cell
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        if let rowView = tableView.makeView(withIdentifier: Self.rowIdentifier, owner: nil) as? CardRowView {
            return rowView
        }
        let rowView = CardRowView()
        rowView.identifier = Self.rowIdentifier
        return rowView
    }
}

/// A command in a card's context menu.
final class CardMenuItem: NSMenuItem {
    var cardAction: CardAction?
    var itemID: Int64 = 0
}

/// A table row. The card draws its own highlight, so the row draws nothing
/// for the selection.
final class CardRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {}
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
}

/// A table row's content: one hosted `CardView`, placed at the card's fixed
/// position and size.
///
/// To VoiceOver the cell is the card: one element with a description, and
/// with the card's buttons offered as actions. (The table presents this
/// view's description and actions as the row's cell.)
final class CardCellView: NSTableCellView {
    let hostingView: CardHostingView
    let dayLabel = NSTextField(labelWithString: "")

    override func layout() {
        super.layout()
        let top: CGFloat = dayLabel.isHidden ? 0 : 20
        dayLabel.frame = NSRect(x: PanelMetrics.cardLeading, y: isFlipped ? 0 : bounds.height-20, width: 240, height: 18)
        hostingView.frame.origin.y = isFlipped ? top : 0
    }

    /// The item on the card, for its description.
    var item: ClipSummary?
    var onAction: ((CardAction) -> Void)?
    var onShowMenu: (() -> Void)?

    init(card: CardView) {
        hostingView = CardHostingView(rootView: card)
        super.init(frame: NSRect(origin: .zero, size: PanelMetrics.cardSize))
        // The card has a fixed size; skip the hosting view's own size negotiation.
        hostingView.sizingOptions = []
        hostingView.frame = NSRect(
            x: PanelMetrics.cardLeading,
            y: 0,
            width: PanelMetrics.cardSize.width,
            height: PanelMetrics.cardSize.height
        )
        hostingView.autoresizingMask = []
        dayLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        dayLabel.textColor = .secondaryLabelColor
        addSubview(dayLabel)
        addSubview(hostingView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    // MARK: Accessibility

    override func isAccessibilityElement() -> Bool { true }

    override func accessibilityLabel() -> String? {
        item.map(CardDescription.label(for:))
    }

    override func accessibilityHelp() -> String? {
        CardDescription.help
    }

    // The card's parts are not separate stops.
    override func accessibilityChildren() -> [Any]? { [] }
    override func accessibilityHitTest(_ point: NSPoint) -> Any? { self }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        guard let item else { return nil }
        return CardAction.available(for: item).map { action in
            NSAccessibilityCustomAction(name: action.title(for: item)) { [weak self] in
                guard let self, let onAction = self.onAction else { return false }
                onAction(action)
                return true
            }
        }
    }

    override func accessibilityPerformPress() -> Bool {
        guard let onAction else { return false }
        onAction(.copy)
        return true
    }

    override func accessibilityPerformShowMenu() -> Bool {
        guard let onShowMenu else { return false }
        onShowMenu()
        return true
    }
}

/// Hosts a card. SwiftUI keeps a right-click to itself even when the content
/// has no context menu; the table, which has one, is handed the click.
final class CardHostingView: NSHostingView<CardView> {
    override func rightMouseDown(with event: NSEvent) {
        nextResponder?.rightMouseDown(with: event)
    }
}

/// Table view that reports which row the pointer is over.
///
/// SwiftUI's own hover tracking does not update while content scrolls under a
/// stationary pointer and is unreliable in a panel of an inactive app, so the
/// table tracks the pointer itself.
final class HistoryTableView: NSTableView {
    /// Called with the hovered row, or `nil` when the pointer is over no card.
    var onHoverChange: ((Int?) -> Void)?
    /// The context menu for a right-click on a row.
    var menuProvider: ((Int) -> NSMenu?)?

    private var trackingArea: NSTrackingArea?
    private var isHoverSuspended = false

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        isHoverSuspended = false
        reportHover(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        guard !isHoverSuspended else { return }
        reportHover(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onHoverChange?(nil)
    }

    /// Ignores the pointer until it next moves. Used while the keyboard is
    /// moving the selection.
    func suspendHoverUntilPointerMoves() {
        isHoverSuspended = true
        onHoverChange?(nil)
    }

    /// Re-evaluates the hovered row without a mouse event, after the content
    /// moved under the pointer.
    func refreshHoverFromPointerLocation() {
        guard !isHoverSuspended, let window, window.isVisible else { return }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        guard visibleRect.contains(point) else {
            onHoverChange?(nil)
            return
        }
        reportHover(at: point)
    }

    private func reportHover(at point: NSPoint) {
        let row = self.row(at: point)
        guard row >= 0 else {
            onHoverChange?(nil)
            return
        }
        // Only the card itself counts, not the gutter beside it or the gap
        // between cards.
        let height = (view(atColumn: 0, row: row, makeIfNecessary: false) as? CardCellView)?.hostingView.frame.height ?? PanelMetrics.cardSize.height
        let cardFrame = NSRect(
            x: PanelMetrics.cardLeading,
            y: rect(ofRow: row).maxY - height - intercellSpacing.height / 2,
            width: PanelMetrics.cardSize.width,
            height: height
        )
        onHoverChange?(cardFrame.contains(point) ? row : nil)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let row = self.row(at: convert(event.locationInWindow, from: nil))
        return row >= 0 ? menuProvider?(row) : nil
    }

    // A click reaches the table only in the gaps between cards, where it
    // does nothing; the cards handle their own clicks.
    override func mouseDown(with event: NSEvent) {}

    // The panel routes keys itself; the table must not beep on unhandled ones.
    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) {
        nextResponder?.keyDown(with: event)
    }
}
