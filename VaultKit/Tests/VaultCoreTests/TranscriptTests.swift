import Foundation
import Testing
@testable import VaultCore

@Suite struct TranscriptTests {
    private func segment(_ start: Int64, _ end: Int64, _ text: String) -> TranscriptSegment {
        TranscriptSegment(startMs: start, endMs: end, text: text)
    }

    private let chapters = [BookChapter(idx: 0, title: "One", fileId: 1, startMs: 0, endMs: 20_000),
                            BookChapter(idx: 1, title: "Two", fileId: 1, startMs: 20_000, endMs: 40_000)]

    @Test func decodesTheServersShape() throws {
        let json = #"{"language":"ru","segments":[{"startMs":0,"endMs":4200,"text":"Он рыбачил один."}]}"#
        let t = try JSONDecoder().decode(Transcript.self, from: Data(json.utf8))
        #expect(t.language == "ru")
        #expect(t.segments == [segment(0, 4200, "Он рыбачил один.")])
    }

    @Test func joinsSentencesIntoOneParagraph() {
        let p = TranscriptParagraph.build([segment(0, 2000, " First. "), segment(2100, 4000, "Second.")], chapters: [])
        #expect(p.count == 1)
        #expect(p[0].segments.map(\.text) == ["First.", "Second."])
        #expect(p[0].startMs == 0 && p[0].endMs == 4000)
        #expect(p[0].heading == nil)
    }

    @Test func aLongPauseStartsAParagraph() {
        let p = TranscriptParagraph.build([segment(0, 2000, "First."), segment(4000, 5000, "Second.")], chapters: [])
        #expect(p.map(\.startMs) == [0, 4000])
    }

    @Test func aLongParagraphEndsAtASentenceEnd() {
        let long = String(repeating: "a", count: 150)
        let p = TranscriptParagraph.build([segment(0, 1000, long), segment(1000, 2000, long + "."), segment(2000, 3000, "Next.")], chapters: [])
        #expect(p.map { $0.segments.count } == [2, 1])
    }

    @Test func speechWithoutStopsIsStillSplit() {
        let long = String(repeating: "a", count: 200)
        let p = TranscriptParagraph.build((0..<4).map { segment(Int64($0) * 1000, Int64($0 + 1) * 1000, long) }, chapters: [])
        #expect(p.map { $0.segments.count } == [3, 1])
    }

    @Test func aChapterStartsAParagraphUnderItsTitle() {
        let p = TranscriptParagraph.build([segment(0, 2000, "A."), segment(19_000, 20_000, "B."), segment(20_000, 22_000, "C.")],
                                          chapters: chapters)
        #expect(p.map(\.heading) == ["One", nil, "Two"])
        #expect(p.map(\.id) == [0, 1, 2])
    }

    @Test func emptySegmentsAreDropped() {
        #expect(TranscriptParagraph.build([segment(0, 1000, "  ")], chapters: chapters).isEmpty)
    }

    @Test func theParagraphAtATimeIsTheLastOneStarted() {
        let p = TranscriptParagraph.build([segment(1000, 2000, "A."), segment(5000, 6000, "B.")], chapters: [])
        #expect(TranscriptParagraph.index(at: 0, in: p) == nil)
        #expect(TranscriptParagraph.index(at: 999, in: p) == 0)
        #expect(TranscriptParagraph.index(at: 4000, in: p) == 0)
        #expect(TranscriptParagraph.index(at: 5000, in: p) == 1)
    }
}
