import AppKit
import Testing
@testable import ClipShelf

/// Two Macs' histories and the folder they share.
final class SyncPair {
    let a = try! StoreFixture()
    let b = try! StoreFixture()
    let folderURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("ClipShelfTests-Sync-" + UUID().uuidString, isDirectory: true)

    lazy var engineA = engine(for: a, device: "mac-a")
    lazy var engineB = engine(for: b, device: "mac-b")

    var folder: SyncFolder { SyncFolder(root: folderURL) }

    deinit {
        try? FileManager.default.removeItem(at: folderURL)
    }

    private func engine(for fixture: StoreFixture, device: String) -> SyncEngine {
        let clock = fixture.clock
        return SyncEngine(store: fixture.store, folder: folder, deviceID: device, now: { clock.date })
    }

    /// Time passes on both Macs.
    func advance(by interval: TimeInterval) {
        a.clock.advance(by: interval)
        b.clock.advance(by: interval)
    }

    /// A passes its changes on, B takes them and passes on its own, and A
    /// takes those.
    func syncBothWays() throws {
        try engineA.reconcile(retention: nil)
        try engineB.reconcile(retention: nil)
        try engineA.reconcile(retention: nil)
    }

    /// The names of the files in one of the folder's two directories.
    func fileNames(in directory: String) -> [String] {
        let url = folderURL.appendingPathComponent(directory, isDirectory: true)
        return ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).sorted()
    }

    /// Every file in the folder and what is in it.
    func snapshot() -> [String: Data] {
        var result: [String: Data] = [:]
        for directory in ["items", "deleted"] {
            for name in fileNames(in: directory) {
                let url = folderURL.appendingPathComponent(directory).appendingPathComponent(name)
                result[directory + "/" + name] = try? Data(contentsOf: url)
            }
        }
        return result
    }

    func meta(hash: String) throws -> SyncMeta {
        let url = folderURL.appendingPathComponent("items").appendingPathComponent(SyncFolder.metaName(hash: hash))
        return try JSONDecoder().decode(SyncMeta.self, from: Data(contentsOf: url))
    }
}

private extension HistoryStore {
    func texts() throws -> [String] {
        try summaries().map(\.preview)
    }

    func item(withText text: String) throws -> ClipItem? {
        guard let id = try summaries().first(where: { $0.preview == text })?.id else { return nil }
        return try item(id: id)
    }
}

@Suite("Sync between two Macs")
struct SyncTests {
    private let pair = SyncPair()
    private var a: HistoryStore { pair.a.store }
    private var b: HistoryStore { pair.b.store }

    // MARK: Items travel

    @Test func anItemCopiedOnOneMacAppearsOnTheOther() throws {
        try a.save(.plainText("first", from: "Notes", bundleID: "com.apple.Notes"))
        pair.advance(by: 60)
        try a.save(.plainText("second"))

        let sent = try pair.engineA.reconcile(retention: nil)
        #expect(sent.exported == 2)
        #expect(sent.imported == 0)

        pair.advance(by: 5)
        let received = try pair.engineB.reconcile(retention: nil)
        #expect(received.imported == 2)
        #expect(received.exported == 0)
        #expect(received.changedIDs.count == 2)

        // Same order, same times, same origin.
        #expect(try b.texts() == ["second", "first"])
        let original = try #require(try a.item(withText: "first"))
        let copy = try #require(try b.item(withText: "first"))
        #expect(copy.kind == .text)
        #expect(copy.text == "first")
        #expect(copy.sourceAppName == "Notes")
        #expect(copy.sourceBundleID == "com.apple.Notes")
        #expect(copy.createdAt.syncTime == original.createdAt.syncTime)
        #expect(copy.lastUsedAt.syncTime == original.lastUsedAt.syncTime)
        #expect(copy.contentHash == original.contentHash)

        let originalFormats = try a.representations(for: #require(original.id))
        let copiedFormats = try b.representations(for: #require(copy.id))
        #expect(copiedFormats.map(\.type) == originalFormats.map(\.type))
        #expect(copiedFormats.map(\.data) == originalFormats.map(\.data))
    }

    @Test func itemsTravelInBothDirections() throws {
        try a.save(.plainText("from A"))
        pair.advance(by: 10)
        try b.save(.plainText("from B"))

        try pair.syncBothWays()
        #expect(try a.texts() == ["from B", "from A"])
        #expect(try b.texts() == ["from B", "from A"])
    }

    @Test func aPictureTravelsWithItsFile() throws {
        let clip = CapturedClip.image(width: 40, height: 30)
        try a.save(clip)
        try pair.syncBothWays()

        let copy = try #require(try b.summaries().first)
        #expect(copy.kind == .image)
        #expect(copy.imageWidth == 40)
        #expect(copy.imageHeight == 30)
        let file = try #require(copy.imageFile)
        #expect(try b.images.data(for: file) == clip.image?.data)
        #expect(FileManager.default.fileExists(atPath: b.images.thumbnailURL(for: file).path))
    }

    @Test func formattedTextTravelsWithItsFormatsAndItsCardPreview() throws {
        try a.save(.richText("styled"))
        let sent = try pair.engineA.reconcile(retention: nil)
        let received = try pair.engineB.reconcile(retention: nil)
        #expect(sent.exported == 1)
        #expect(received.needingHTMLPreview.isEmpty)

        let copy = try #require(try b.item(withText: "styled"))
        #expect(copy.kind == .richText)
        #expect(copy.hasRichText)
        #expect(copy.previewRTF != nil)
        let types = try b.representations(for: #require(copy.id)).map(\.type)
        #expect(types.contains(NSPasteboard.PasteboardType.rtf.rawValue))
    }

    @Test func formattedTextWithoutAPreviewAsksForOneWhereItArrives() throws {
        try a.save(.htmlText("web", html: "<b>web</b>"))
        try pair.engineA.reconcile(retention: nil)
        let received = try pair.engineB.reconcile(retention: nil)

        let copy = try #require(try b.item(withText: "web"))
        #expect(try received.needingHTMLPreview.map(\.id) == [#require(copy.id)])
        #expect(received.needingHTMLPreview.first?.html == Data("<b>web</b>".utf8))
    }

    @Test("A preview made after the item was sent follows it, and the two Macs settle")
    func aLatePreviewFollows() throws {
        let id = try a.save(.htmlText("web", html: "<b>web</b>")).id
        try pair.syncBothWays()
        let before = try #require(try b.item(withText: "web"))
        #expect(before.previewRTF == nil)

        try a.setRichPreview(EncodedRichPreview(rtf: Data("{\\rtf1 web}".utf8), background: "#ffffff"), id: id)
        try pair.syncBothWays()

        let after = try #require(try b.item(withText: "web"))
        #expect(after.id == before.id)
        #expect(after.previewRTF == Data("{\\rtf1 web}".utf8))
        #expect(after.previewBackground == "#ffffff")

        let files = pair.snapshot()
        try pair.syncBothWays()
        #expect(pair.snapshot() == files)
    }

    @Test func otherDataTravelsAsItWasCopied() throws {
        let representations = [
            CapturedRepresentation(itemIndex: 0, type: "com.example.private", data: Data([1, 2, 3, 4])),
        ]
        try a.save(CapturedClip(
            kind: .data,
            text: "",
            representations: representations,
            image: nil,
            hasRichText: false,
            isRemote: false,
            source: SourceApp(bundleID: "com.example.app", name: "Example"),
            byteSize: 4,
            contentHash: ContentHash.data(representations),
            label: DataFlavor.other.title
        ))
        try pair.syncBothWays()

        let copy = try #require(try b.summaries().first)
        #expect(copy.kind == .data)
        #expect(copy.preview == DataFlavor.other.title)
        #expect(try b.representations(for: copy.id).map(\.data) == [Data([1, 2, 3, 4])])
    }

    @Test func copiedFilesStayOnTheMacTheyAreOn() throws {
        let path = "file:///Users/someone/Desktop/report.pdf"
        try a.save(CapturedClip(
            kind: .file,
            text: "/Users/someone/Desktop/report.pdf",
            representations: [
                CapturedRepresentation(itemIndex: 0, type: NSPasteboard.PasteboardType.fileURL.rawValue, data: Data(path.utf8)),
            ],
            image: nil,
            hasRichText: false,
            isRemote: false,
            source: nil,
            byteSize: path.utf8.count,
            contentHash: ContentHash.files([path])
        ))
        let summary = try pair.engineA.reconcile(retention: nil)
        #expect(summary.exported == 0)
        #expect(pair.fileNames(in: "items").isEmpty)
        #expect(try a.summaries().count == 1)
    }

    @Test func aPassWithNothingToDoChangesNothing() throws {
        try a.save(.plainText("one"))
        try a.save(.image(width: 8, height: 8))
        try b.save(.plainText("two"))
        try pair.syncBothWays()

        let files = pair.snapshot()
        #expect(!files.isEmpty)
        pair.advance(by: 3_600)
        #expect(try pair.engineA.reconcile(retention: nil) == SyncSummary())
        #expect(try pair.engineB.reconcile(retention: nil) == SyncSummary())
        #expect(pair.snapshot() == files)
    }

    // MARK: Using and starring

    @Test func usingAnItemMovesItToTheTopEverywhere() throws {
        let id = try a.save(.plainText("older")).id
        pair.advance(by: 10)
        try a.save(.plainText("newer"))
        try pair.syncBothWays()
        #expect(try b.texts() == ["newer", "older"])

        pair.advance(by: 10)
        try a.touch(id: id)
        try pair.syncBothWays()
        #expect(try b.texts() == ["older", "newer"])
        #expect(try b.item(withText: "older")?.lastUsedAt.syncTime == a.item(id: id)?.lastUsedAt.syncTime)
    }

    @Test func theSameTextCopiedOnBothMacsIsOneItem() throws {
        try a.save(.plainText("shared"))
        pair.advance(by: 30)
        try b.save(.plainText("shared"))
        try pair.syncBothWays()

        #expect(try a.texts() == ["shared"])
        #expect(try b.texts() == ["shared"])
        // The later copy counts on both.
        #expect(try a.item(withText: "shared")?.lastUsedAt.syncTime == b.item(withText: "shared")?.lastUsedAt.syncTime)
        #expect(try a.item(withText: "shared")?.lastUsedAt.syncTime == pair.b.clock.date.syncTime)
    }

    @Test func aStarAndItsRemovalReachTheOtherMac() throws {
        let id = try a.save(.plainText("keep")).id
        try pair.syncBothWays()

        pair.advance(by: 10)
        try a.setFavorite(true, id: id)
        try pair.syncBothWays()
        let copy = try #require(try b.item(withText: "keep"))
        #expect(copy.isFavorite)

        pair.advance(by: 10)
        try b.setFavorite(false, id: #require(copy.id))
        try pair.syncBothWays()
        #expect(try a.item(id: id)?.isFavorite == false)
        #expect(try b.item(withText: "keep")?.isFavorite == false)
    }

    @Test func theLaterDecisionAboutTheStarWins() throws {
        let id = try a.save(.plainText("keep")).id
        try pair.syncBothWays()
        let copyID = try #require(try b.item(withText: "keep")?.id)

        pair.advance(by: 10)
        try b.setFavorite(true, id: copyID)
        pair.advance(by: 10)
        try a.setFavorite(true, id: id)
        pair.advance(by: 10)
        try a.setFavorite(false, id: id)

        try pair.syncBothWays()
        #expect(try a.item(id: id)?.isFavorite == false)
        #expect(try b.item(id: copyID)?.isFavorite == false)
    }

    @Test func copyingAgainWithFormattingReplacesTheContentEverywhere() throws {
        try a.save(.plainText("hello"))
        try pair.syncBothWays()
        let plainID = try #require(try a.item(withText: "hello")?.id)

        pair.advance(by: 20)
        try b.save(.richText("hello"))
        try pair.syncBothWays()

        let updated = try #require(try a.item(withText: "hello"))
        #expect(updated.id == plainID)
        #expect(updated.kind == .richText)
        #expect(updated.hasRichText)
        #expect(try a.representations(for: plainID).map(\.type).contains(NSPasteboard.PasteboardType.rtf.rawValue))
        #expect(try a.summaries().count == 1)
    }

    // MARK: Deleting

    @Test func deletingAnItemDeletesItEverywhere() throws {
        let id = try a.save(.plainText("secret")).id
        try a.save(.plainText("other"))
        try pair.syncBothWays()
        let hash = try #require(try a.item(id: id)?.contentHash)

        pair.advance(by: 10)
        try a.delete(id: id)
        let passed = try pair.engineA.reconcile(retention: nil)
        #expect(passed.deletedHere == 0)
        // Its content is gone from the folder; a note about it remains.
        #expect(!pair.fileNames(in: "items").contains { $0.hasPrefix(hash) })
        #expect(pair.fileNames(in: "deleted") == [SyncFolder.tombstoneName(hash: hash)])

        let received = try pair.engineB.reconcile(retention: nil)
        #expect(received.deletedHere == 1)
        #expect(try b.texts() == ["other"])

        // And it stays gone.
        try pair.syncBothWays()
        #expect(try a.texts() == ["other"])
        #expect(try b.texts() == ["other"])
    }

    @Test func anItemCopiedAgainAfterItWasDeletedElsewhereLivesOn() throws {
        let id = try a.save(.plainText("again")).id
        try pair.syncBothWays()

        pair.advance(by: 10)
        try a.delete(id: id)
        pair.advance(by: 10)
        try b.save(.plainText("again"))

        try pair.syncBothWays()
        #expect(try b.texts() == ["again"])
        #expect(try a.texts() == ["again"])
    }

    @Test func anItemDeletedAfterItWasUsedElsewhereIsDeleted() throws {
        let id = try a.save(.plainText("gone")).id
        try pair.syncBothWays()
        let copyID = try #require(try b.item(withText: "gone")?.id)

        pair.advance(by: 10)
        try b.touch(id: copyID)
        pair.advance(by: 10)
        try a.delete(id: id)

        try pair.syncBothWays()
        try pair.syncBothWays()
        #expect(try a.texts().isEmpty)
        #expect(try b.texts().isEmpty)
    }

    @Test("An item copied again and deleted before the next pass is still deleted everywhere")
    func deletingBetweenPasses() throws {
        try a.save(.plainText("quick"))
        try pair.syncBothWays()

        pair.advance(by: 10)
        let id = try a.save(.plainText("quick")).id
        pair.advance(by: 1)
        try a.delete(id: id)

        try pair.syncBothWays()
        #expect(try a.texts().isEmpty)
        #expect(try b.texts().isEmpty)
    }

    @Test func deletingAnItemThatWasNeverSharedLeavesNoTrace() throws {
        let id = try a.save(.plainText("private")).id
        try a.delete(id: id)
        #expect(try a.syncDeletions().isEmpty)
        try pair.engineA.reconcile(retention: nil)
        #expect(pair.fileNames(in: "deleted").isEmpty)
    }

    @Test func clearingHistoryClearsItEverywhereButSparesFavorites() throws {
        try a.save(.plainText("one"))
        let starred = try a.save(.plainText("starred")).id
        try a.setFavorite(true, id: starred)
        try a.save(.plainText("two"))
        try pair.syncBothWays()
        #expect(try b.summaries().count == 3)

        pair.advance(by: 10)
        try a.clearHistory()
        // Copied on the other Mac after history was cleared: not part of it.
        pair.advance(by: 10)
        try b.save(.plainText("afterwards"))

        try pair.syncBothWays()
        #expect(try a.texts() == ["afterwards", "starred"])
        #expect(try b.texts() == ["afterwards", "starred"])
        #expect(pair.fileNames(in: "deleted") == ["clear-mac-a.json"])
        #expect(pair.fileNames(in: "items").count == 4)
    }

    @Test func notesAboutDeletionsAreRemovedAfterTwoMonths() throws {
        let id = try a.save(.plainText("old")).id
        try pair.syncBothWays()
        try a.delete(id: id)
        try pair.syncBothWays()
        #expect(pair.fileNames(in: "deleted").count == 1)

        pair.advance(by: SyncEngine.tombstoneLifetime + 60)
        try pair.engineA.reconcile(retention: nil)
        #expect(pair.fileNames(in: "deleted").isEmpty)
    }

    // MARK: Each Mac's own "Keep history for"

    private static let day: TimeInterval = 24 * 60 * 60

    @Test("An item that expires on one Mac stays on a Mac that keeps items longer")
    func expiryIsPerMac() throws {
        try a.save(.plainText("short-lived"))
        try pair.syncBothWays()

        pair.advance(by: 2 * Self.day)
        try a.purgeExpired(olderThan: pair.a.clock.date.addingTimeInterval(-Self.day))
        #expect(try a.texts().isEmpty)

        let first = try pair.engineA.reconcile(retention: Self.day)
        #expect(first.imported == 0)
        // It leaves the folder without a note that it was deleted.
        #expect(pair.fileNames(in: "items").isEmpty)
        #expect(pair.fileNames(in: "deleted").isEmpty)

        // The other Mac keeps its own, and does not offer it again.
        let other = try pair.engineB.reconcile(retention: nil)
        #expect(other == SyncSummary())
        #expect(try b.texts() == ["short-lived"])
        #expect(pair.fileNames(in: "items").isEmpty)
        #expect(try pair.engineA.reconcile(retention: Self.day) == SyncSummary())
    }

    @Test func anExpiredItemStaysInTheFolderIfAnotherMacUsedItSince() throws {
        try a.save(.plainText("still wanted"))
        try pair.syncBothWays()
        let copyID = try #require(try b.item(withText: "still wanted")?.id)

        pair.advance(by: 2 * Self.day)
        try b.touch(id: copyID)
        try pair.engineB.reconcile(retention: nil)

        // A has not heard of that use when its own copy expires.
        try a.purgeExpired(olderThan: pair.a.clock.date.addingTimeInterval(-Self.day))
        let summary = try pair.engineA.reconcile(retention: Self.day)
        // The folder still has it, and it is recent: it comes back.
        #expect(summary.imported == 1)
        #expect(try a.texts() == ["still wanted"])
        #expect(pair.fileNames(in: "items").count == 2)
    }

    @Test func itemsOlderThanThisMacKeepsAreNotTakenIn() throws {
        try b.save(.plainText("ancient"))
        let starred = try b.save(.plainText("ancient favorite")).id
        try b.setFavorite(true, id: starred)
        try pair.engineB.reconcile(retention: nil)

        pair.advance(by: 3 * Self.day)
        let summary = try pair.engineA.reconcile(retention: Self.day)
        #expect(summary.imported == 1)
        // Favorites never expire, so they are always taken.
        #expect(try a.texts() == ["ancient favorite"])
        // What it skipped stays in the folder for the others.
        #expect(pair.fileNames(in: "items").count == 4)
    }

    @Test func itemsAboutToExpireHereAreNotSent() throws {
        try a.save(.plainText("stale"))
        pair.advance(by: 2 * Self.day)
        try a.save(.plainText("fresh"))

        let summary = try pair.engineA.reconcile(retention: Self.day)
        #expect(summary.exported == 1)
        try pair.engineB.reconcile(retention: nil)
        #expect(try b.texts() == ["fresh"])
    }

    // MARK: The folder

    @Test("If the folder is removed, everything is written to the new one")
    func startingOver() throws {
        try a.save(.plainText("one"))
        try a.save(.plainText("two"))
        let deleted = try a.save(.plainText("three")).id
        try pair.syncBothWays()
        try a.delete(id: deleted)

        try FileManager.default.removeItem(at: pair.folderURL)
        let summary = try pair.engineA.reconcile(retention: nil)
        #expect(summary.exported == 2)
        #expect(pair.fileNames(in: "items").count == 4)
        // Deletions from before the new folder mean nothing to it.
        #expect(pair.fileNames(in: "deleted").isEmpty)
    }

    @Test("A second copy iCloud made of an item's state is merged and removed")
    func conflictCopies() throws {
        let id = try a.save(.plainText("contested")).id
        try pair.syncBothWays()
        let hash = try #require(try a.item(id: id)?.contentHash)

        // Another Mac used and starred the item at the moment this one
        // wrote the file: iCloud kept both versions.
        var theirs = try pair.meta(hash: hash)
        theirs.lastUsedAt += 90_000
        theirs.isFavorite = true
        theirs.favoriteChangedAt = theirs.lastUsedAt
        theirs.device = "mac-c"
        let conflictName = "\(hash).meta 2.json"
        try JSONEncoder().encode(theirs).write(
            to: pair.folderURL.appendingPathComponent("items").appendingPathComponent(conflictName)
        )
        let payloadCopy = "\(hash) 2.payload"
        try Data("stray".utf8).write(to: pair.folderURL.appendingPathComponent("items").appendingPathComponent(payloadCopy))

        pair.advance(by: 120)
        try pair.syncBothWays()
        try pair.syncBothWays()

        #expect(pair.fileNames(in: "items") == [SyncFolder.metaName(hash: hash), SyncFolder.payloadName(hash: hash)].sorted())
        for store in [a, b] {
            let item = try #require(try store.item(withText: "contested"))
            #expect(item.isFavorite)
            #expect(item.lastUsedAt.syncTime == theirs.lastUsedAt)
        }
        let merged = try pair.meta(hash: hash)
        #expect(merged.isFavorite)
        #expect(merged.lastUsedAt == theirs.lastUsedAt)
    }

    @Test("An item whose content has not arrived yet waits for it")
    func stateWithoutMatchingContentWaits() throws {
        try a.save(.plainText("in transit"))
        try pair.engineA.reconcile(retention: nil)
        let hash = try #require(try a.item(withText: "in transit")?.contentHash)

        // The state file of a newer version arrived; its content has not.
        let current = try pair.meta(hash: hash)
        var newer = current
        newer.stamp = "a-newer-version"
        try pair.folder.write(newer)

        let waiting = try pair.engineB.reconcile(retention: nil)
        #expect(waiting.imported == 0)
        #expect(waiting.waiting == 1)
        #expect(try b.texts().isEmpty)

        try pair.folder.write(current)
        let arrived = try pair.engineB.reconcile(retention: nil)
        #expect(arrived.imported == 1)
        #expect(try b.texts() == ["in transit"])
    }

    @Test("State that another Mac rewrote is read again, even between two quick passes")
    func rewrittenStateIsReadAgain() throws {
        let id = try a.save(.plainText("busy")).id
        try pair.syncBothWays()
        let copyID = try #require(try b.item(withText: "busy")?.id)

        // Each change is one more rewrite of the same small file.
        for round in 1...5 {
            pair.advance(by: 1)
            if round.isMultiple(of: 2) {
                try a.setFavorite(round.isMultiple(of: 4), id: id)
            } else {
                try b.touch(id: copyID)
            }
            try pair.syncBothWays()
            let mine = try #require(try a.item(id: id))
            let theirs = try #require(try b.item(id: copyID))
            #expect(mine.isFavorite == theirs.isFavorite)
            #expect(mine.lastUsedAt.syncTime == theirs.lastUsedAt.syncTime)
        }
        #expect(try a.item(id: id)?.isFavorite == true)
    }

    @Test func filesThatAreNotOursAreLeftAlone() throws {
        try a.save(.plainText("one"))
        try pair.engineA.reconcile(retention: nil)
        let stray = pair.folderURL.appendingPathComponent("items").appendingPathComponent("notes.txt")
        try Data("mine".utf8).write(to: stray)
        let broken = pair.folderURL.appendingPathComponent("items")
            .appendingPathComponent(String(repeating: "a", count: 64) + ".meta.json")
        try Data("not json".utf8).write(to: broken)

        let summary = try pair.engineB.reconcile(retention: nil)
        #expect(summary.imported == 1)
        #expect(summary.failed == 0)
        #expect(FileManager.default.fileExists(atPath: stray.path))
    }

    @Test func fileNamesStartWithTheContentHash() throws {
        let hash = ContentHash.text("x")
        #expect(SyncFolder.hash(inFileName: SyncFolder.metaName(hash: hash)) == hash)
        #expect(SyncFolder.hash(inFileName: SyncFolder.payloadName(hash: hash)) == hash)
        #expect(SyncFolder.hash(inFileName: "\(hash).meta 2.json") == hash)
        #expect(SyncFolder.hash(inFileName: "clear-mac-a.json") == nil)
        #expect(SyncFolder.hash(inFileName: "notes.txt") == nil)
        #expect(ContentHash.image(Data([1])).count == 64)
    }

    // MARK: Times

    private static let times: [SyncTime] = [0, 1, 999, 1_800_000_000_123, 1_800_000_000_999, 1_799_999_999_001]

    @Test(arguments: times)
    func timesSurviveTheTripThroughADate(time: SyncTime) {
        #expect(Date(syncTime: time).syncTime == time)
    }

    @Test func timesSurviveTheTripThroughTheDatabase() throws {
        let id = try a.save(.plainText("timed")).id
        for time in Self.times.dropFirst(3) {
            try a.applySyncedState(
                id: id,
                lastUsedAt: Date(syncTime: time),
                isFavorite: true,
                favoriteChangedAt: Date(syncTime: time + 1)
            )
            let stored = try #require(try a.syncLocalItems().first)
            #expect(stored.lastUsedAt.syncTime == time)
            #expect(stored.favoriteChangedAt?.syncTime == time + 1)
        }
    }

    @Test func theLaterStarDecisionStandsAndATieKeepsTheStar() {
        #expect(SyncFolder.laterFavorite((true, 10), (false, 20)).isFavorite == false)
        #expect(SyncFolder.laterFavorite((false, 20), (true, 10)).isFavorite == false)
        #expect(SyncFolder.laterFavorite((true, 20), (false, 20)).isFavorite)
        #expect(SyncFolder.laterFavorite((false, 20), (true, 20)).isFavorite)
        #expect(SyncFolder.laterFavorite((false, nil), (true, 5)).isFavorite)
        #expect(SyncFolder.laterFavorite((false, nil), (false, nil)).isFavorite == false)
    }
}

@Suite("Sync setting and status")
@MainActor
struct SyncControllerTests {
    @Test func syncIsOffUntilTheUserTurnsItOn() {
        let fixture = SettingsFixture()
        #expect(!fixture.settings.syncEnabled)

        fixture.settings.syncEnabled = true
        #expect(fixture.reloaded().syncEnabled)
    }

    @Test func eachMacKeepsItsOwnName() {
        let first = SettingsFixture()
        let second = SettingsFixture()
        #expect(!first.settings.syncDeviceID.isEmpty)
        #expect(first.settings.syncDeviceID != second.settings.syncDeviceID)
        #expect(first.reloaded().syncDeviceID == first.settings.syncDeviceID)
    }

    @Test func nothingIsWrittenWhileSyncIsOff() async throws {
        let pair = SyncPair()
        let settings = SettingsFixture()
        let folderURL = pair.folderURL
        let controller = SyncController(store: pair.a.store, settings: settings.settings, folderLocation: { folderURL })
        controller.start()
        defer { controller.stop() }

        try pair.a.store.save(.plainText("kept here"))
        controller.syncNow()
        try await Task.sleep(nanoseconds: 200_000_000)
        #expect(controller.statusModel.status == .off)
        #expect(!FileManager.default.fileExists(atPath: folderURL.path))
    }

    @Test func turningSyncOnSendsTheHistoryAndReportsIt() async throws {
        let pair = SyncPair()
        let settings = SettingsFixture()
        let folderURL = pair.folderURL
        try pair.a.store.save(.plainText("shared"))

        let controller = SyncController(store: pair.a.store, settings: settings.settings, folderLocation: { folderURL })
        controller.start()
        defer { controller.stop() }

        settings.settings.syncEnabled = true
        let finished = await waitUntil {
            if case .upToDate = controller.statusModel.status { return true }
            return false
        }
        #expect(finished)
        #expect(pair.fileNames(in: "items").count == 2)

        settings.settings.syncEnabled = false
        #expect(controller.statusModel.status == .off)
    }

    @Test func itemsFromAnotherMacAreReportedForRedrawing() async throws {
        let pair = SyncPair()
        try pair.b.store.save(.htmlText("web", html: "<i>web</i>"))
        try pair.engineB.reconcile(retention: nil)

        let settings = SettingsFixture()
        let folderURL = pair.folderURL
        let controller = SyncController(store: pair.a.store, settings: settings.settings, folderLocation: { folderURL })
        var changed: [Int64] = []
        var needingPreview: [Int64] = []
        controller.onItemsChanged = { changed += $0 }
        controller.onNeedsHTMLPreview = { id, _ in needingPreview.append(id) }
        controller.start()
        defer { controller.stop() }

        settings.settings.syncEnabled = true
        #expect(await waitUntil { !changed.isEmpty })
        let id = try #require(try pair.a.store.summaries().first?.id)
        #expect(changed == [id])
        #expect(needingPreview == [id])
    }

    @Test func withoutICloudDriveItSaysSo() {
        let pair = SyncPair()
        let settings = SettingsFixture()
        let controller = SyncController(store: pair.a.store, settings: settings.settings, folderLocation: { nil })
        controller.start()
        defer { controller.stop() }

        settings.settings.syncEnabled = true
        #expect(controller.statusModel.status == .unavailable)
        #expect(controller.statusModel.status.isProblem)
        #expect(controller.statusModel.status.message?.contains("iCloud Drive") == true)
    }

    @Test func aRefusalToUseICloudDriveIsExplained() {
        let refused = NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError)
        #expect(SyncController.explanation(of: refused).contains("Privacy & Security"))

        let wrapped = NSError(
            domain: NSCocoaErrorDomain,
            code: NSFileWriteUnknownError,
            userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))]
        )
        #expect(SyncController.explanation(of: wrapped).contains("Privacy & Security"))

        let other = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)
        #expect(!SyncController.explanation(of: other).contains("Privacy & Security"))
    }

    @Test func statusMessages() {
        #expect(SyncStatus.off.message == nil)
        #expect(SyncStatus.waiting(1).message == "Waiting for 1 item to arrive from iCloud.")
        #expect(SyncStatus.waiting(3).message == "Waiting for 3 items to arrive from iCloud.")
        #expect(SyncStatus.failed("Disk full.").message == "Sync is not working: Disk full.")
        #expect(SyncStatus.failed("x").isProblem)
        #expect(!SyncStatus.upToDate(Date()).isProblem)
    }

    @Test("The Preferences window shows the status under the switch while sync is on")
    func preferencesShowTheStatus() async throws {
        let fixture = SettingsFixture()
        let status = SyncStatusModel()
        let controller = PreferencesWindowController(
            settings: fixture.settings,
            hotKeys: nil,
            loginItem: FakeLoginItem(),
            syncStatus: status
        )
        let content = try #require(controller.window.contentViewController?.view)
        controller.window.layoutIfNeeded()
        let heightOff = content.fittingSize.height

        // A status is not shown while sync is off.
        status.status = .unavailable
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(content.fittingSize.height == heightOff)

        fixture.settings.syncEnabled = true
        #expect(await waitUntil { content.fittingSize.height > heightOff })
        #expect(content.fittingSize.width == PreferencesView.width)
    }
}
