import AppKit
import Testing
@testable import ClipShelf

enum SnapshotOutput {
    /// The folder to write pictures to, when snapshots were asked for.
    static var directory: URL? {
        ProcessInfo.processInfo.environment["CLIPSHELF_SNAPSHOT_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    /// Pixels per point of the pictures, when `CLIPSHELF_SNAPSHOT_SCALE`
    /// asks for one; otherwise the display's own. Pictures for the README
    /// are made at 2, whatever display the tests run on.
    static var scale: CGFloat? {
        ProcessInfo.processInfo.environment["CLIPSHELF_SNAPSHOT_SCALE"]
            .flatMap(Double.init)
            .flatMap { (1...3).contains($0) ? CGFloat($0) : nil }
    }
}

/// Opens the real panel with sample content: renders it into PNG files, for
/// checking its look by eye, and sends it real key events. Off by default,
/// because the panel appears on screen for a few seconds. To run it:
///
///     TEST_RUNNER_CLIPSHELF_SNAPSHOT_DIR=/some/folder xcodebuild … test
///
/// The pictures show the panel's content without the blurred backdrop, which
/// only the window server can draw.
@Suite("Panel on screen", .enabled(if: SnapshotOutput.directory != nil), .serialized)
@MainActor
struct SnapshotTests {
    @Test("Sample history in light and dark, with hover, selection and copy feedback")
    func sampleHistory() async throws {
        let directory = try #require(SnapshotOutput.directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let fixture = try PanelFixture(texts: [])
        for clip in try Self.sampleClips() {
            let outcome = try fixture.store.save(clip)
            if clip.hasRichText, clip.richPreview == nil, let html = clip.htmlData {
                fixture.htmlConverter.enqueue(id: outcome.id, html: html)
            }
            fixture.storeFixture.clock.advance(by: 1)
        }

        // Two favorites: a text and an image.
        for item in try fixture.summaries() where item.sourceAppName == "Notes" || item.sourceAppName == "Preview" {
            try fixture.store.setFavorite(true, id: item.id)
        }

        let controller = fixture.makePanelController()
        controller.show()
        defer { controller.close() }
        let list = controller.list

        // Previews and thumbnails load in the background.
        try await Task.sleep(nanoseconds: 1_500_000_000)
        try Self.write(controller.panel, named: "1-light-top", to: directory)

        // Pointer over the formatted card: "Copy as Plain Text" appears.
        let formattedRow = try #require(list.items.firstIndex { $0.kind == .richText })
        list.tableView.onHoverChange?(formattedRow)
        try Self.write(controller.panel, named: "2-light-hover-formatted", to: directory)
        list.tableView.onHoverChange?(nil)

        // A click's confirmation.
        list.showCopied(id: list.items[1].id)
        // The confirmation fades in.
        try await Task.sleep(nanoseconds: 300_000_000)
        try Self.write(controller.panel, named: "3-light-copied", to: directory)
        list.resetTransientState()

        // Further down the list.
        list.moveSelection(by: 6)
        try await Task.sleep(nanoseconds: 800_000_000)
        try Self.write(controller.panel, named: "4-light-middle", to: directory)
        list.selectLast()
        try await Task.sleep(nanoseconds: 800_000_000)
        try Self.write(controller.panel, named: "5-light-bottom", to: directory)

        controller.panel.appearance = NSAppearance(named: .darkAqua)
        list.selectFirst()
        try await Task.sleep(nanoseconds: 500_000_000)
        try Self.write(controller.panel, named: "6-dark-top", to: directory)
        list.selectLast()
        try await Task.sleep(nanoseconds: 800_000_000)
        try Self.write(controller.panel, named: "7-dark-bottom", to: directory)
        controller.panel.appearance = nil

        // Favorites: only the starred items, and a panel that fits them.
        controller.setShowingFavorites(true)
        #expect(list.items.count == 2)
        #expect(controller.panel.frame.height == PanelMetrics.historyHeight(forItemCount: 2))
        try await Task.sleep(nanoseconds: 500_000_000)
        try Self.write(controller.panel, named: "10-favorites", to: directory)
        controller.setShowingFavorites(false)

        #expect(controller.isOpen)
        #expect(list.items.count == 12)
        // Search: by words in the text, and by the name of the source app.
        controller.header.focusSearch(selectAll: false)
        controller.setSearchText("xcode")
        #expect(await waitUntil { list.items.count == 2 && list.items.allSatisfy { $0.sourceAppName == "Xcode" } })
        try await Task.sleep(nanoseconds: 500_000_000)
        try Self.write(controller.panel, named: "11-search-by-app", to: directory)

        controller.setSearchText("فارسی")
        #expect(await waitUntil { list.items.count == 1 })
        try await Task.sleep(nanoseconds: 300_000_000)
        try Self.write(controller.panel, named: "12-search-persian", to: directory)

        controller.setSearchText("nothing like this")
        #expect(await waitUntil { list.items.isEmpty })
        try Self.write(controller.panel, named: "13-search-no-results", to: directory)
    }

    @Test("A short history shrinks the panel; an empty one says so")
    func shortAndEmpty() async throws {
        let directory = try #require(SnapshotOutput.directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let fixture = try PanelFixture(texts: ["A single short note", "npm run build && npm test"])
        let controller = fixture.makePanelController()
        controller.show()
        defer { controller.close() }

        try await Task.sleep(nanoseconds: 400_000_000)
        #expect(controller.panel.frame.height == PanelMetrics.historyHeight(forItemCount: 2))
        try Self.write(controller.panel, named: "8-two-items", to: directory)

        let store = fixture.store
        try store.clearHistory()
        #expect(await waitUntil { controller.list.items.isEmpty })
        #expect(controller.panel.frame.height == PanelMetrics.historyHeight(forItemCount: 0))
        try Self.write(controller.panel, named: "9-empty", to: directory)
    }

    @Test("Copies that are neither text, files nor pictures get a card of their own")
    func otherData() async throws {
        let directory = try #require(SnapshotOutput.directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        func data(_ type: String, from app: String, bytes: Int) -> CapturedClip {
            let representations = [CapturedRepresentation(itemIndex: 0, type: type, data: Data(count: bytes))]
            return CapturedClip(
                kind: .data,
                text: "",
                representations: representations,
                image: nil,
                hasRichText: false,
                isRemote: false,
                source: SourceApp(bundleID: nil, name: app),
                byteSize: bytes,
                contentHash: ContentHash.data(representations),
                label: DataFlavor.flavor(ofTypes: [type]).title
            )
        }

        let fixture = try PanelFixture(texts: ["Ordinary text, for comparison"])
        for clip in [
            data("com.adobe.pdf", from: "Preview", bytes: 184_320),
            data("public.vcard", from: "Contacts", bytes: 2_150),
            data("com.example.drawing.shape", from: "Keynote", bytes: 48_000),
        ] {
            fixture.storeFixture.clock.advance(by: 1)
            try fixture.store.save(clip)
        }

        let controller = fixture.makePanelController()
        controller.show()
        defer { controller.close() }
        try await Task.sleep(nanoseconds: 400_000_000)

        let items = controller.list.items
        #expect(items.map(\.kind) == [.data, .data, .data, .text])
        #expect(CardDescription.label(for: items[0]) == "App data from Keynote")
        try Self.write(controller.panel, named: "21-other-data", to: directory)

        controller.panel.appearance = NSAppearance(named: .darkAqua)
        try await Task.sleep(nanoseconds: 300_000_000)
        try Self.write(controller.panel, named: "22-other-data-dark", to: directory)
    }

    @Test("A kept password has a card that says what it is and nothing of what it says")
    func password() async throws {
        let directory = try #require(SnapshotOutput.directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let secret = ScratchPasteboard()
        secret.pasteboard.setString("correct horse battery staple", forType: .string)
        secret.pasteboard.setString("", forType: .concealed)
        let clip = try #require(PasteboardReader.capture(
            from: secret.pasteboard,
            options: CaptureOptions(recordsPasswords: true),
            source: SourceApp(bundleID: "com.apple.Passwords", name: "Passwords")
        ).clip)

        let fixture = try PanelFixture(texts: ["Ordinary text, for comparison"])
        fixture.storeFixture.clock.advance(by: 1)
        try fixture.store.save(clip)

        let controller = fixture.makePanelController()
        controller.show()
        defer { controller.close() }
        try await Task.sleep(nanoseconds: 400_000_000)

        let items = controller.list.items
        #expect(items.map(\.kind) == [.secret, .text])
        #expect(CardDescription.label(for: items[0]) == "Password from Passwords")
        try Self.write(controller.panel, named: "24-password", to: directory)
    }

    @Test("Keys sent to the open panel move the selection, and Escape closes it")
    func keysThroughTheEventQueue() async throws {
        let fixture = try PanelFixture(texts: ["one", "two", "three"])
        let controller = fixture.makePanelController()
        var visibility: [Bool] = []
        controller.onVisibilityChange = { visibility.append($0) }
        controller.show()
        defer { controller.close() }

        #expect(controller.isOpen)
        #expect(controller.panel.isVisible)
        #expect(controller.list.selectedItem?.preview == "three")
        #expect(controller.canPasteSelected)

        func post(keyCode: Int) throws {
            NSApp.postEvent(try #require(NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: controller.panel.windowNumber,
                context: nil,
                characters: "",
                charactersIgnoringModifiers: "",
                isARepeat: false,
                keyCode: UInt16(keyCode)
            )), atStart: false)
        }

        try post(keyCode: 125) // Down
        #expect(await waitUntil { controller.list.selectedItem?.preview == "two" })
        try post(keyCode: 126) // Up
        #expect(await waitUntil { controller.list.selectedItem?.preview == "three" })
        try post(keyCode: 53) // Escape
        #expect(await waitUntil { !controller.isOpen })
        #expect(!controller.panel.isVisible)
        #expect(visibility == [true, false])
    }

    @Test("Typing searches, Escape clears the search, and the arrows switch to Favorites")
    func searchAndFavoritesThroughTheEventQueue() async throws {
        let fixture = try PanelFixture(texts: ["alpha one", "beta two", "alpha three"])
        let beta = try #require(try fixture.summaries().first { $0.preview == "beta two" })
        try fixture.store.setFavorite(true, id: beta.id)

        let controller = fixture.makePanelController()
        controller.show()
        defer { controller.close() }
        let list = controller.list
        #expect(list.items.count == 3)
        #expect(!controller.header.isSearchFocused)

        func post(_ code: Int, _ characters: String = "") throws {
            NSApp.postEvent(
                try keyDown(code, characters: characters, windowNumber: controller.panel.windowNumber),
                atStart: false
            )
        }

        // Typing with the list focused lands in the search field.
        try post(0, "a")
        try post(37, "l")
        #expect(await waitUntil { controller.header.searchText == "al" })
        #expect(controller.header.isSearchFocused)
        #expect(await waitUntil { list.items.map(\.preview) == ["alpha three", "alpha one"] })
        #expect(list.selectedItem?.preview == "alpha three")
        #expect(controller.panel.frame.height == PanelMetrics.historyHeight(forItemCount: 2))

        // Down still moves through the results while the field has focus.
        try post(125)
        #expect(await waitUntil { list.selectedItem?.preview == "alpha one" })

        // Backspace edits the text; it does not delete the selected item.
        try post(51, "\u{7F}")
        #expect(await waitUntil { controller.header.searchText == "a" })
        #expect(await waitUntil { list.items.count == 3 })

        // Escape clears the search and leaves the panel open.
        try post(53, "\u{1B}")
        #expect(await waitUntil { controller.header.searchText.isEmpty })
        #expect(controller.isOpen)

        // With no search text, Right goes to Favorites and Left comes back.
        try post(124, "\u{F703}")
        #expect(await waitUntil { controller.isShowingFavorites })
        #expect(list.items.map(\.preview) == ["beta two"])
        #expect(controller.panel.frame.height == PanelMetrics.historyHeight(forItemCount: 1))
        try post(123, "\u{F702}")
        #expect(await waitUntil { !controller.isShowingFavorites })
        #expect(list.items.count == 3)

        // Unstarring in Favorites takes the card out of that view.
        try post(124, "\u{F703}")
        #expect(await waitUntil { list.items.count == 1 })
        list.onAction?(.toggleFavorite, try #require(list.items.first))
        #expect(await waitUntil { list.items.isEmpty })

        // The next opening starts from the whole history again.
        try post(53, "\u{1B}")
        #expect(await waitUntil { !controller.isOpen })
        controller.show()
        #expect(!controller.isShowingFavorites)
        #expect(list.items.count == 3)
        #expect(try fixture.store.count() == 3)
    }

    @Test("Increased contrast, and keyboard focus on a header button")
    func contrastAndFocus() async throws {
        let directory = try #require(SnapshotOutput.directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let fixture = try PanelFixture(texts: [])
        try fixture.store.save(.plainText("A plain note with enough words to fill a line or two of the card.", from: "Notes", bundleID: "com.apple.Notes"))
        fixture.storeFixture.clock.advance(by: 1)
        let favorite = try fixture.store.save(.plainText("https://example.com/a/favorite/link", from: "Safari", bundleID: "com.apple.Safari")).id
        try fixture.store.setFavorite(true, id: favorite)
        fixture.storeFixture.clock.advance(by: 1)
        try fixture.store.save(.richText("Formatted words on their own background"))

        let controller = fixture.makePanelController()
        controller.displayOptions = DisplayOptions()
        controller.show()
        defer { controller.close() }
        try await Task.sleep(nanoseconds: 500_000_000)
        try Self.write(controller.panel, named: "17-standard-contrast", to: directory)

        controller.displayOptions = DisplayOptions(increasedContrast: true, reduceMotion: true)
        try await Task.sleep(nanoseconds: 300_000_000)
        try Self.write(controller.panel, named: "18-increased-contrast", to: directory)
        controller.panel.appearance = NSAppearance(named: .darkAqua)
        try await Task.sleep(nanoseconds: 300_000_000)
        try Self.write(controller.panel, named: "19-increased-contrast-dark", to: directory)
        controller.panel.appearance = nil
        controller.displayOptions = DisplayOptions()

        // Tab, Tab from the list: the search field, then the star button.
        func post(_ code: Int, _ characters: String = "") throws {
            NSApp.postEvent(
                try keyDown(code, characters: characters, windowNumber: controller.panel.windowNumber),
                atStart: false
            )
        }
        try post(48, "\t")
        #expect(await waitUntil { controller.focusStop == .search })
        try post(48, "\t")
        #expect(await waitUntil { controller.focusStop == .favorites })
        #expect(controller.panel.firstResponder === controller.header.favoritesButton)
        try await Task.sleep(nanoseconds: 300_000_000)
        try Self.write(controller.panel, named: "20-focus-on-star", to: directory)

        // Space presses it.
        try post(49, " ")
        #expect(await waitUntil { controller.isShowingFavorites })
        #expect(await waitUntil { controller.list.items.count == 1 })
        #expect(controller.header.searchText.isEmpty)
    }

    @Test("A right-click and Control-Return open the card's menu")
    func contextMenu() async throws {
        let fixture = try PanelFixture(texts: ["one", "two", "three"])
        let controller = fixture.makePanelController()
        controller.show()
        defer { controller.close() }
        let list = controller.list
        #expect(list.selectedItem?.preview == "three")
        try await Task.sleep(nanoseconds: 300_000_000)

        // What the list hands to the system for a right-click.
        var provided: [[String]] = []
        let provider = list.tableView.menuProvider
        list.tableView.menuProvider = { row in
            let menu = provider?(row)
            if let menu {
                provided.append(menu.items.filter { !$0.isSeparatorItem }.map(\.title))
            }
            return menu
        }

        // A menu that opens is noted and dismissed at once.
        var opened: [[String]] = []
        let observer = NotificationCenter.default.addObserver(
            forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil
        ) { notification in
            guard let menu = notification.object as? NSMenu else { return }
            MainActor.assumeIsolated {
                opened.append(menu.items.filter { !$0.isSeparatorItem }.map(\.title))
            }
            let timer = Timer(timeInterval: 0.15, repeats: false) { _ in menu.cancelTrackingWithoutAnimation() }
            RunLoop.main.add(timer, forMode: .common)
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        // Right-click in the middle of the second card.
        let rowRect = list.tableView.rect(ofRow: 1)
        let location = list.tableView.convert(NSPoint(x: rowRect.midX, y: rowRect.midY), to: nil)
        NSApp.postEvent(try #require(NSEvent.mouseEvent(
            with: .rightMouseDown,
            location: location,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: controller.panel.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        )), atStart: false)
        // (For a context menu the system tracks a stand-in for the menu it
        // was given, so the two are checked separately.)
        #expect(await waitUntil { opened.count == 1 })
        let commands = ["Paste", "Copy", "Add to Favorites", "Delete", "Preview    Space",
                        "Select    ⇧Space", "Set Collection…", "Save as Snippet…",
                        "Edit Before Paste…    ⌘E", "Paste Plain Text    ⇧↵", "Smart Actions"]
        #expect(provided == [commands])
        // The menu belongs to the card that was clicked, which is highlighted.
        #expect(list.selectedItem?.preview == "two")
        #expect(controller.isOpen)

        // Control-Return opens it for the selected card.
        try await Task.sleep(nanoseconds: 300_000_000)
        NSApp.postEvent(
            try keyDown(36, characters: "\r", modifiers: .control, windowNumber: controller.panel.windowNumber),
            atStart: false
        )
        #expect(await waitUntil { opened.count == 2 })
        #expect(opened.last == commands)
        #expect(controller.isOpen)
        // Nothing was pasted or copied by the key press.
        #expect(fixture.scratch.pasteboard.string(forType: .string) == nil)
    }

    @Test("VoiceOver is told what changed when the list changes")
    func announcements() async throws {
        let fixture = try PanelFixture(texts: ["alpha one", "alpha two", "beta"])
        let controller = fixture.makePanelController()
        var spoken: [String] = []
        controller.announce = { spoken.append($0) }
        controller.show()
        defer { controller.close() }
        let list = controller.list
        // Opening speaks nothing extra: VoiceOver reads the window itself.
        #expect(spoken.isEmpty)

        controller.setSearchText("alpha")
        #expect(await waitUntil { spoken.last == "2 results" })
        controller.setSearchText("alpha t")
        #expect(await waitUntil { spoken.last == "1 result" })
        controller.setSearchText("zzz")
        #expect(await waitUntil { spoken.last == "No results" })
        controller.setSearchText("")
        #expect(await waitUntil { spoken.last == "3 items" })

        controller.perform(.toggleFavorite, on: try #require(list.items.first))
        #expect(spoken.last == "Added to Favorites")
        #expect(await waitUntil { list.items.first?.isFavorite == true })

        controller.setShowingFavorites(true)
        #expect(await waitUntil { spoken.last == "Favorites, 1 item" })
        controller.setShowingFavorites(false)
        #expect(await waitUntil { spoken.last == "All items, 3 items" })

        // After a deletion the newly highlighted card is read.
        #expect(list.selectedItem?.preview == "beta")
        controller.deleteSelected()
        #expect(await waitUntil { spoken.last == "Deleted. Text: alpha two" })
        #expect(list.items.count == 2)
    }

    @Test("The preferences window, as installed and while recording a shortcut")
    func preferences() async throws {
        let directory = try #require(SnapshotOutput.directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let fixture = SettingsFixture()
        let syncStatus = SyncStatusModel()
        let controller = PreferencesWindowController(
            settings: fixture.settings, hotKeys: nil, loginItem: FakeLoginItem(state: .enabled),
            syncStatus: syncStatus
        )
        let window = controller.window
        defer { window.close() }
        window.orderFrontRegardless()
        try await Task.sleep(nanoseconds: 400_000_000)
        #expect(window.frame.width == PreferencesView.width)
        try Self.write(window, named: "14-preferences", to: directory)
        let plainHeight = window.frame.height

        controller.model.addIgnoredApps(at: [
            URL(fileURLWithPath: "/System/Applications/Calculator.app"),
            URL(fileURLWithPath: "/System/Applications/TextEdit.app"),
        ])
        fixture.settings.retention = .year1
        controller.model.setEnabled(false, for: .switchFavorites)
        controller.model.startRecording(for: .showHistory)
        controller.model.record(KeyCombo(keyCode: 9, modifiers: []), for: .showHistory)
        try await Task.sleep(nanoseconds: 400_000_000)
        // The explanation makes the window taller.
        #expect(window.frame.height > plainHeight)
        try Self.write(window, named: "15-preferences-recording", to: directory)
        controller.model.stopRecording()

        window.appearance = NSAppearance(named: .darkAqua)
        try await Task.sleep(nanoseconds: 300_000_000)
        try Self.write(window, named: "16-preferences-dark", to: directory)

        // With sync on, its status shows under the switch.
        window.appearance = NSAppearance(named: .aqua)
        let heightWithoutSync = window.frame.height
        fixture.settings.syncEnabled = true
        syncStatus.status = .upToDate(Date(timeIntervalSince1970: 1_800_000_000))
        try await Task.sleep(nanoseconds: 400_000_000)
        #expect(window.frame.height > heightWithoutSync)
        #expect(window.frame.width == PreferencesView.width)
        try Self.write(window, named: "23-preferences-sync", to: directory)
    }

    // MARK: Sample content

    private static func sampleClips() throws -> [CapturedClip] {
        func text(_ string: String, app: String?, bundleID: String?, remote: Bool = false) -> CapturedClip {
            var clip = CapturedClip.plainText(string, from: app, bundleID: bundleID)
            clip.isRemote = remote
            if PasteboardReader.isSingleURL(string) { clip.kind = .url }
            return clip
        }

        let files = ["/Users/sample/Documents/Quarterly Report.pdf", "/Users/sample/Pictures/Team Photo.heic"]
        let fileClip = CapturedClip(
            kind: .file,
            text: files.joined(separator: "\n"),
            representations: files.enumerated().map { index, path in
                CapturedRepresentation(
                    itemIndex: index,
                    type: NSPasteboard.PasteboardType.fileURL.rawValue,
                    data: Data(URL(fileURLWithPath: path).absoluteString.utf8)
                )
            },
            image: nil,
            hasRichText: false,
            isRemote: false,
            source: SourceApp(bundleID: "com.apple.finder", name: "Finder"),
            byteSize: 120,
            contentHash: ContentHash.files(files)
        )

        var image = CapturedClip.image(width: 1_600, height: 500, color: .systemTeal)
        image.source = SourceApp(bundleID: "com.apple.Preview", name: "Preview")
        var tallImage = CapturedClip.image(width: 300, height: 900, color: .systemOrange)
        tallImage.source = SourceApp(bundleID: "com.apple.Safari", name: "Safari")

        let title = NSMutableAttributedString(
            string: "Meeting notes\n",
            attributes: [.font: NSFont.boldSystemFont(ofSize: 17), .foregroundColor: NSColor.black]
        )
        title.append(NSAttributedString(
            string: "Agree on the release date and who writes the announcement. Bring the latest numbers.",
            attributes: [.font: NSFont(name: "Georgia", size: 12)!, .foregroundColor: NSColor.darkGray]
        ))
        let titleRTF = try #require(title.rtf(
            from: NSRange(location: 0, length: title.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        ))
        let formatted = richClip(text: title.string, rtf: titleRTF, app: "TextEdit", bundleID: "com.apple.TextEdit")

        let code = NSAttributedString(
            string: "func greet(_ name: String) -> String {\n    return \"Hello, \\(name)!\"\n}",
            attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular),
                .foregroundColor: NSColor(srgbRed: 0.85, green: 0.9, blue: 1, alpha: 1),
            ]
        )
        let codeRTF = try #require(code.rtf(
            from: NSRange(location: 0, length: code.length),
            documentAttributes: [
                .documentType: NSAttributedString.DocumentType.rtf,
                .backgroundColor: NSColor(srgbRed: 0.12, green: 0.13, blue: 0.17, alpha: 1),
            ]
        ))
        let darkCode = richClip(text: code.string, rtf: codeRTF, app: "Xcode", bundleID: "com.apple.dt.Xcode")

        let web = CapturedClip.htmlText(
            "Breaking: a headline copied from a web page, with a link and some emphasis.",
            html: """
                <html><body><h3 style="font-family: Helvetica; color: #b00020">Breaking: a headline</h3>\
                <p style="font-family: Georgia; font-size: 13px">copied from a <a href="https://example.com">web page</a>, \
                with a link and <i>some emphasis</i>.</p><img src="https://example.invalid/tracker.gif"></body></html>
                """
        )

        // Oldest first; the newest ends up at the top of the list.
        return [
            text("ssh deploy@staging.example.com", app: "Terminal", bundleID: "com.apple.Terminal"),
            tallImage,
            web,
            text("A note that arrived from the phone through Universal Clipboard.", app: nil, bundleID: nil, remote: true),
            fileClip,
            darkCode,
            text("let greeting = \"سلام دنیا\" // Persian inside code", app: "Xcode", bundleID: "com.apple.dt.Xcode"),
            image,
            text("https://developer.apple.com/documentation/appkit/nspasteboard", app: "Safari", bundleID: "com.apple.Safari"),
            formatted,
            text(
                "سلام! این یک متن آزمایشی فارسی است که باید از راست به چپ و با حروف پیوسته نمایش داده شود.\nخط دوم: ۱۲۳۴۵ و English در میان متن.",
                app: "Notes",
                bundleID: "com.apple.Notes"
            ),
            text(
                "SELECT id, preview, lastUsedAt\nFROM item\nWHERE isFavorite = 0\nORDER BY lastUsedAt DESC\nLIMIT 50;\n-- this line and the next do not fit\n-- and must be clipped, not ellipsized",
                app: "Terminal",
                bundleID: "com.apple.Terminal"
            ),
        ]
    }

    private static func richClip(text: String, rtf: Data, app: String, bundleID: String) -> CapturedClip {
        let representations = [
            CapturedRepresentation(itemIndex: 0, type: NSPasteboard.PasteboardType.string.rawValue, data: Data(text.utf8)),
            CapturedRepresentation(itemIndex: 0, type: NSPasteboard.PasteboardType.rtf.rawValue, data: rtf),
        ]
        return CapturedClip(
            kind: .richText,
            text: text,
            representations: representations,
            image: nil,
            hasRichText: true,
            isRemote: false,
            source: SourceApp(bundleID: bundleID, name: app),
            byteSize: representations.reduce(0) { $0 + $1.data.count },
            contentHash: ContentHash.text(text),
            richPreview: RichPreviewCodec.encodedPreview(from: representations)
        )
    }

    // MARK: Rendering

    /// Draws the window's content over a flat stand-in for the backdrop.
    private static func write(_ window: NSWindow, named name: String, to directory: URL) throws {
        let view = try #require(window.contentView)
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()

        let content: NSBitmapImageRep
        if let scale = SnapshotOutput.scale {
            content = try #require(NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: Int((view.bounds.width * scale).rounded()),
                pixelsHigh: Int((view.bounds.height * scale).rounded()),
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ))
            content.size = view.bounds.size
        } else {
            content = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        }
        view.cacheDisplay(in: view.bounds, to: content)

        let output = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: content.pixelsWide,
            pixelsHigh: content.pixelsHigh,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        output.size = view.bounds.size

        let isDark = view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: output)
        (isDark ? NSColor(white: 0.16, alpha: 1) : NSColor(white: 0.93, alpha: 1)).setFill()
        NSBezierPath(
            roundedRect: view.bounds,
            xRadius: PanelMetrics.cornerRadius,
            yRadius: PanelMetrics.cornerRadius
        ).fill()
        content.draw(in: view.bounds)
        NSGraphicsContext.restoreGraphicsState()

        let png = try #require(output.representation(using: .png, properties: [:]))
        try png.write(to: directory.appendingPathComponent(name + ".png"))
    }
}
