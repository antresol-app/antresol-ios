import CoreGraphics
import Testing
import VaultCore
@testable import VaultUI

/// What the timeline's callout says while a book's scrubber is held.
@MainActor struct ScrubTitleTests {
    static let chapters = [BookChapter(idx: 0, title: "Eighty-four days", fileId: 1, startMs: 0, endMs: 60_000),
                           BookChapter(idx: 1, title: "", fileId: 1, startMs: 60_000, endMs: 120_000),
                           BookChapter(idx: 2, title: "02_Starik_i_more", fileId: 1, startMs: 120_000, endMs: 180_000)]

    @Test func theChapterUnderTheFinger() {
        #expect(BookChapterText.scrubTitle(Self.chapters, at: 30) == "Eighty-four days")
        // a file name is the server's title: shown as it is
        #expect(BookChapterText.scrubTitle(Self.chapters, at: 150) == "02_Starik_i_more")
    }

    @Test func aChapterWithoutATitleIsItsPartNumber() {
        #expect(BookChapterText.scrubTitle(Self.chapters, at: 70) == L10n.partNumber(2))
        #expect(L10n.partNumber(2).hasSuffix(" 2"))
    }

    @Test func theEndsBelongToTheFirstAndLastChapters() {
        #expect(BookChapterText.scrubTitle(Self.chapters, at: 0) == "Eighty-four days")
        #expect(BookChapterText.scrubTitle(Self.chapters, at: 999) == "02_Starik_i_more")
    }

    @Test func noChaptersNoTitle() {
        #expect(BookChapterText.scrubTitle([], at: 5) == nil)
    }
}

/// Where the callout stands over a 345 pt track it may overhang by 16 pt.
struct ScrubCalloutPlacementTests {
    private func place(_ thumb: CGFloat, width: CGFloat = 200) -> ScrubCalloutPlacement {
        ScrubCalloutPlacement(thumb: thumb, width: width, track: 345, outset: 16, tailInset: 8)
    }

    @Test func itIsCentredOnTheThumb() {
        #expect(place(170).x == 70)
        #expect(place(170).tail == 100)
    }

    @Test func itStopsAtTheLeadingEdge() {
        #expect(place(20).x == -16)
        #expect(place(20).tail == 36)
    }

    @Test func itStopsAtTheTrailingEdge() {
        #expect(place(330).x == 161)
        #expect(place(330).tail == 169)
        #expect(place(345).tail == 184)
    }

    /// The body stops at the edge; the pointer goes on with the thumb.
    @Test func thePointerStaysOnTheThumbAtBothEnds() {
        for thumb in [CGFloat(0), 4, 20, 341, 345] {
            let p = place(thumb)
            #expect(p.x + p.tail == thumb, "thumb \(thumb)")
        }
    }

    @Test func thePointerNeverLeavesTheBody() {
        #expect(place(-40).tail == 8)
        #expect(place(400).tail == 192)
    }

    @Test func aCalloutAsWideAsTheRoomStartsAtItsEdge() {
        #expect(place(300, width: 377).x == -16)
    }
}
