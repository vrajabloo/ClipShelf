import AppKit
import Foundation
import Testing
@testable import ClipShelf

@Suite("History store")
struct HistoryStoreTests {
    @Test func storesNewItemsNewestFirst() throws {
        let fixture = try StoreFixture()
        try fixture.store.save(.plainText("first"))
        fixture.clock.advance(by: 1)
        try fixture.store.save(.plainText("second"))

        let summaries = try fixture.store.summaries()
        #expect(summaries.map(\.preview) == ["second", "first"])
        #expect(try fixture.store.count() == 2)
    }

    @Test func recopyingMovesItemToTopInsteadOfDuplicating() throws {
        let fixture = try StoreFixture()
        let first = try fixture.store.save(.plainText("alpha", from: "Notes", bundleID: "com.apple.Notes"))
        fixture.clock.advance(by: 1)
        try fixture.store.save(.plainText("beta"))
        fixture.clock.advance(by: 1)
        let again = try fixture.store.save(.plainText("alpha", from: "Safari", bundleID: "com.apple.Safari"))

        #expect(first == .inserted(first.id))
        #expect(again == .movedToTop(first.id))

        let summaries = try fixture.store.summaries()
        #expect(summaries.map(\.preview) == ["alpha", "beta"])
        // The newest copy's source app is the one recorded.
        #expect(summaries.first?.sourceAppName == "Safari")
        #expect(summaries.first?.sourceBundleID == "com.apple.Safari")
    }

    @Test func recopyingKeepsFavoriteStateAndCreationDate() throws {
        let fixture = try StoreFixture()
        let id = try fixture.store.save(.plainText("keep me")).id
        let created = fixture.clock.date
        try fixture.store.setFavorite(true, id: id)

        fixture.clock.advance(by: 60)
        try fixture.store.save(.plainText("keep me"))

        let item = try #require(try fixture.store.item(id: id))
        #expect(item.isFavorite)
        #expect(abs(item.createdAt.timeIntervalSince(created)) < 0.01)
        #expect(abs(item.lastUsedAt.timeIntervalSince(fixture.clock.date)) < 0.01)
    }

    @Test func retentionRemovesOldItemsButNeverFavorites() throws {
        let fixture = try StoreFixture()
        let oldID = try fixture.store.save(.plainText("old")).id
        let oldFavoriteID = try fixture.store.save(.plainText("old favorite")).id
        try fixture.store.setFavorite(true, id: oldFavoriteID)

        fixture.clock.advance(by: 40 * 24 * 60 * 60)
        let recentID = try fixture.store.save(.plainText("recent")).id

        let cutoff = fixture.clock.date.addingTimeInterval(-30 * 24 * 60 * 60)
        let removed = try fixture.store.purgeExpired(olderThan: cutoff)

        #expect(removed == 1)
        #expect(try fixture.store.item(id: oldID) == nil)
        #expect(try fixture.store.item(id: oldFavoriteID) != nil)
        #expect(try fixture.store.item(id: recentID) != nil)
    }

    @Test func retentionCountsFromLastUseNotFirstCopy() throws {
        let fixture = try StoreFixture()
        let id = try fixture.store.save(.plainText("reused")).id
        fixture.clock.advance(by: 40 * 24 * 60 * 60)
        try fixture.store.save(.plainText("reused"))

        let cutoff = fixture.clock.date.addingTimeInterval(-30 * 24 * 60 * 60)
        #expect(try fixture.store.purgeExpired(olderThan: cutoff) == 0)
        #expect(try fixture.store.item(id: id) != nil)
    }

    @Test func clearHistoryKeepsFavorites() throws {
        let fixture = try StoreFixture()
        try fixture.store.save(.plainText("one"))
        try fixture.store.save(.plainText("two"))
        let favoriteID = try fixture.store.save(.plainText("starred")).id
        try fixture.store.setFavorite(true, id: favoriteID)

        #expect(try fixture.store.clearHistory() == 2)
        #expect(try fixture.store.summaries().map(\.id) == [favoriteID])
    }

    @Test func favoritesFilter() throws {
        let fixture = try StoreFixture()
        try fixture.store.save(.plainText("plain"))
        let favoriteID = try fixture.store.save(.plainText("starred")).id
        try fixture.store.setFavorite(true, id: favoriteID)

        let favorites = try fixture.store.summaries(matching: HistoryQuery(favoritesOnly: true))
        #expect(favorites.map(\.id) == [favoriteID])
        #expect(try fixture.store.count(favoritesOnly: true) == 1)

        try fixture.store.setFavorite(false, id: favoriteID)
        #expect(try fixture.store.summaries(matching: HistoryQuery(favoritesOnly: true)).isEmpty)
    }

    @Test func searchIsCaseAndDiacriticInsensitive() throws {
        let fixture = try StoreFixture()
        try fixture.store.save(.plainText("Crème brûlée recipe"))
        try fixture.store.save(.plainText("Shopping list"))

        func hits(_ search: String) throws -> [String] {
            try fixture.store.summaries(matching: HistoryQuery(search: search)).map(\.preview)
        }
        #expect(try hits("CREME") == ["Crème brûlée recipe"])
        #expect(try hits("brulee") == ["Crème brûlée recipe"])
        #expect(try hits("nothing here").isEmpty)
    }

    @Test func searchMatchesPersianSpellingVariants() throws {
        let fixture = try StoreFixture()
        try fixture.store.save(.plainText("می‌خواهم یک کتاب بخرم"))

        func hitCount(_ search: String) throws -> Int {
            try fixture.store.summaries(matching: HistoryQuery(search: search)).count
        }
        #expect(try hitCount("میخواهم") == 1)
        // Typed with Arabic kaf and yeh.
        #expect(try hitCount("كتاب") == 1)
        #expect(try hitCount("يک") == 1)
    }

    @Test func searchMatchesSourceAppNameAndCombinesTokens() throws {
        let fixture = try StoreFixture()
        try fixture.store.save(.plainText("https://example.com/amazon", from: "Google Chrome", bundleID: "com.google.Chrome"))
        try fixture.store.save(.plainText("amazon wishlist", from: "Notes", bundleID: "com.apple.Notes"))

        func hits(_ search: String) throws -> [String] {
            try fixture.store.summaries(matching: HistoryQuery(search: search)).map(\.preview)
        }
        #expect(try hits("chrome") == ["https://example.com/amazon"])
        #expect(try hits("amazon").count == 2)
        #expect(try hits("amazon notes") == ["amazon wishlist"])
    }

    @Test func searchTreatsLikeWildcardsLiterally() throws {
        let fixture = try StoreFixture()
        try fixture.store.save(.plainText("100% done"))
        try fixture.store.save(.plainText("1000 done"))
        try fixture.store.save(.plainText("snake_case"))
        try fixture.store.save(.plainText("snakeXcase"))

        func hits(_ search: String) throws -> [String] {
            try fixture.store.summaries(matching: HistoryQuery(search: search)).map(\.preview)
        }
        #expect(try hits("100%") == ["100% done"])
        #expect(try hits("snake_") == ["snake_case"])
    }

    @Test func limitIsApplied() throws {
        let fixture = try StoreFixture()
        for index in 0..<5 {
            try fixture.store.save(.plainText("item \(index)"))
            fixture.clock.advance(by: 1)
        }
        let limited = try fixture.store.summaries(matching: HistoryQuery(limit: 2))
        #expect(limited.map(\.preview) == ["item 4", "item 3"])
    }

    @Test func touchMovesItemToTop() throws {
        let fixture = try StoreFixture()
        let firstID = try fixture.store.save(.plainText("first")).id
        fixture.clock.advance(by: 1)
        try fixture.store.save(.plainText("second"))
        fixture.clock.advance(by: 1)

        try fixture.store.touch(id: firstID)
        #expect(try fixture.store.summaries().map(\.preview) == ["first", "second"])
    }

    @Test func previewIsTruncatedButFullTextIsKept() throws {
        let fixture = try StoreFixture()
        let long = String(repeating: "x", count: ClipItem.previewLength + 1_000)
        let id = try fixture.store.save(.plainText(long)).id

        let summary = try #require(try fixture.store.summaries().first)
        #expect(summary.preview.count == ClipItem.previewLength)
        #expect(try fixture.store.item(id: id)?.text == long)
    }

    @Test func imagesAreStoredAsFilesAndRemovedWithTheirItem() throws {
        let fixture = try StoreFixture()
        let png = TestImages.png(width: 8, height: 6)
        let clip = CapturedClip(
            kind: .image,
            text: "",
            representations: [],
            image: CapturedImage(data: png, type: "public.png", fileExtension: "png", width: 8, height: 6),
            hasRichText: false,
            isRemote: false,
            source: nil,
            byteSize: png.count,
            contentHash: ContentHash.image(png)
        )
        let id = try fixture.store.save(clip).id

        let item = try #require(try fixture.store.item(id: id))
        let fileName = try #require(item.imageFile)
        #expect(fileName.hasSuffix(".png"))
        #expect(item.imageWidth == 8 && item.imageHeight == 6)
        #expect(try fixture.store.images.data(for: fileName) == png)
        #expect(try fixture.store.payload(for: id)?.imageData == png)

        // Copying the same image again reuses the row and its file.
        #expect(try fixture.store.save(clip) == .movedToTop(id))
        #expect(fixture.store.images.allFileNames() == [fileName])

        try fixture.store.delete(id: id)
        #expect(fixture.store.images.allFileNames().isEmpty)
    }

    @Test func orphanedImageFilesAreSweptAway() throws {
        let fixture = try StoreFixture()
        let orphan = try fixture.store.images.write(Data([1, 2, 3]), fileExtension: "png")
        #expect(fixture.store.images.allFileNames() == [orphan])

        try fixture.store.removeOrphanedImages()
        #expect(fixture.store.images.allFileNames().isEmpty)
    }

    @Test func deletingAnItemRemovesItsRepresentations() throws {
        let fixture = try StoreFixture()
        let id = try fixture.store.save(.plainText("gone soon")).id
        #expect(try fixture.store.representations(for: id).count == 1)

        try fixture.store.delete(id: id)
        #expect(try fixture.store.representations(for: id).isEmpty)
        #expect(try fixture.store.payload(for: id) == nil)
    }

    @Test func historySurvivesReopeningTheDatabase() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClipShelfTests-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        do {
            let store = try HistoryStore(directory: directory)
            try store.save(.plainText("persisted"))
        }
        let reopened = try HistoryStore(directory: directory)
        #expect(try reopened.summaries().map(\.preview) == ["persisted"])
    }

    @Test func storageFolderIsPrivateToTheUser() throws {
        let fixture = try StoreFixture()
        let attributes = try FileManager.default.attributesOfItem(atPath: fixture.directory.path)
        let permissions = try #require(attributes[.posixPermissions] as? NSNumber)
        #expect(permissions.intValue == 0o700)
    }
}
