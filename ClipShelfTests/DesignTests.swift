import AppKit
import Testing
@testable import ClipShelf

@Suite("Card caption")
struct CardCaptionTests {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func item(
        kind: ClipKind = .text,
        preview: String = "hello",
        secondsAgo: TimeInterval = 0,
        app: String? = "Notes",
        isRemote: Bool = false,
        imageSize: (Int, Int)? = nil
    ) -> ClipSummary {
        let date = now.addingTimeInterval(-secondsAgo)
        return ClipSummary(
            id: 1,
            kind: kind,
            preview: preview,
            createdAt: date,
            lastUsedAt: date,
            sourceBundleID: nil,
            sourceAppName: app,
            isRemote: isRemote,
            isFavorite: false,
            hasRichText: false,
            byteSize: 5,
            imageFile: nil,
            imageWidth: imageSize?.0,
            imageHeight: imageSize?.1
        )
    }

    /// The caption without the invisible mark that fixes its direction.
    private func caption(_ item: ClipSummary) -> String {
        CardCaption.text(for: item, now: now).replacingOccurrences(of: "\u{200E}", with: "")
    }

    private static let ages: [(Double, String)] = [
        (0, "now"), (59, "now"), (60, "1m"), (3_540, "59m"),
        (3_600, "1h"), (82_800, "23h"),
        (86_400, "1d"), (518_400, "6d"),
        (604_800, "1w"), (2_937_600, "4w"),
        (3_024_000, "1mo"), (17_280_000, "6mo"),
        (31_536_000, "1y"), (69_120_000, "2y"),
    ]

    @Test(arguments: ages)
    func ageIsShort(secondsAgo: Double, expected: String) {
        #expect(CardCaption.age(from: now.addingTimeInterval(-secondsAgo), to: now) == expected)
    }

    @Test func aClockThatWentBackwardsStillReadsNow() {
        #expect(CardCaption.age(from: now.addingTimeInterval(500), to: now) == "now")
    }

    @Test func namesTheAppAndTheAge() {
        #expect(caption(item(secondsAgo: 300)) == "Notes · 5m")
    }

    @Test func withoutAnAppOnlyTheAgeIsShown() {
        #expect(caption(item(secondsAgo: 7_200, app: nil)) == "2h")
        #expect(caption(item(secondsAgo: 7_200, app: "")) == "2h")
    }

    @Test func universalClipboardItemsNameNoApp() {
        #expect(caption(item(app: "Notes", isRemote: true)) == "Another device · now")
    }

    @Test func imagesShowTheirSize() {
        let image = item(kind: .image, preview: "", secondsAgo: 86_400, app: "Preview", imageSize: (1_600, 500))
        #expect(caption(image) == "Preview · 1d · 1600 × 500")
    }

    @Test func severalFilesAreCounted() {
        let one = item(kind: .file, preview: "/tmp/a.pdf", app: "Finder")
        let two = item(kind: .file, preview: "/tmp/a.pdf\n/tmp/b.png", app: "Finder")
        #expect(caption(one) == "Finder · now")
        #expect(caption(two) == "Finder · now · 2 files")
    }

    @Test func keepsItsOrderNextToARightToLeftAppName() {
        #expect(CardCaption.text(for: item(app: "یادداشت‌ها"), now: now).hasPrefix("\u{200E}"))
    }
}

@Suite("Header design")
@MainActor
struct HeaderDesignTests {
    /// A color as it is drawn in the given appearance.
    private func resolved(_ color: NSColor?, in name: NSAppearance.Name) throws -> NSColor {
        var result: NSColor?
        try #require(NSAppearance(named: name)).performAsCurrentDrawingAppearance {
            result = color?.usingColorSpace(.sRGB)
        }
        return try #require(result)
    }

    @Test func theClearButtonAppearsOnlyWithSearchText() {
        let header = HeaderBar()
        #expect(header.clearButton.isHidden)

        header.setSearchText("invoice")
        #expect(!header.clearButton.isHidden)

        var reported: [String] = []
        header.onSearchChange = { reported.append($0) }
        header.clearButton.performClick(nil)
        #expect(header.searchText.isEmpty)
        #expect(header.clearButton.isHidden)
        #expect(reported == [""])
    }

    @Test func theClearButtonIsNamedAndStaysOutOfTheTabLoop() {
        let header = HeaderBar()
        #expect(header.clearButton.accessibilityLabel() == "Clear Search")
        #expect(header.clearButton.refusesFirstResponder)
    }

    @Test func theSearchFieldLinesUpWithTheCards() {
        let header = HeaderBar(frame: NSRect(x: 0, y: 0, width: PanelMetrics.panelWidth, height: PanelMetrics.headerHeight))
        header.layoutSubtreeIfNeeded()
        // The gear's glyph is centered in a button wider than it is.
        #expect(header.menuButton.frame.maxX == PanelMetrics.panelWidth - PanelMetrics.cardLeading + 3)
        #expect(header.searchField.frame.minX > PanelMetrics.cardLeading)
        #expect(header.clearButton.frame.maxX < header.favoritesButton.frame.minX)
    }

    @Test("While Favorites is showing, the star is gold on a gold wash")
    func favoritesStarTurnsGold() throws {
        let header = HeaderBar()
        #expect(header.favoritesButton.activeBackgroundColor == nil)

        header.isShowingFavorites = true
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let tint = try resolved(header.favoritesButton.contentTintColor, in: appearance)
            #expect(tint.redComponent > 0.9)
            #expect(tint.blueComponent < 0.3)
            #expect(tint.alphaComponent == 1)
        }
        #expect(header.favoritesButton.activeBackgroundColor != nil)

        header.isShowingFavorites = false
        #expect(header.favoritesButton.activeBackgroundColor == nil)
        #expect(try resolved(header.favoritesButton.contentTintColor, in: .aqua).redComponent < 0.1)
    }

    @Test func goldIsDarkerOnLightSurfacesAndDarkerStillAtIncreasedContrast() throws {
        func brightness(_ color: NSColor) throws -> CGFloat {
            let rgb = try #require(color.usingColorSpace(.sRGB))
            return 0.2126 * rgb.redComponent + 0.7152 * rgb.greenComponent + 0.0722 * rgb.blueComponent
        }
        let onDark = try brightness(FavoriteTint.color(onDark: true))
        let onLight = try brightness(FavoriteTint.color(onDark: false))
        let onLightStrong = try brightness(FavoriteTint.color(onDark: false, increasedContrast: true))
        #expect(onDark > onLight)
        #expect(onLight > onLightStrong)
    }
}

@Suite("Panel design")
struct PanelDesignTests {
    @Test func cardsAreCentered() {
        let trailing = PanelMetrics.panelWidth - PanelMetrics.cardLeading - PanelMetrics.cardSize.width
        #expect(PanelMetrics.cardLeading == trailing)
    }
}
