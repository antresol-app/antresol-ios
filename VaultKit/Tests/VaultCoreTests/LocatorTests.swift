import Testing
@testable import VaultCore

@Suite struct LocatorTests {
    @Test func locatorPage() {
        #expect(Locator.page(12) == "page:12")
        #expect(Locator.parsePage("page:12") == 12)
        #expect(Locator.parsePage(Locator.page(1)) == 1)
        #expect(Locator.parsePage("epubcfi(/6/4!/4/2/1:0)") == nil)
        #expect(Locator.parsePage("page:0") == nil)
        #expect(Locator.parsePage("page:-3") == nil)
        #expect(Locator.parsePage("page:") == nil)
        #expect(Locator.parsePage("page:2x") == nil)
    }

    @Test func cfiStartOfRange() {
        #expect(Locator.cfiStart("epubcfi(/6/2!/4,/2,/6/1:43)") == "epubcfi(/6/2!/4/2)")
        #expect(Locator.cfiStart("epubcfi(/6/4!/4/2/1:0)") == "epubcfi(/6/4!/4/2/1:0)")
        #expect(Locator.cfiStart("page:3") == "page:3")
    }

    @Test func samePlaceAtDifferentPrecision() {
        #expect(Locator.samePlace("epubcfi(/6/2!/4)", "epubcfi(/6/2!/4/2)"))
        #expect(Locator.samePlace("epubcfi(/6/2!/4/2)", "epubcfi(/6/2!/4)"))
        #expect(Locator.samePlace("epubcfi(/6/2!/4/2)", "epubcfi(/6/2!/4/2)"))
        #expect(!Locator.samePlace("epubcfi(/6/2!/4/2)", "epubcfi(/6/2!/4/20)"))
        #expect(!Locator.samePlace("epubcfi(/6/2!/4/2/1:0)", "epubcfi(/6/2!/4/2/1:500)"))
        #expect(!Locator.samePlace("epubcfi(/6/2!/4/2)", "epubcfi(/6/4!/4/2)"))
    }

    @Test func rangeOrPoint() {
        #expect(Locator.isRange("epubcfi(/6/2!/4,/2,/6/1:43)"))
        #expect(!Locator.isRange("epubcfi(/6/2!/4)"))
        #expect(!Locator.isRange("page:3"))
    }
}

@Suite struct PdfFractionTests {
    @Test func pdfFraction() {
        // the pages passed; the whole document only at its end (web PdfReader.tsx:67)
        #expect(Locator.pdfFraction(page: 1, total: 10, atEnd: false) == 0)
        #expect(Locator.pdfFraction(page: 6, total: 10, atEnd: false) == 0.5)
        #expect(Locator.pdfFraction(page: 10, total: 10, atEnd: true) == 1)
        #expect(Locator.pdfFraction(page: 1, total: 0, atEnd: false) == 0)
    }
}
