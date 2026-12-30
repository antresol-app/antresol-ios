import Foundation
import Testing
@testable import VaultCore

@Suite struct SleepTimerTests {
    @Test func sleepMinutes() {
        let now = Date()
        let t = SleepTimer(.minutes(15), now: now)
        #expect(t.remaining(now: now, positionMs: 0, chapterEndMs: nil) == 900)
        #expect(t.remaining(now: now.addingTimeInterval(899), positionMs: 0, chapterEndMs: nil) == 1)
        #expect(t.remaining(now: now.addingTimeInterval(1000), positionMs: 0, chapterEndMs: nil) == 0)
        #expect(SleepTimer(.off, now: now).remaining(now: now, positionMs: 0, chapterEndMs: 10) == nil)
        #expect(SleepOption.all == [.endOfChapter, .minutes(60), .minutes(45), .minutes(30), .minutes(15), .minutes(10), .minutes(5), .off])
    }

    @Test func sleepEndOfChapter() {
        let now = Date()
        let t = SleepTimer(.endOfChapter, now: now)
        // listening time to the chapter's end, whatever the clock says
        #expect(t.remaining(now: now.addingTimeInterval(5000), positionMs: 100_000, chapterEndMs: 160_000) == 60)
        #expect(t.remaining(now: now, positionMs: 100_000, chapterEndMs: 160_000, rate: 2) == 30)
        #expect(t.remaining(now: now, positionMs: 170_000, chapterEndMs: 160_000) == 0)
        // no chapter known: the timer cannot run yet
        #expect(t.remaining(now: now, positionMs: 0, chapterEndMs: nil) == nil)
    }

    @Test func sleepFade() {
        #expect(SleepTimer.fadeVolume(remaining: 60) == 1)
        #expect(SleepTimer.fadeVolume(remaining: 10) == 1)
        #expect(SleepTimer.fadeVolume(remaining: 5) == 0.5)
        #expect(SleepTimer.fadeVolume(remaining: 2.5) == 0.25)
        #expect(SleepTimer.fadeVolume(remaining: 0) == 0)
        #expect(SleepTimer.fadeVolume(remaining: -3) == 0)
    }
}
