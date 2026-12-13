import AppKit
import Carbon.HIToolbox
import Testing
@testable import ClipShelf

@Suite("Panel layout")
struct PanelLayoutTests {
    private let screen = NSRect(x: 0, y: 0, width: 1_920, height: 1_055)

    @Test("The panel shrinks to fit a short history and stops at its maximum height", arguments: [
        (0, 150.0), (1, 155.0), (2, 275.0), (5, 633.0), (5_000, 633.0),
    ])
    func height(count: Int, expected: Double) {
        #expect(PanelMetrics.panelHeight(forItemCount: count) == CGFloat(expected))
    }

    @Test("On a short screen the panel is as tall as the screen allows")
    func heightOnShortScreen() {
        #expect(PanelMetrics.panelHeight(forItemCount: 50, availableHeight: 400) == 400)
        // Never smaller than the header plus the empty state.
        #expect(PanelMetrics.panelHeight(forItemCount: 50, availableHeight: 20) == 150)
    }

    @Test("The panel hangs centered under the menu-bar icon")
    func centeredUnderIcon() {
        let anchor = NSRect(x: 1_000, y: 1_055, width: 30, height: 25)
        let frame = PanelController.panelFrame(anchor: anchor, visibleFrame: screen, itemCount: 2)

        #expect(frame.width == 282)
        #expect(frame.height == 275)
        #expect(frame.midX == anchor.midX)
        #expect(frame.maxY == anchor.minY - PanelMetrics.menuBarGap)
    }

    @Test("Near a screen edge the panel stays on screen")
    func keptOnScreen() {
        let right = PanelController.panelFrame(
            anchor: NSRect(x: 1_890, y: 1_055, width: 30, height: 25), visibleFrame: screen, itemCount: 3
        )
        #expect(right.maxX == screen.maxX - PanelMetrics.screenMargin)

        let left = PanelController.panelFrame(
            anchor: NSRect(x: 0, y: 1_055, width: 30, height: 25), visibleFrame: screen, itemCount: 3
        )
        #expect(left.minX == screen.minX + PanelMetrics.screenMargin)
    }

    @Test("Without a visible icon the panel opens at the top right")
    func withoutAnchor() {
        let frame = PanelController.panelFrame(anchor: nil, visibleFrame: screen, itemCount: 1)
        #expect(frame.maxX == screen.maxX - PanelMetrics.screenMargin)
        #expect(frame.maxY == screen.maxY - PanelMetrics.menuBarGap)
    }

    @Test("With the menu bar hidden the panel hangs from the top of the screen")
    func hiddenMenuBar() {
        let fullScreen = NSRect(x: 0, y: 0, width: 1_920, height: 1_080)
        let anchor = NSRect(x: 1_000, y: 1_080, width: 30, height: 25)
        let frame = PanelController.panelFrame(anchor: anchor, visibleFrame: fullScreen, itemCount: 20)
        #expect(frame.maxY == fullScreen.maxY - PanelMetrics.menuBarGap)
        #expect(frame.height == 633)
    }

    @Test("A long list never runs off the bottom of a small screen")
    func smallScreen() {
        let small = NSRect(x: 0, y: 50, width: 1_280, height: 500)
        let frame = PanelController.panelFrame(
            anchor: NSRect(x: 600, y: 550, width: 30, height: 25), visibleFrame: small, itemCount: 100
        )
        #expect(frame.minY >= small.minY + PanelMetrics.screenMargin)
        #expect(frame.maxY == 545)
    }
}

/// A store with a few items plus the objects a list or panel needs.
@MainActor
final class PanelFixture {
    let storeFixture: StoreFixture
    let scratch = ScratchPasteboard()
    let htmlConverter: HTMLPreviewConverter
    let previews: PreviewLoader
    let defaultsName = "ClipShelfTests-" + UUID().uuidString
    var store: HistoryStore { storeFixture.store }

    init(texts: [String], vault: Vault? = nil) throws {
        storeFixture = try StoreFixture(vault: vault)
        for text in texts {
            try storeFixture.store.save(.plainText(text))
            storeFixture.clock.advance(by: 1)
        }
        let htmlConverter = HTMLPreviewConverter(store: storeFixture.store)
        let previews = PreviewLoader(store: storeFixture.store, htmlConverter: htmlConverter)
        htmlConverter.onConverted = { [weak previews] id in previews?.richPreviewDidChange(id: id) }
        self.htmlConverter = htmlConverter
        self.previews = previews
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: defaultsName)
    }

    func summaries() throws -> [ClipSummary] {
        try store.summaries(matching: HistoryQuery())
    }

    func makeList() -> HistoryListController {
        HistoryListController(previews: previews, icons: AppIconProvider())
    }

    func makePanelController(destination: PasteDestination? = nil) -> PanelController {
        let settings = AppSettings(defaults: UserDefaults(suiteName: defaultsName)!)
        return PanelController(
            store: store,
            monitor: PasteboardMonitor(pasteboard: scratch.pasteboard, store: store, settings: settings),
            previews: previews,
            icons: AppIconProvider(),
            pasteService: destination ?? PasteService(),
            pasteboard: scratch.pasteboard
        )
    }
}

@Suite("History list selection")
@MainActor
struct HistoryListControllerTests {
    @Test("Arrow keys move one card at a time and stop at the ends")
    func moveSelection() throws {
        let fixture = try PanelFixture(texts: ["one", "two", "three"])
        let list = fixture.makeList()
        list.setItems(try fixture.summaries())
        #expect(list.items.map(\.preview) == ["three", "two", "one"])

        list.selectFirst()
        #expect(list.selectedItem?.preview == "three")
        list.moveSelection(by: -1)
        #expect(list.selectedItem?.preview == "three")
        list.moveSelection(by: 1)
        #expect(list.selectedItem?.preview == "two")
        list.moveSelection(by: 10)
        #expect(list.selectedItem?.preview == "one")
        list.moveSelection(by: 1)
        #expect(list.selectedItem?.preview == "one")
        list.moveSelection(by: -list.items.count)
        #expect(list.selectedItem?.preview == "three")
        list.selectLast()
        #expect(list.selectedItem?.preview == "one")
    }

    @Test("With nothing selected, Down picks the first card and Up the last")
    func moveWithoutSelection() throws {
        let fixture = try PanelFixture(texts: ["one", "two", "three"])
        let list = fixture.makeList()
        list.setItems(try fixture.summaries())
        #expect(list.selectedItem == nil)

        list.moveSelection(by: 1)
        #expect(list.selectedItem?.preview == "three")
        list.select(id: nil)
        list.moveSelection(by: -1)
        #expect(list.selectedItem?.preview == "one")
    }

    @Test("The selection stays on its item when a new copy arrives")
    func selectionSurvivesInsert() throws {
        let fixture = try PanelFixture(texts: ["one", "two"])
        let list = fixture.makeList()
        list.setItems(try fixture.summaries())
        list.selectLast()
        #expect(list.selectedItem?.preview == "one")

        try fixture.store.save(.plainText("three"))
        list.setItems(try fixture.summaries())
        #expect(list.items.first?.preview == "three")
        #expect(list.selectedItem?.preview == "one")
    }

    @Test("When the selected item is deleted its neighbour is selected")
    func selectionAfterDelete() throws {
        let fixture = try PanelFixture(texts: ["one", "two", "three"])
        let list = fixture.makeList()
        list.setItems(try fixture.summaries())

        // Middle item: the one that takes its row.
        list.select(id: list.items[1].id)
        try fixture.store.delete(id: try #require(list.selectedID))
        list.setItems(try fixture.summaries())
        #expect(list.selectedItem?.preview == "one")

        // Last item: the new last one.
        try fixture.store.delete(id: try #require(list.selectedID))
        list.setItems(try fixture.summaries())
        #expect(list.selectedItem?.preview == "three")

        // Only item: nothing left to select.
        try fixture.store.delete(id: try #require(list.selectedID))
        list.setItems(try fixture.summaries())
        #expect(list.items.isEmpty)
        #expect(list.selectedItem == nil)
    }

    @Test("An empty list ignores navigation")
    func emptyList() throws {
        let fixture = try PanelFixture(texts: [])
        let list = fixture.makeList()
        list.setItems([])
        list.moveSelection(by: 1)
        list.selectLast()
        list.selectFirst()
        #expect(list.selectedItem == nil)
        #expect(list.rowsPerPage >= 1)
    }
}

/// A key-down event, as the panel's key monitor would receive it.
func keyDown(
    _ code: Int,
    characters: String = "",
    modifiers: NSEvent.ModifierFlags = [],
    windowNumber: Int = 0
) throws -> NSEvent {
    try #require(NSEvent.keyEvent(
        with: .keyDown,
        location: .zero,
        modifierFlags: modifiers,
        timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: windowNumber,
        context: nil,
        characters: characters,
        charactersIgnoringModifiers: characters,
        isARepeat: false,
        keyCode: UInt16(code)
    ))
}

@Suite("Panel actions")
@MainActor
struct PanelControllerTests {
    private func key(_ code: Int, characters: String = "", modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try keyDown(code, characters: characters, modifiers: modifiers)
    }

    @Test("Clicking a card copies it with its original formatting")
    func clickCopies() throws {
        let fixture = try PanelFixture(texts: ["plain"])
        try fixture.store.save(.richText("Styled words"))
        let controller = fixture.makePanelController()
        controller.list.setItems(try fixture.summaries())
        let styled = try #require(controller.list.items.first)

        controller.list.onAction?(.copy, styled)

        let pasteboard = fixture.scratch.pasteboard
        #expect(pasteboard.string(forType: .string) == "Styled words")
        let rtf = try #require(pasteboard.data(forType: .rtf))
        #expect(NSAttributedString(rtf: rtf, documentAttributes: nil)?.string == "Styled words")
        #expect(controller.list.selectedItem == styled)
    }

    @Test("Copy as Plain Text leaves the formatting behind")
    func copyAsPlainText() throws {
        let fixture = try PanelFixture(texts: [])
        try fixture.store.save(.richText("Styled words"))
        let controller = fixture.makePanelController()
        controller.list.setItems(try fixture.summaries())

        controller.list.onAction?(.copyAsPlainText, try #require(controller.list.items.first))

        let pasteboard = fixture.scratch.pasteboard
        #expect(pasteboard.string(forType: .string) == "Styled words")
        #expect(pasteboard.data(forType: .rtf) == nil)
    }

    @Test("Keys move the selection, and ⌘C copies the selected card")
    func keyboard() throws {
        let fixture = try PanelFixture(texts: ["one", "two", "three"])
        let controller = fixture.makePanelController()
        controller.list.setItems(try fixture.summaries())
        controller.list.selectFirst()

        #expect(controller.handleKeyDown(try key(kVK_DownArrow)))
        #expect(controller.list.selectedItem?.preview == "two")
        #expect(controller.handleKeyDown(try key(kVK_DownArrow, modifiers: .command)))
        #expect(controller.list.selectedItem?.preview == "one")
        #expect(controller.handleKeyDown(try key(kVK_UpArrow)))
        #expect(controller.list.selectedItem?.preview == "two")
        #expect(controller.handleKeyDown(try key(kVK_Home)))
        #expect(controller.list.selectedItem?.preview == "three")
        #expect(controller.handleKeyDown(try key(kVK_End)))
        #expect(controller.list.selectedItem?.preview == "one")
        // A page is as many whole cards as fit; at least one.
        let page = controller.list.rowsPerPage
        #expect(controller.handleKeyDown(try key(kVK_PageUp)))
        #expect(controller.list.selectedItem == controller.list.items[max(0, 2 - page)])
        #expect(controller.handleKeyDown(try key(kVK_PageDown)))
        #expect(controller.list.selectedItem?.preview == "one")
        #expect(controller.handleKeyDown(try key(kVK_UpArrow, modifiers: .command)))
        #expect(controller.list.selectedItem?.preview == "three")

        #expect(controller.handleKeyDown(try key(kVK_ANSI_C, characters: "c", modifiers: .command)))
        #expect(fixture.scratch.pasteboard.string(forType: .string) == "three")

        // Keys the panel has no use for are left to the system.
        #expect(!controller.handleKeyDown(try key(kVK_ANSI_Q, characters: "q", modifiers: .command)))
        #expect(!controller.handleKeyDown(try key(kVK_Delete, modifiers: .command)))
        #expect(controller.handleKeyDown(try key(kVK_Escape)))
    }

    @Test("Delete removes the selected item from the history")
    func delete() async throws {
        let fixture = try PanelFixture(texts: ["one", "two"])
        let controller = fixture.makePanelController()
        controller.list.setItems(try fixture.summaries())
        controller.list.selectFirst()

        #expect(controller.handleKeyDown(try key(kVK_Delete)))
        let store = fixture.store
        #expect(await waitUntil { (try? store.count()) == 1 })
        #expect(try fixture.summaries().map(\.preview) == ["one"])
    }

    @Test("Paste is offered only while the panel is open with a card selected")
    func canPaste() throws {
        let fixture = try PanelFixture(texts: ["one"])
        let controller = fixture.makePanelController()
        controller.list.setItems(try fixture.summaries())
        controller.list.selectFirst()
        #expect(!controller.isOpen)
        #expect(!controller.canPasteSelected)
    }
}

@Suite("Search and Favorites in the panel")
@MainActor
struct PanelSearchTests {
    @Test("Right switches to Favorites and Left switches back")
    func arrowsSwitchViews() throws {
        let fixture = try PanelFixture(texts: ["one"])
        let controller = fixture.makePanelController()
        #expect(!controller.isShowingFavorites)

        #expect(controller.handleKeyDown(try keyDown(kVK_RightArrow)))
        #expect(controller.isShowingFavorites)
        #expect(controller.header.isShowingFavorites)
        #expect(controller.handleKeyDown(try keyDown(kVK_RightArrow)))
        #expect(controller.isShowingFavorites)
        #expect(controller.handleKeyDown(try keyDown(kVK_LeftArrow)))
        #expect(!controller.isShowingFavorites)
        #expect(!controller.header.isShowingFavorites)

        // With a modifier the arrows are not the panel's.
        #expect(!controller.handleKeyDown(try keyDown(kVK_RightArrow, modifiers: .option)))
        #expect(!controller.isShowingFavorites)
    }

    @Test("The Favorites shortcut can be switched off or changed")
    func configurableFavoritesShortcut() throws {
        let fixture = try PanelFixture(texts: ["one"])
        let controller = fixture.makePanelController()
        var setting = ShortcutSetting(isEnabled: false, combo: .switchFavoritesDefault)
        controller.shortcutProvider = { _ in setting }

        // Switched off: the arrows do nothing here.
        #expect(!controller.handleKeyDown(try keyDown(kVK_RightArrow)))
        #expect(!controller.isShowingFavorites)

        // A custom shortcut toggles; the arrows are no longer involved.
        setting = ShortcutSetting(isEnabled: true, combo: KeyCombo(keyCode: UInt32(kVK_ANSI_B), modifiers: .command))
        #expect(!controller.handleKeyDown(try keyDown(kVK_RightArrow)))
        #expect(controller.handleKeyDown(try keyDown(kVK_ANSI_B, characters: "b", modifiers: .command)))
        #expect(controller.isShowingFavorites)
        #expect(controller.handleKeyDown(try keyDown(kVK_ANSI_B, characters: "b", modifiers: .command)))
        #expect(!controller.isShowingFavorites)

        // It works from the search field too, text or not.
        controller.header.focusSearch(selectAll: false)
        controller.setSearchText("one")
        #expect(controller.handleKeyDown(try keyDown(kVK_ANSI_B, characters: "b", modifiers: .command)))
        #expect(controller.isShowingFavorites)
    }

    @Test("⌘, asks for the preferences")
    func preferencesShortcut() throws {
        let fixture = try PanelFixture(texts: ["one"])
        let controller = fixture.makePanelController()
        var opened = 0
        controller.onOpenPreferences = { opened += 1 }
        #expect(controller.handleKeyDown(try keyDown(kVK_ANSI_Comma, characters: ",", modifiers: .command)))
        #expect(opened == 1)
    }

    @Test("While there is search text, the arrows move the insertion point instead")
    func arrowsEditSearchText() throws {
        let fixture = try PanelFixture(texts: ["one"])
        let controller = fixture.makePanelController()

        // An empty search field does not hold on to the arrows.
        controller.header.focusSearch(selectAll: false)
        #expect(controller.header.isSearchFocused)
        #expect(controller.handleKeyDown(try keyDown(kVK_RightArrow)))
        #expect(controller.isShowingFavorites)
        #expect(controller.handleKeyDown(try keyDown(kVK_LeftArrow)))

        controller.setSearchText("one")
        #expect(!controller.handleKeyDown(try keyDown(kVK_RightArrow)))
        #expect(!controller.handleKeyDown(try keyDown(kVK_LeftArrow)))
        #expect(!controller.isShowingFavorites)

        // From the list they switch views even while a search is active.
        controller.panel.makeFirstResponder(controller.list.tableView)
        #expect(!controller.header.isSearchFocused)
        #expect(controller.handleKeyDown(try keyDown(kVK_RightArrow)))
        #expect(controller.isShowingFavorites)
        #expect(controller.query.search == "one")
    }

    @Test("Typing anywhere moves focus to the search field")
    func typingFocusesSearch() throws {
        let fixture = try PanelFixture(texts: ["one"])
        let controller = fixture.makePanelController()
        controller.panel.makeFirstResponder(controller.list.tableView)
        #expect(!controller.header.isSearchFocused)

        // Not handled: the same key press goes on into the field.
        #expect(!controller.handleKeyDown(try keyDown(kVK_ANSI_A, characters: "a")))
        #expect(controller.header.isSearchFocused)
    }

    @Test("Only keys that type a character start a search")
    func textInput() throws {
        func isText(_ code: Int, _ characters: String, _ modifiers: NSEvent.ModifierFlags = []) throws -> Bool {
            PanelController.isTextInput(try keyDown(code, characters: characters, modifiers: modifiers), modifiers: modifiers)
        }
        #expect(try isText(kVK_ANSI_A, "a"))
        #expect(try isText(kVK_ANSI_A, "A", .shift))
        #expect(try isText(kVK_ANSI_A, "å", .option))
        #expect(try isText(kVK_ANSI_S, "س"))
        #expect(try isText(kVK_Space, " "))
        #expect(try isText(kVK_ANSI_1, "1"))
        #expect(try !isText(kVK_ANSI_A, "a", .command))
        #expect(try !isText(kVK_ANSI_A, "\u{01}", .control))
        #expect(try !isText(kVK_F5, "\u{F708}"))
        #expect(try !isText(kVK_LeftArrow, "\u{F702}"))
        #expect(try !isText(kVK_Return, "\r"))
        #expect(try !isText(kVK_Tab, "\t"))
        #expect(try !isText(kVK_ANSI_E, "", .option))
    }

    @Test("Delete edits the search text and never removes an item from there")
    func deleteInSearchField() async throws {
        let fixture = try PanelFixture(texts: ["one", "two"])
        let controller = fixture.makePanelController()
        controller.list.setItems(try fixture.summaries())
        controller.list.selectFirst()
        controller.header.focusSearch(selectAll: false)

        #expect(!controller.handleKeyDown(try keyDown(kVK_Delete)))
        #expect(!controller.handleKeyDown(try keyDown(kVK_ForwardDelete)))
        try await Task.sleep(nanoseconds: 150_000_000)
        #expect(try fixture.store.count() == 2)
    }

    @Test("Escape clears a search first and closes the panel second")
    func escape() throws {
        let fixture = try PanelFixture(texts: ["one"])
        let controller = fixture.makePanelController()
        controller.setSearchText("on")
        #expect(controller.query.search == "on")

        #expect(controller.handleKeyDown(try keyDown(kVK_Escape)))
        #expect(controller.header.searchText.isEmpty)
        #expect(controller.query.search.isEmpty)
    }

    @Test("Editing shortcuts work in the search field")
    func editShortcuts() throws {
        let fixture = try PanelFixture(texts: ["one"])
        let controller = fixture.makePanelController()
        controller.list.setItems(try fixture.summaries())
        controller.list.selectFirst()
        controller.setSearchText("needle")
        controller.header.focusSearch(selectAll: false)
        #expect(!controller.header.hasSelectedSearchText)

        // With nothing selected in the field, ⌘C copies the selected card.
        #expect(controller.handleKeyDown(try keyDown(kVK_ANSI_C, characters: "c", modifiers: .command)))
        #expect(fixture.scratch.pasteboard.string(forType: .string) == "one")

        #expect(controller.handleKeyDown(try keyDown(kVK_ANSI_A, characters: "a", modifiers: .command)))
        #expect(controller.header.hasSelectedSearchText)
        #expect(controller.handleKeyDown(try keyDown(kVK_ANSI_X, characters: "x", modifiers: .command)))
        #expect(controller.header.searchText.isEmpty)

        // Outside the field these are not the panel's shortcuts.
        controller.panel.makeFirstResponder(controller.list.tableView)
        #expect(!controller.handleKeyDown(try keyDown(kVK_ANSI_A, characters: "a", modifiers: .command)))
    }

    @Test("A card's star adds it to Favorites and removes it again")
    func starTogglesFavorite() async throws {
        let fixture = try PanelFixture(texts: ["one", "two"])
        let controller = fixture.makePanelController()
        controller.list.setItems(try fixture.summaries())
        let store = fixture.store
        let item = try #require(controller.list.items.last)
        #expect(!item.isFavorite)

        controller.list.onAction?(.toggleFavorite, item)
        #expect(await waitUntil { (try? store.count(favoritesOnly: true)) == 1 })
        let starred = try #require(try fixture.store.summaries(matching: HistoryQuery(favoritesOnly: true)).first)
        #expect(starred.id == item.id)

        controller.list.onAction?(.toggleFavorite, starred)
        #expect(await waitUntil { (try? store.count(favoritesOnly: true)) == 0 })
    }

    @Test("An empty list explains why it is empty")
    func emptyStates() {
        #expect(EmptyStateKind.kind(for: HistoryQuery()) == .noHistory)
        #expect(EmptyStateKind.kind(for: HistoryQuery(favoritesOnly: true)) == .noFavorites)
        #expect(EmptyStateKind.kind(for: HistoryQuery(search: "x")) == .noResults)
        #expect(EmptyStateKind.kind(for: HistoryQuery(search: "x", favoritesOnly: true)) == .noResults)
        // A search of only spaces is not a search.
        #expect(EmptyStateKind.kind(for: HistoryQuery(search: "   ")) == .noHistory)
    }
}

@Suite("App menu")
@MainActor
struct AppMenuControllerTests {
    @Test("The menu lists the commands in order")
    func items() {
        let controller = AppMenuController()
        let menu = controller.makeMenu()
        #expect(menu.items.map { $0.isSeparatorItem ? "-" : $0.title } == [
            "Clear History…", "-", "Paste", "Show Clipboard History", "Switch to Favorites", "-",
            "Preferences…", "Quit",
        ])
        // Nothing to paste until the panel says so.
        #expect(menu.item(withTitle: "Paste")?.isEnabled == false)
        // Without shortcuts, none are shown.
        #expect(menu.item(withTitle: "Show Clipboard History")?.keyEquivalent == "")
        #expect(menu.item(withTitle: "Switch to Favorites")?.keyEquivalent == "")
        #expect(menu.item(withTitle: "Preferences…")?.keyEquivalent == ",")
    }

    @Test("Commands show the shortcuts the user chose")
    func shortcuts() {
        let controller = AppMenuController()
        var opened = 0
        controller.onOpenPreferences = { opened += 1 }
        controller.shortcut = { action in
            switch action {
            case .showHistory: return KeyCombo(keyCode: UInt32(kVK_F5), modifiers: [.control, .shift])
            case .switchFavorites: return .switchFavoritesDefault
            }
        }

        let menu = controller.makeMenu()
        let show = menu.item(withTitle: "Show Clipboard History")
        #expect(show?.keyEquivalent == String(UnicodeScalar(NSF5FunctionKey)!))
        #expect(show?.keyEquivalentModifierMask == [.control, .shift])
        #expect(menu.item(withTitle: "Switch to Favorites")?.keyEquivalent == String(UnicodeScalar(NSRightArrowFunctionKey)!))

        if let item = menu.item(withTitle: "Preferences…"), let action = item.action {
            NSApp.sendAction(action, to: item.target, from: item)
        }
        #expect(opened == 1)
    }

    @Test("The Favorites command follows the panel's view")
    func favoritesItem() {
        let controller = AppMenuController()
        var switched = 0
        controller.shortcut = { $0 == .switchFavorites ? .switchFavoritesDefault : nil }
        controller.isShowingFavorites = { true }
        controller.canPaste = { true }
        controller.onSwitchFavorites = { switched += 1 }

        let menu = controller.makeMenu()
        #expect(menu.item(withTitle: "Paste")?.isEnabled == true)
        let item = menu.item(withTitle: "Switch from Favorites")
        #expect(item?.keyEquivalent == String(UnicodeScalar(NSLeftArrowFunctionKey)!))
        if let item, let action = item.action {
            NSApp.sendAction(action, to: item.target, from: item)
        }
        #expect(switched == 1)
    }
}

@Suite("Large history")
@MainActor
struct LargeHistoryTests {
    @Test("Five thousand items load and display quickly")
    func fiveThousandItems() throws {
        let fixture = try PanelFixture(texts: [])
        let line = String(repeating: "The quick brown fox jumps over the lazy dog. ", count: 30)
        for index in 0..<5_000 {
            try fixture.store.save(.plainText("Item \(index)\n\(line)", from: "Notes", bundleID: "com.apple.Notes"))
            fixture.storeFixture.clock.advance(by: 1)
        }

        let clock = ContinuousClock()
        var items: [ClipSummary] = []
        let fetchTime = try clock.measure { items = try fixture.summaries() }
        #expect(items.count == 5_000)
        #expect(items.first?.preview.hasPrefix("Item 4999") == true)

        let list = fixture.makeList()
        list.scrollView.frame = NSRect(x: 0, y: 0, width: PanelMetrics.panelWidth, height: 600)
        let displayTime = clock.measure {
            list.setItems(items)
            list.selectFirst()
            list.scrollView.layoutSubtreeIfNeeded()
        }
        // Only the rows on screen get a view, however long the history is.
        let liveCells = list.tableView.subviews.reduce(0) { $0 + $1.subviews.count }
        #expect(liveCells < 20)

        let jumpTime = clock.measure {
            list.selectLast()
            list.scrollView.layoutSubtreeIfNeeded()
        }
        #expect(list.selectedItem?.preview.hasPrefix("Item 0") == true)

        var hits: [ClipSummary] = []
        let searchTime = try clock.measure {
            hits = try fixture.store.summaries(matching: HistoryQuery(search: "ITEM 4321 lazy"))
        }
        #expect(hits.map(\.preview.first) == ["I"])
        let missTime = try clock.measure {
            hits = try fixture.store.summaries(matching: HistoryQuery(search: "no such words anywhere"))
        }
        #expect(hits.isEmpty)
        #expect(searchTime < .milliseconds(500))
        #expect(missTime < .milliseconds(500))

        print("Large history: fetch \(fetchTime), display \(displayTime), jump to end \(jumpTime), live cells \(liveCells), search \(searchTime), search without results \(missTime)")
        #expect(fetchTime < .milliseconds(500))
        #expect(displayTime < .milliseconds(500))
        #expect(jumpTime < .milliseconds(500))
    }
}

@Suite("Card descriptions")
struct CardDescriptionTests {
    private func summary(of clip: CapturedClip) throws -> ClipSummary {
        let fixture = try StoreFixture()
        try fixture.store.save(clip)
        return try #require(try fixture.store.summaries(matching: HistoryQuery()).first)
    }

    @Test("Text is described by its type, source app and first words")
    func text() throws {
        let item = try summary(of: .plainText("Hello\n  wide   world", from: "Notes", bundleID: "com.apple.Notes"))
        #expect(CardDescription.label(for: item) == "Text from Notes: Hello wide world")
    }

    @Test("Formatted text and images are named as such")
    func otherKinds() throws {
        #expect(CardDescription.label(for: try summary(of: .richText("Styled"))) == "Formatted text: Styled")
        #expect(CardDescription.label(for: try summary(of: .image(width: 64, height: 48))) == "Image, 64 by 48 pixels")
    }

    @Test("Long text is shortened")
    func longText() throws {
        let item = try summary(of: .plainText(String(repeating: "word ", count: 100)))
        let words = CardDescription.firstWords(of: item, limit: 20)
        #expect(words.count == 21)
        #expect(words.hasSuffix("…"))
    }
}
