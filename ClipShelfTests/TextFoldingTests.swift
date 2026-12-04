import Testing
@testable import ClipShelf

@Suite("Search text folding")
struct TextFoldingTests {
    @Test func foldsCaseAndDiacritics() {
        #expect(TextFolding.fold("Crème BRÛLÉE") == "creme brulee")
        #expect(TextFolding.fold("Ångström") == "angstrom")
    }

    @Test func foldsFullWidthCharacters() {
        #expect(TextFolding.fold("ＡＢＣ１２３") == "abc123")
    }

    @Test func unifiesArabicAndPersianLetterForms() {
        // Arabic yeh and kaf versus their Persian forms.
        #expect(TextFolding.fold("كتابي") == TextFolding.fold("کتابی"))
        // Alef with madda or hamza versus bare alef.
        #expect(TextFolding.fold("آرام") == TextFolding.fold("ارام"))
        #expect(TextFolding.fold("أحمد") == TextFolding.fold("احمد"))
        // Hamza carried on waw or yeh.
        #expect(TextFolding.fold("مسؤول") == TextFolding.fold("مسوول"))
        #expect(TextFolding.fold("مسائل") == TextFolding.fold("مسایل"))
    }

    @Test func ignoresZeroWidthNonJoinerAndHarakat() {
        #expect(TextFolding.fold("می‌خواهم") == TextFolding.fold("میخواهم"))
        #expect(TextFolding.fold("مُحَمَّد") == TextFolding.fold("محمد"))
        #expect(TextFolding.fold("ســـلام") == TextFolding.fold("سلام"))
    }

    @Test func mapsPersianAndArabicDigitsToASCII() {
        #expect(TextFolding.fold("۱۲۳۴۵۶۷۸۹۰") == "1234567890")
        #expect(TextFolding.fold("٠١٢٣٤٥٦٧٨٩") == "0123456789")
    }

    @Test func splitsQueriesIntoFoldedTokens() {
        #expect(TextFolding.searchTokens("  Héllo   WORLD ") == ["hello", "world"])
        #expect(TextFolding.searchTokens("   ").isEmpty)
    }

    @Test func escapesLikeWildcards() {
        #expect(TextFolding.escapeForLike("100%_done\\") == "100\\%\\_done\\\\")
    }

    @Test func capsIndexedLength() {
        let long = String(repeating: "a", count: TextFolding.maxSearchLength + 500)
        #expect(TextFolding.fold(long).count == TextFolding.maxSearchLength)
    }
}
