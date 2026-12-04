import AppKit
import Foundation
import Testing
@testable import ClipShelf

@Suite("Keeping passwords")
struct PasswordTests {
    private static let password = "correct horse battery staple"
    private let manager = SourceApp(bundleID: "com.example.passwords", name: "Passwords")
    private let keeping = CaptureOptions(recordsPasswords: true)

    /// A pasteboard as a password manager leaves it.
    private func concealed(_ text: String? = PasswordTests.password) -> ScratchPasteboard {
        let scratch = ScratchPasteboard()
        if let text {
            scratch.pasteboard.setString(text, forType: .string)
        }
        scratch.pasteboard.setString("", forType: .concealed)
        return scratch
    }

    private func capture(_ scratch: ScratchPasteboard, options: CaptureOptions) -> CaptureResult {
        PasteboardReader.capture(from: scratch.pasteboard, options: options, source: manager)
    }

    private func secretClip() throws -> CapturedClip {
        try #require(capture(concealed(), options: keeping).clip)
    }

    // MARK: Capture

    @Test func passwordsAreNotKeptUnlessTheUserAsks() {
        #expect(!CaptureOptions().recordsPasswords)
        #expect(capture(concealed(), options: CaptureOptions()) == .skipped(.concealed))
    }

    @Test func aPasswordIsKeptAsAHiddenItem() throws {
        let clip = try secretClip()
        #expect(clip.kind == .secret)
        #expect(clip.label == "Password")
        // The characters are in one place only: the format that is pasted.
        #expect(clip.text.isEmpty)
        #expect(clip.representations == [
            CapturedRepresentation(
                itemIndex: 0,
                type: NSPasteboard.PasteboardType.string.rawValue,
                data: Data(Self.password.utf8)
            ),
        ])
        #expect(!clip.hasRichText)
        #expect(clip.richPreview == nil)
        #expect(clip.source == manager)
        #expect(clip.contentHash == ContentHash.secret(Self.password))
        #expect(clip.contentHash != ContentHash.text(Self.password))
    }

    @Test func aPasswordKeepsNoFormattingThatACardCouldDraw() throws {
        let scratch = concealed()
        let attributed = NSAttributedString(string: Self.password, attributes: [.font: NSFont.boldSystemFont(ofSize: 20)])
        let rtf = try #require(attributed.rtf(from: NSRange(location: 0, length: attributed.length)))
        scratch.pasteboard.setData(rtf, forType: .rtf)
        scratch.pasteboard.setString("<b>\(Self.password)</b>", forType: .html)

        let clip = try #require(capture(scratch, options: keeping).clip)
        #expect(clip.kind == .secret)
        #expect(clip.representations.map(\.type) == [NSPasteboard.PasteboardType.string.rawValue])
        #expect(!clip.hasRichText)
        #expect(clip.htmlData == nil)
    }

    @Test func aPasswordManagersOwnMarkCountsToo() throws {
        let scratch = ScratchPasteboard()
        scratch.pasteboard.setString(Self.password, forType: .string)
        scratch.pasteboard.setString("", forType: NSPasteboard.PasteboardType("com.agilebits.onepassword"))

        #expect(capture(scratch, options: CaptureOptions()) == .skipped(.concealed))
        #expect(try #require(capture(scratch, options: keeping).clip).kind == .secret)
    }

    @Test func whatIsOnlyPassingThroughIsStillNotKept() {
        let scratch = concealed()
        scratch.pasteboard.setString("", forType: .transient)
        #expect(capture(scratch, options: keeping) == .skipped(.transient))
    }

    @Test func aSecretThatIsNotTextIsNotKept() {
        let picture = concealed(nil)
        picture.pasteboard.setData(TestImages.png(width: 4, height: 4), forType: .png)
        #expect(capture(picture, options: keeping) == .skipped(.concealed))

        let blank = concealed("   \n")
        #expect(capture(blank, options: keeping) == .skipped(.concealed))
    }

    @Test func aPasswordFromAnotherDeviceNamesNoApp() throws {
        let scratch = concealed()
        scratch.pasteboard.setString("", forType: .remoteClipboard)

        let clip = try #require(capture(scratch, options: keeping).clip)
        #expect(clip.kind == .secret)
        #expect(clip.isRemote)
        #expect(clip.source == nil)

        var withoutUniversalClipboard = keeping
        withoutUniversalClipboard.universalClipboardEnabled = false
        #expect(capture(scratch, options: withoutUniversalClipboard) == .skipped(.universalClipboardDisabled))
    }

    @Test func theSizeLimitApplies() {
        var options = keeping
        options.maxBytes = 8
        #expect(capture(concealed(), options: options) == .skipped(.tooLarge))
    }

    @Test(arguments: [CollectMode.all, .textOnly, .textAndImages])
    func aPasswordIsTextForTheCollectSetting(mode: CollectMode) throws {
        var options = keeping
        options.collectMode = mode
        #expect(try #require(capture(concealed(), options: options).clip).kind == .secret)
    }

    // MARK: Storage

    @Test func theStoredItemShowsAndFindsNothingOfThePassword() throws {
        let fixture = try StoreFixture()
        let id = try fixture.store.save(try secretClip()).id

        let item = try #require(try fixture.store.item(id: id))
        #expect(item.kind == .secret)
        #expect(item.preview == "Password")
        #expect(item.text.isEmpty)
        #expect(!item.searchText.contains("horse"))
        #expect(item.previewRTF == nil)

        // Not found by what it says; found as what it is and where it came from.
        #expect(try fixture.store.summaries(matching: HistoryQuery(search: "horse")).isEmpty)
        #expect(try fixture.store.summaries(matching: HistoryQuery(search: "correct horse battery staple")).isEmpty)
        #expect(try fixture.store.summaries(matching: HistoryQuery(search: "password")).map(\.id) == [id])
        #expect(try fixture.store.summaries(matching: HistoryQuery(search: "passwords")).map(\.id) == [id])
    }

    @Test func copyingTheSamePasswordAgainIsOneItem() throws {
        let fixture = try StoreFixture()
        let first = try fixture.store.save(try secretClip())
        fixture.clock.advance(by: 60)
        let second = try fixture.store.save(try secretClip())

        #expect(second == .movedToTop(first.id))
        #expect(try fixture.store.summaries().count == 1)
    }

    @Test("The same characters copied openly are a different item, and do not uncover the password")
    func openCopyIsSeparate() throws {
        let fixture = try StoreFixture()
        let secretID = try fixture.store.save(try secretClip()).id
        fixture.clock.advance(by: 60)
        let openID = try fixture.store.save(.plainText(Self.password)).id

        #expect(secretID != openID)
        let summaries = try fixture.store.summaries()
        #expect(summaries.map(\.kind) == [.text, .secret])
        #expect(summaries.last?.preview == "Password")
    }

    @Test func itIsAFavoriteAndExpiresLikeAnyOtherItem() throws {
        let fixture = try StoreFixture()
        let kept = try fixture.store.save(try secretClip()).id
        try fixture.store.setFavorite(true, id: kept)
        let other = try #require(capture(concealed("another one"), options: keeping).clip)
        try fixture.store.save(other)

        fixture.clock.advance(by: 3_600)
        #expect(try fixture.store.purgeExpired(olderThan: fixture.clock.date) == 1)
        #expect(try fixture.store.summaries().map(\.id) == [kept])
    }

    // MARK: Pasting it back

    private func restore(_ clip: CapturedClip, plainTextOnly: Bool = false) throws -> ScratchPasteboard {
        let fixture = try StoreFixture()
        let id = try fixture.store.save(clip).id
        let payload = try #require(try fixture.store.payload(for: id))
        let destination = ScratchPasteboard()
        let changeCount = PasteboardWriter.write(payload, plainTextOnly: plainTextOnly, to: destination.pasteboard)
        #expect(changeCount == destination.pasteboard.changeCount)
        return destination
    }

    @Test(arguments: [false, true])
    func itPastesBackAsThePasswordStillMarkedSecret(plainTextOnly: Bool) throws {
        let restored = try restore(try secretClip(), plainTextOnly: plainTextOnly)
        #expect(restored.pasteboard.string(forType: .string) == Self.password)
        #expect(restored.pasteboard.types?.contains(.concealed) == true)

        // So a clipboard tool that does not keep passwords skips it, this
        // one included; and one that keeps them recognises the same item.
        #expect(capture(restored, options: CaptureOptions()) == .skipped(.concealed))
        #expect(try #require(capture(restored, options: keeping).clip).contentHash == ContentHash.secret(Self.password))
    }

    @Test func ordinaryItemsAreNotMarkedSecret() throws {
        let restored = try restore(.plainText("nothing special"))
        #expect(restored.pasteboard.types?.contains(.concealed) == false)
    }

    // MARK: Sync

    @Test func aPasswordNeverLeavesThisMac() throws {
        let pair = SyncPair()
        let secretID = try pair.a.store.save(try secretClip()).id
        try pair.a.store.save(.plainText("ordinary"))

        let sent = try pair.engineA.reconcile(retention: nil)
        #expect(sent.exported == 1)
        #expect(pair.fileNames(in: "items").count == 2)
        let secretHash = ContentHash.secret(Self.password)
        #expect(!pair.fileNames(in: "items").contains { $0.hasPrefix(secretHash) })
        for (_, data) in pair.snapshot() {
            #expect(data.range(of: Data("horse".utf8)) == nil)
        }

        try pair.engineB.reconcile(retention: nil)
        #expect(try pair.b.store.summaries().map(\.kind) == [.text])

        // Deleting it tells the folder nothing either.
        try pair.a.store.delete(id: secretID)
        #expect(try pair.a.store.syncDeletions().isEmpty)
        try pair.engineA.reconcile(retention: nil)
        #expect(pair.fileNames(in: "deleted").isEmpty)
    }

    // MARK: How it is shown

    @Test func itsCardAndVoiceOverSayOnlyWhatItIs() throws {
        let fixture = try StoreFixture()
        try fixture.store.save(try secretClip())
        let summary = try #require(try fixture.store.summaries().first)

        #expect(CardDescription.kindName(for: summary) == "Password")
        #expect(CardDescription.firstWords(of: summary).isEmpty)
        #expect(CardDescription.label(for: summary) == "Password from Passwords")
        #expect(CardCaption.detail(for: summary) == nil)
        #expect(CardCaption.text(for: summary, now: summary.lastUsedAt).contains("Passwords"))
    }

    // MARK: Setting

    @Test func theSettingIsOffUntilTurnedOnAndIsRemembered() {
        let fixture = SettingsFixture()
        #expect(!fixture.settings.recordPasswords)
        #expect(!fixture.settings.captureOptions.recordsPasswords)

        fixture.settings.recordPasswords = true
        #expect(fixture.settings.captureOptions.recordsPasswords)
        #expect(fixture.reloaded().recordPasswords)
    }
}
