import AppKit
import Carbon.HIToolbox
import CryptoKit
import Testing
@testable import ClipShelf

@Suite("Protected history and tools")
struct UpgradeTests {
    private let key = Vault(key: SymmetricKey(size: .bits256))
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    @Test func migrationAndSearch() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let text = "migration-marker-8675309"
        let id: Int64
        let photo: Int64
        do {
            let old = try HistoryStore(directory: folder)
            id = try old.save(.richText(text)).id
            photo = try old.save(.image(width: 22, height: 22)).id
        }
        do {
            let store = try HistoryStore(directory: folder, vault: key)
            #expect(try store.item(id: id)?.text == text)
            #expect(try store.payload(for: id)?.representations.isEmpty == false)
            let image = try #require(try store.payload(for: photo))
            #expect(image.imageData != nil)
            #expect(Thumbnailer.thumbnail(forImageNamed: try #require(image.item.imageFile), in: store.images) != nil)
            try store.save(.plainText(text))
            try store.annotate(.collection, id: id, value: "ایمیل")
            try store.annotate(.snippet, id: id, value: "Signature")
            #expect(try store.summaries(matching: .init(search: "gnat ايميل", collection: "ایمیل", snippets: true)).first?.preview == text)
            try store.annotate(.snippet, id: id, value: nil)
            #expect(try store.summaries(matching: .init(search: "gnat")).isEmpty)
            try store.annotate(.ocr, id: photo, value: "سفارش ۱۲۳۴")
            #expect(try store.summaries(matching: .init(search: "1234", kinds: [.image])).first?.id == photo)
            for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) where !file.hasDirectoryPath {
                let data = try Data(contentsOf: file)
                #expect(data.range(of: Data(text.utf8)) == nil)
            }
        }
        let reopened = try HistoryStore(directory: folder, vault: key)
        #expect(try reopened.item(id: id)?.text == text)
        #expect(throws: Error.self) { try HistoryStore(directory: folder, vault: Vault(key: SymmetricKey(size: .bits256))) }
    }

    @Test func encryptedSync() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let a = try HistoryStore(directory: folder.appendingPathComponent("a"), vault: key)
        let b = try HistoryStore(directory: folder.appendingPathComponent("b"), vault: Vault(key: SymmetricKey(size: .bits256)))
        let sync = SyncFolder(root: folder.appendingPathComponent("shared"), vault: Vault(key: SymmetricKey(size: .bits256)))
        let first = SyncEngine(store: a, folder: sync, deviceID: "a")
        let second = SyncEngine(store: b, folder: sync, deviceID: "b")
        let text = "Unique-Sync-marker"
        let id = try a.save(.plainText(text)).id
        try first.reconcile(retention: nil)
        let directory = sync.root.appendingPathComponent("items")
        for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            let data = try Data(contentsOf: file)
            #expect(data.starts(with: Vault.marker))
            #expect(data.range(of: Data(text.utf8)) == nil)
        }
        try second.reconcile(retention: nil)
        #expect(try b.summaries().first?.preview == text)
        try a.delete(id: id)
        try first.reconcile(retention: nil)
        try second.reconcile(retention: nil)
        #expect(try b.count() == 0)
    }

    @Test func secretsAndUndo() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let clock = TestClock()
        let store = try HistoryStore(directory: folder, vault: key, now: { clock.date })
        var secret = CapturedClip.plainText("keep-out")
        secret.kind = .secret
        secret.label = ClipKind.secretTitle
        secret.text = ""
        let id = try store.save(secret).id
        try store.setFavorite(true, id: id)
        #expect(try store.summaries(matching: .init(search: "keep-out")).isEmpty)
        #expect(try store.exportForSync(id: id, stamp: "x") == nil)
        clock.advance(by: 31)
        try store.expirePasswords()
        #expect(try store.count() == 0)
        let text = String(repeating: "a", count: 50100) + " می‌خواهم"
        let saved = try store.save(.plainText(text)).id
        #expect(try store.summaries(matching: .init(search: "ميخواهم")).first?.id == saved)
        let data = try #require(try store.payload(for: saved))
        try store.delete(id: saved)
        let restored = try store.restore(data)
        #expect(try store.item(id: restored)?.text == text)
    }

    @Test func smartTools() throws {
        #expect(SmartActions.cleanURL("https://example.com/a?utm_medium=x&b=%2F#ref") == "https://example.com/a?b=%2F#ref")
        #expect(SmartActions.cleanURL("file:///etc") == nil)
        #expect(SmartActions.color("#0f0")?.1 == "rgb(0, 255, 0)")
        #expect(SmartActions.color("rgb(0, 255, 0)")?.1 == "#00FF00")
        #expect(SmartActions.spacing("می روم کتاب ها") == "می‌روم کتاب‌ها")
        #expect(SmartActions.digits("١۲3", persian: false) == "123")
        #expect(throws: Error.self) { try SmartActions.json("{") }
        #expect(try SmartActions.json("{\"b\":2}").contains("\n"))
        let qr = try #require(SmartActions.qr("https://example.org"))
        let data = try #require(SmartActions.render(qr, width: 300, jpeg: true))
        #expect(NSBitmapImageRep(data: data)?.pixelsWide == 300)
    }

    @MainActor @Test func multipleSelection() throws {
        let fixture = try PanelFixture(texts: ["a", "b"])
        let panel = fixture.makePanelController()
        panel.list.setItems(try fixture.summaries())
        panel.list.selectFirst()
        #expect(try panel.handleKeyDown(keyDown(kVK_Space, modifiers: .shift)))
        #expect(panel.list.marked.count == 1)
        #expect(try panel.handleKeyDown(keyDown(kVK_Space, modifiers: .shift)))
        #expect(panel.list.marked.isEmpty)
    }
}

@MainActor
private final class RecordingDestination: PasteDestination {
    var sends = 0
    func paste(into app: NSRunningApplication?) { sends += 1 }
}

extension UpgradeTests {
    @MainActor @Test func quickPlainCombinedAndQueue() throws {
        let fixture = try PanelFixture(texts: ["one", "two"])
        try fixture.store.save(.richText("three"))
        let destination = RecordingDestination()
        let panel = fixture.makePanelController(destination: destination)
        let board = fixture.scratch.pasteboard
        panel.list.setItems(try fixture.summaries())
        panel.list.selectFirst()
        #expect(panel.handleKeyDown(try keyDown(kVK_ANSI_2, characters: "2", modifiers: .command)))
        #expect(board.string(forType: .string) == "two")
        #expect(panel.handleKeyDown(try keyDown(kVK_Return, modifiers: .shift)))
        #expect(board.string(forType: .string) == "three")
        #expect(board.data(forType: .rtf) == nil)
        panel.list.marked = [panel.list.items[2].id, panel.list.items[0].id]
        panel.pasteSelected()
        #expect(board.string(forType: .string) == "one\nthree")
        #expect(panel.handleKeyDown(try keyDown(kVK_ANSI_J, characters: "j", modifiers: .command)))
        panel.pasteNext()
        #expect(board.string(forType: .string) == "one")
        panel.pasteNext()
        #expect(board.data(forType: .rtf) != nil)
        #expect(destination.sends == 5)
    }

    @Test func tamperProtection() throws {
        var sealed = try key.seal(Data("private".utf8))
        sealed[sealed.count-1] ^= 1
        #expect(throws: Error.self) { try key.open(sealed) }
    }
}

// Exercise AppKit's native pasteboard import without sending keys to the
// user's frontmost application. The OS permission and key dispatch are separate.
@MainActor
private final class TextViewDestination: PasteDestination {
    let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 480, height: 120))
    let board: NSPasteboard
    private(set) var sends = 0

    init(_ board: NSPasteboard) { self.board = board }

    func paste(into app: NSRunningApplication?) {
        sends += 1
        #expect(editor.readSelection(from: board))
    }
}

extension SnapshotTests {
    @Test("Single click copies and double-click pastes the clicked text once", arguments: [1, 2])
    func textCardClicks(secondCount: Int) async throws {
        let sample = "تست پیست ClipShelf ۱۲۳"
        let fixture = try PanelFixture(texts: [sample, "second"], vault: Vault(key: SymmetricKey(size: .bits256)))
        let destination = TextViewDestination(fixture.scratch.pasteboard)
        let controller = fixture.makePanelController(destination: destination)
        controller.show()
        defer { controller.close() }
        try await Task.sleep(for: .milliseconds(250))
        let table = controller.list.tableView
        func click(row: Int, count: Int) throws {
            let rect = table.rect(ofRow: row)
            let point = table.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: controller.panel.windowNumber,
                    context: nil, eventNumber: 0, clickCount: count, pressure: 1))
                NSApp.postEvent(event, atStart: false)
            }
        }
        try click(row: 0, count: 1)
        #expect(await waitUntil { fixture.scratch.pasteboard.string(forType: .string) == "second" })
        #expect(controller.isOpen)
        #expect(destination.sends == 0)
        #expect(destination.editor.string.isEmpty)
        try click(row: 1, count: 1)
        try await Task.sleep(for: .milliseconds(70))
        try click(row: 1, count: secondCount)
        #expect(await waitUntil { !controller.isOpen })
        #expect(destination.sends == 1)
        #expect(fixture.scratch.pasteboard.string(forType: .string) == sample)
        #expect(destination.editor.string == sample)
    }
}
