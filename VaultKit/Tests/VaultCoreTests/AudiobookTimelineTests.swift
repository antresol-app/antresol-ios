import Foundation
import Testing
@testable import VaultCore

@Suite struct AudiobookTimelineTests {
    private func book() throws -> BookDetail {
        try APIClient.decoder.decode(BookDetail.self, from: fixture("audiobook"))
    }

    @Test func timelineLocateAcrossFiles() throws {
        let t = AudiobookTimeline(parts: [(fileId: 1, durationMs: 3_600_000), (fileId: 2, durationMs: 1_800_000), (fileId: 3, durationMs: 600_000)], chapters: [])
        #expect(t.totalMs == 6_000_000)
        #expect(t.locate(0) == (part: 0, offsetMs: 0))
        #expect(t.locate(3_599_999) == (part: 0, offsetMs: 3_599_999))
        #expect(t.locate(3_600_000) == (part: 1, offsetMs: 0))
        #expect(t.locate(3_700_000) == (part: 1, offsetMs: 100_000))
        #expect(t.locate(5_500_000) == (part: 2, offsetMs: 100_000))
        #expect(t.locate(9_000_000) == (part: 2, offsetMs: 600_000)) // clamped to the end
        #expect(t.locate(-5) == (part: 0, offsetMs: 0))
        #expect(t.absolute(part: 1, offsetMs: 100_000) == 3_700_000)
        #expect(t.absolute(part: 2, offsetMs: 0) == 5_400_000)
        // a part without a known duration is skipped (except the last one)
        let gap = AudiobookTimeline(parts: [(fileId: 1, durationMs: 1000), (fileId: 2, durationMs: 0), (fileId: 3, durationMs: 1000)], chapters: [])
        #expect(gap.locate(1000) == (part: 2, offsetMs: 0))
        let fromBook = AudiobookTimeline(book: try book())
        #expect(fromBook.parts.map(\.fileId) == [12, 13])
        #expect(fromBook.locate(9000) == (part: 1, offsetMs: 1000))
    }

    @Test func timelineChapterAt() throws {
        let t = AudiobookTimeline(book: try book())
        #expect(t.chapter(at: 0)?.title == "Part 1 Chapter 1")
        #expect(t.chapter(at: 3998)?.title == "Part 1 Chapter 1")
        #expect(t.chapter(at: 3999)?.title == "Part 1 Chapter 2") // 1 ms slack, like the web
        #expect(t.chapter(at: 4000)?.title == "Part 1 Chapter 2")
        #expect(t.chapter(at: 12_500)?.title == "Part 2 Chapter 2")
        #expect(t.chapter(at: 99_000)?.title == "Part 2 Chapter 2")
        #expect(t.chapterIndex(at: 8000) == 2)
        #expect(AudiobookTimeline(parts: [(fileId: 1, durationMs: 1000)], chapters: []).chapter(at: 10) == nil)
    }

    @Test func startActionRules() {
        let t = AudiobookTimeline(parts: [(fileId: 1, durationMs: 3_600_000), (fileId: 2, durationMs: 3_600_000)], chapters: [])
        func progress(_ pos: Int64, finished: Bool = false) -> BookProgress {
            BookProgress(fraction: Double(pos) / 7_200_000, locator: nil, positionMs: pos, durationMs: 7_200_000, finished: finished)
        }
        #expect(t.startAction(progress: nil) == .listen)
        #expect(t.startAction(progress: progress(0)) == .listen)
        #expect(t.startAction(progress: progress(7_056_000, finished: true)) == .restart) // 98 %
        #expect(t.startAction(progress: progress(7_175_000)) == .restart) // the last 30 s
        #expect(t.startAction(progress: progress(3_600_000)) == .resume(remainingMs: 3_600_000)) // 50 %
        // finished long before the end (the old 92 % rule): still a place to continue from
        #expect(t.startAction(progress: progress(6_624_000, finished: true)) == .resume(remainingMs: 576_000))
        #expect(t.startAction(progress: progress(0, finished: true)) == .restart)
    }
}
