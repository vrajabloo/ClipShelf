import AppKit
import Carbon.HIToolbox
import Testing
@testable import ClipShelf

@Suite("Keyboard reachability")
@MainActor
struct KeyboardReachabilityTests {
    @Test("Tab visits the search field, both header buttons and the list, in both directions")
    func tabLoop() throws {
        let fixture = try PanelFixture(texts: ["one"])
        let controller = fixture.makePanelController()
        controller.panel.makeFirstResponder(controller.list.tableView)
        #expect(controller.focusStop == .list)

        var visited: [PanelController.FocusStop] = []
        for _ in 0..<4 {
            #expect(controller.handleKeyDown(try keyDown(kVK_Tab, characters: "\t")))
            visited.append(controller.focusStop)
        }
        #expect(visited == [.search, .favorites, .menu, .list])
        #expect(controller.panel.firstResponder === controller.list.tableView)

        visited = []
        for _ in 0..<4 {
            #expect(controller.handleKeyDown(try keyDown(kVK_Tab, characters: "\u{19}", modifiers: .shift)))
            visited.append(controller.focusStop)
        }
        #expect(visited == [.menu, .favorites, .search, .list])
    }

    @Test("⌘F goes straight to the search field from anywhere")
    func commandF() throws {
        let fixture = try PanelFixture(texts: ["one"])
        let controller = fixture.makePanelController()
        controller.panel.makeFirstResponder(controller.header.menuButton)
        #expect(controller.focusStop == .menu)

        #expect(controller.handleKeyDown(try keyDown(kVK_ANSI_F, characters: "f", modifiers: .command)))
        #expect(controller.focusStop == .search)
    }

    @Test("Space and Return press the header button that has focus", arguments: [kVK_Space, kVK_Return])
    func pressFocusedButton(key: Int) throws {
        let fixture = try PanelFixture(texts: ["one"])
        let controller = fixture.makePanelController()
        controller.list.setItems(try fixture.summaries())
        controller.list.selectFirst()
        controller.panel.makeFirstResponder(controller.header.favoritesButton)

        #expect(controller.handleKeyDown(try keyDown(key, characters: key == kVK_Space ? " " : "\r")))
        #expect(controller.isShowingFavorites)
        // Neither a search nor a paste.
        #expect(controller.header.searchText.isEmpty)
        #expect(fixture.scratch.pasteboard.string(forType: .string) == nil)
        #expect(controller.focusStop == .favorites)

        #expect(controller.handleKeyDown(try keyDown(key, characters: key == kVK_Space ? " " : "\r")))
        #expect(!controller.isShowingFavorites)
    }

    @Test("Typing while a button has focus still starts a search")
    func typingFromAButton() throws {
        let fixture = try PanelFixture(texts: ["one"])
        let controller = fixture.makePanelController()
        controller.panel.makeFirstResponder(controller.header.menuButton)

        #expect(!controller.handleKeyDown(try keyDown(kVK_ANSI_A, characters: "a")))
        #expect(controller.focusStop == .search)
    }

    @Test("⌘D adds the selected card to Favorites and removes it again")
    func commandD() async throws {
        let fixture = try PanelFixture(texts: ["one", "two"])
        let controller = fixture.makePanelController()
        var spoken: [String] = []
        controller.announce = { spoken.append($0) }
        controller.list.setItems(try fixture.summaries())
        controller.list.selectFirst()
        let store = fixture.store

        #expect(controller.handleKeyDown(try keyDown(kVK_ANSI_D, characters: "d", modifiers: .command)))
        #expect(await waitUntil { (try? store.count(favoritesOnly: true)) == 1 })
        #expect(try store.summaries(matching: HistoryQuery(favoritesOnly: true)).map(\.preview) == ["two"])
        #expect(spoken == ["Added to Favorites"])

        controller.list.setItems(try fixture.summaries())
        #expect(controller.handleKeyDown(try keyDown(kVK_ANSI_D, characters: "d", modifiers: .command)))
        #expect(await waitUntil { (try? store.count(favoritesOnly: true)) == 0 })
        #expect(spoken == ["Added to Favorites", "Removed from Favorites"])
    }

    @Test("⇧⌘C copies the selected card as plain text")
    func shiftCommandC() throws {
        let fixture = try PanelFixture(texts: [])
        try fixture.store.save(.richText("Styled words"))
        let controller = fixture.makePanelController()
        var spoken: [String] = []
        controller.announce = { spoken.append($0) }
        controller.list.setItems(try fixture.summaries())
        controller.list.selectFirst()

        #expect(controller.handleKeyDown(try keyDown(kVK_ANSI_C, characters: "c", modifiers: [.command, .shift])))
        let pasteboard = fixture.scratch.pasteboard
        #expect(pasteboard.string(forType: .string) == "Styled words")
        #expect(pasteboard.data(forType: .rtf) == nil)
        #expect(spoken == ["Copied as plain text"])
    }

    @Test("The panel's new keys cannot be taken by the Favorites shortcut")
    func reservedKeys() {
        let current = Dictionary(uniqueKeysWithValues: ShortcutAction.allCases.map { ($0, ShortcutSetting.default(for: $0)) })
        let commandD = KeyCombo(keyCode: UInt32(kVK_ANSI_D), modifiers: .command)
        let controlReturn = KeyCombo(keyCode: UInt32(kVK_Return), modifiers: .control)
        #expect(ShortcutRules.problem(with: commandD, for: .switchFavorites, current: current) == .reservedByPanel)
        #expect(ShortcutRules.problem(with: controlReturn, for: .switchFavorites, current: current) == .reservedByPanel)
    }
}

@Suite("VoiceOver")
@MainActor
struct VoiceOverTests {
    private func makeList(_ fixture: PanelFixture) throws -> HistoryListController {
        let list = fixture.makeList()
        // Rows are only created for a table that has a size.
        list.scrollView.frame = NSRect(x: 0, y: 0, width: PanelMetrics.panelWidth, height: 400)
        list.setItems(try fixture.summaries())
        list.scrollView.layoutSubtreeIfNeeded()
        return list
    }

    @Test("The highlighted card is the table's selected row")
    func selectionIsNative() throws {
        let fixture = try PanelFixture(texts: ["one", "two", "three"])
        let list = try makeList(fixture)
        #expect(list.tableView.selectedRow == -1)

        list.selectFirst()
        #expect(list.tableView.selectedRow == 0)
        list.moveSelection(by: 2)
        #expect(list.tableView.selectedRow == 2)
        list.select(id: nil)
        #expect(list.tableView.selectedRow == -1)

        // The row follows the item when the list changes around it.
        list.select(id: list.items[1].id)
        fixture.storeFixture.clock.advance(by: 1)
        try fixture.store.save(.plainText("four"))
        list.setItems(try fixture.summaries())
        #expect(list.selectedItem?.preview == "two")
        #expect(list.tableView.selectedRow == 2)
    }

    @Test("A row selected by VoiceOver becomes the highlighted card")
    func assistiveSelection() throws {
        let fixture = try PanelFixture(texts: ["one", "two", "three"])
        let list = try makeList(fixture)
        list.selectFirst()

        // What the table does when an assistive app sets a row's "selected".
        list.tableView.selectRowIndexes(IndexSet(integer: 2), byExtendingSelection: false)
        #expect(list.selectedItem?.preview == "one")

        // The panel never ends up with no card highlighted.
        list.tableView.deselectAll(nil)
        #expect(list.selectedItem?.preview == "one")
        #expect(list.tableView.selectedRow == 2)
    }

    /// The table as an assistive app sees it: one entry per row, with the
    /// description and the action names of the row's cell.
    private func cells(of table: NSTableView) -> [(role: String, label: String, actions: [String], children: Int)] {
        let reader: AccessibilityReading = AccessibilityReader()
        let rows = reader.children(of: table).filter { reader.string(.role, of: $0) == NSAccessibility.Role.row.rawValue }
        return rows.compactMap { row in
            guard let cell = reader.children(of: row).first else { return nil }
            return (
                role: reader.string(.role, of: cell) ?? "",
                label: reader.string(.description, of: cell) ?? "",
                actions: reader.customActionNames(of: cell),
                children: reader.children(of: cell).filter { !reader.isIgnored($0) }.count
            )
        }
    }

    @Test("VoiceOver finds one cell per card, with a description and the card's actions")
    func cellDescription() throws {
        let fixture = try PanelFixture(texts: [])
        try fixture.store.save(.plainText("Plain words", from: "Notes", bundleID: "com.apple.Notes"))
        fixture.storeFixture.clock.advance(by: 1)
        let favoriteID = try fixture.store.save(.richText("Styled words")).id
        try fixture.store.setFavorite(true, id: favoriteID)
        let list = try makeList(fixture)

        #expect(list.tableView.accessibilityLabel() == "Clipboard history")
        let cells = cells(of: list.tableView)
        try #require(cells.count == 2)

        #expect(cells[0].role == NSAccessibility.Role.cell.rawValue)
        #expect(cells[0].label == "Favorite formatted text: Styled words")
        #expect(cells[0].actions == ["Paste", "Copy", "Copy as Plain Text", "Remove from Favorites", "Delete"])
        // Its star and its button are actions, not separate stops.
        #expect(cells[0].children == 0)

        #expect(cells[1].label == "Text from Notes: Plain words")
        #expect(cells[1].actions == ["Paste", "Copy", "Add to Favorites", "Delete"])
        #expect(cells[1].children == 0)

        let view = try #require(list.tableView.view(atColumn: 0, row: 0, makeIfNecessary: true) as? CardCellView)
        #expect(view.accessibilityHelp()?.contains("Return") == true)
    }

    @Test("The table tells VoiceOver which row is selected")
    func selectedRowIsExposed() throws {
        let fixture = try PanelFixture(texts: ["one", "two", "three"])
        let list = try makeList(fixture)
        list.selectFirst()
        list.moveSelection(by: 1)

        let reader: AccessibilityReading = AccessibilityReader()
        let selected = reader.elements(.selectedRows, of: list.tableView)
        try #require(selected.count == 1)
        let rows = reader.elements(.rows, of: list.tableView)
        #expect(rows.count == 3)
        #expect(rows.firstIndex(of: selected[0]) == 1)
    }

    @Test("VoiceOver's actions reach the panel")
    func cellActions() throws {
        let fixture = try PanelFixture(texts: ["one", "two"])
        let list = try makeList(fixture)
        var performed: [String] = []
        list.onAction = { action, item in performed.append("\(action) \(item.preview)") }

        let cell = try #require(list.tableView.view(atColumn: 0, row: 1, makeIfNecessary: true) as? CardCellView)
        #expect(cell.accessibilityPerformPress())
        let favorite = try #require(cell.accessibilityCustomActions()?.first { $0.name == "Add to Favorites" })
        #expect(favorite.handler?() == true)
        let delete = try #require(cell.accessibilityCustomActions()?.first { $0.name == "Delete" })
        #expect(delete.handler?() == true)

        #expect(performed == ["copy one", "toggleFavorite one", "delete one"])
    }

    @Test("A reused cell describes its new item")
    func cellReuse() throws {
        let fixture = try PanelFixture(texts: ["one", "two"])
        let list = try makeList(fixture)
        let cell = try #require(list.tableView.view(atColumn: 0, row: 0, makeIfNecessary: true) as? CardCellView)
        #expect(cell.accessibilityLabel() == "Text: two")

        try fixture.store.setFavorite(true, id: list.items[0].id)
        list.setItems(try fixture.summaries())
        let updated = try #require(list.tableView.view(atColumn: 0, row: 0, makeIfNecessary: true) as? CardCellView)
        #expect(updated.accessibilityLabel() == "Favorite text: two")
    }

    @Test("The context menu offers every action with the panel's shortcut")
    func contextMenu() throws {
        let fixture = try PanelFixture(texts: ["plain"])
        fixture.storeFixture.clock.advance(by: 1)
        try fixture.store.save(.richText("Styled words"))
        let list = try makeList(fixture)
        var performed: [String] = []
        list.onAction = { action, item in performed.append("\(action) \(item.preview)") }

        let styledMenu = list.makeMenu(for: list.items[0])
        #expect(styledMenu.items.map { $0.isSeparatorItem ? "-" : $0.title } == [
            "Paste", "Copy", "Copy as Plain Text", "-", "Add to Favorites", "-", "Delete",
        ])
        let shortcuts = styledMenu.items.filter { !$0.isSeparatorItem }.map {
            KeyCombo(keyCode: 0, modifiers: $0.keyEquivalentModifierMask).modifierSymbols + $0.keyEquivalent
        }
        #expect(shortcuts == ["\r", "⌘c", "⇧⌘c", "⌘d", "\u{8}"])

        let plainMenu = list.makeMenu(for: list.items[1])
        #expect(!plainMenu.items.map(\.title).contains("Copy as Plain Text"))

        styledMenu.performActionForItem(at: 2)
        plainMenu.performActionForItem(at: plainMenu.indexOfItem(withTitle: "Delete"))
        #expect(performed == ["copyAsPlainText Styled words", "delete plain"])
    }

    @Test("Copying is spoken, since its confirmation is only drawn")
    func copyAnnouncement() throws {
        let fixture = try PanelFixture(texts: ["one"])
        let controller = fixture.makePanelController()
        var spoken: [String] = []
        controller.announce = { spoken.append($0) }
        controller.list.setItems(try fixture.summaries())
        controller.list.selectFirst()

        controller.copySelected()
        #expect(spoken == ["Copied to clipboard"])
        // Plain text has no formatting to leave behind.
        controller.perform(.copyAsPlainText, on: try #require(controller.list.selectedItem))
        #expect(spoken == ["Copied to clipboard", "Copied to clipboard"])
    }

    @Test("From the search field, the card the arrows move to is read out")
    func selectionAnnouncement() throws {
        let fixture = try PanelFixture(texts: ["one", "two", "three"])
        let controller = fixture.makePanelController()
        var spoken: [String] = []
        controller.announce = { spoken.append($0) }
        controller.list.setItems(try fixture.summaries())
        controller.list.selectFirst()

        // With the list focused VoiceOver follows the selected row itself.
        controller.panel.makeFirstResponder(controller.list.tableView)
        #expect(controller.handleKeyDown(try keyDown(kVK_DownArrow)))
        #expect(spoken.isEmpty)

        controller.header.focusSearch(selectAll: false)
        #expect(controller.handleKeyDown(try keyDown(kVK_DownArrow)))
        #expect(spoken == ["Text: one"])
        // At the end of the list nothing moved, so nothing is said.
        #expect(controller.handleKeyDown(try keyDown(kVK_DownArrow)))
        #expect(spoken == ["Text: one"])
        #expect(controller.handleKeyDown(try keyDown(kVK_UpArrow, modifiers: .command)))
        #expect(spoken == ["Text: one", "Text: three"])
    }

    @Test("The header's controls have names")
    func headerLabels() throws {
        let header = HeaderBar()
        #expect(header.searchField.accessibilityLabel() == "Search clipboard history")
        #expect(header.favoritesButton.accessibilityLabel() == "Show Favorites")
        header.isShowingFavorites = true
        #expect(header.favoritesButton.accessibilityLabel() == "Show All Items")
        #expect(header.menuButton.accessibilityLabel() == "Menu")
    }
}

@Suite("Contrast and motion")
@MainActor
struct DisplayAccommodationTests {
    @Test("Increased contrast makes hairlines solid and faint controls visible")
    func cardStyle() {
        let standard = CardStyle.style(increasedContrast: false)
        let strong = CardStyle.style(increasedContrast: true)
        #expect(standard == .standard)
        #expect(strong.borderWidth > standard.borderWidth)
        #expect(strong.borderOpacity >= 0.5)
        #expect(strong.highlightBorderWidth > standard.highlightBorderWidth)
        #expect(strong.faintStarOpacity >= 0.5)
        #expect(strong.lightBackgroundOpacity > standard.lightBackgroundOpacity)
        // The standard look is the one in the design.
        #expect(standard.highlightBorderWidth == 2)
    }

    /// A color as it is drawn in the given appearance.
    private func resolved(_ color: NSColor?, in name: NSAppearance.Name) throws -> NSColor {
        var result: NSColor?
        try #require(NSAppearance(named: name)).performAsCurrentDrawingAppearance {
            result = color?.usingColorSpace(.sRGB)
        }
        return try #require(result)
    }

    @Test("The header star is stronger at increased contrast")
    func headerContrast() throws {
        let header = HeaderBar()
        let normal = try resolved(header.favoritesButton.contentTintColor, in: .aqua).alphaComponent
        header.increasedContrast = true
        let strong = try resolved(header.favoritesButton.contentTintColor, in: .aqua).alphaComponent
        #expect(normal < 0.3)
        #expect(strong >= 0.6)
    }

    @Test("The header's star and gear are dark on light and light on dark")
    func headerGlyphsFollowAppearance() throws {
        let header = HeaderBar()
        for button in [header.favoritesButton, header.menuButton] {
            #expect(try resolved(button.contentTintColor, in: .aqua).redComponent < 0.1)
            #expect(try resolved(button.contentTintColor, in: .darkAqua).redComponent > 0.9)
        }
    }

    @Test("The panel passes the system's display settings on to its parts")
    func displayOptions() throws {
        let fixture = try PanelFixture(texts: ["one"])
        let controller = fixture.makePanelController()
        controller.displayOptions = DisplayOptions(increasedContrast: true, reduceMotion: true)
        #expect(controller.list.displayOptions == DisplayOptions(increasedContrast: true, reduceMotion: true))
        #expect(controller.header.increasedContrast)

        controller.displayOptions = DisplayOptions()
        #expect(controller.list.displayOptions == DisplayOptions())
        #expect(!controller.header.increasedContrast)
    }

    @Test("With Reduce Motion the copy confirmation does not fade")
    func reduceMotion() {
        #expect(CardStyle.feedbackFadeDuration(reduceMotion: true) == 0)
        #expect(CardStyle.feedbackFadeDuration(reduceMotion: false) > 0)
        #expect(CardStyle.feedbackFadeDuration(reduceMotion: false) <= 0.2)
    }
}

/// Reads accessibility attributes the way an assistive app's requests arrive:
/// by attribute name. The table's rows and cells are stand-in objects that
/// only answer this older interface, which is why it is used here.
protocol AccessibilityReading {
    func elements(_ attribute: NSAccessibility.Attribute, of element: NSObject) -> [NSObject]
    func children(of element: NSObject) -> [NSObject]
    func string(_ attribute: NSAccessibility.Attribute, of element: NSObject) -> String?
    func customActionNames(of element: NSObject) -> [String]
    func isIgnored(_ element: NSObject) -> Bool
}

struct AccessibilityReader: AccessibilityReading {
    @available(macOS, deprecated: 10.10)
    func elements(_ attribute: NSAccessibility.Attribute, of element: NSObject) -> [NSObject] {
        (element.accessibilityAttributeValue(attribute) as? [Any] ?? []).compactMap { $0 as? NSObject }
    }

    @available(macOS, deprecated: 10.10)
    func children(of element: NSObject) -> [NSObject] {
        elements(.children, of: element)
    }

    @available(macOS, deprecated: 10.10)
    func string(_ attribute: NSAccessibility.Attribute, of element: NSObject) -> String? {
        element.accessibilityAttributeValue(attribute) as? String
    }

    /// Custom actions are listed as "Name:<name>", followed by details.
    @available(macOS, deprecated: 10.10)
    func customActionNames(of element: NSObject) -> [String] {
        element.accessibilityActionNames().compactMap { action in
            guard action.rawValue.hasPrefix("Name:") else { return nil }
            return action.rawValue.dropFirst(5).split(separator: "\n").first.map(String.init)
        }
    }

    @available(macOS, deprecated: 10.10)
    func isIgnored(_ element: NSObject) -> Bool {
        element.accessibilityIsIgnored()
    }
}
