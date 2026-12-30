import Foundation
import Testing
@testable import VaultCore

@Suite struct ReadingProgressPolicyTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let a = ReadingPosition(locator: "epubcfi(/6/2!/4/2)", fraction: 0)
    private let b = ReadingPosition(locator: "epubcfi(/6/4!/4/2)", fraction: 0.5)
    private let c = ReadingPosition(locator: "epubcfi(/6/6!/4/2)", fraction: 0.7)

    @Test func policyNoResaveOnOpen() {
        var p = ReadingProgressPolicy()
        p.opened(a)
        #expect(p.nextDue == nil)
        #expect(p.due(now: t0.addingTimeInterval(60)) == nil)
        #expect(p.flush(now: t0.addingTimeInterval(60)) == nil)
        #expect(p.current == a)
    }

    @Test func policyDebounce2s() {
        var p = ReadingProgressPolicy()
        p.opened(a)
        p.moved(b, now: t0)
        #expect(p.nextDue == t0.addingTimeInterval(2))
        #expect(p.due(now: t0.addingTimeInterval(1.9)) == nil)
        // another move restarts the wait
        p.moved(c, now: t0.addingTimeInterval(1.5))
        #expect(p.due(now: t0.addingTimeInterval(2.1)) == nil)
        #expect(p.due(now: t0.addingTimeInterval(3.5)) == c)
        // saved once
        #expect(p.due(now: t0.addingTimeInterval(10)) == nil)
        #expect(p.nextDue == nil)
    }

    @Test func policyFlushOnClose() {
        var p = ReadingProgressPolicy()
        p.opened(a)
        p.moved(b, now: t0)
        #expect(p.flush(now: t0.addingTimeInterval(0.3)) == b)
        #expect(p.flush(now: t0.addingTimeInterval(0.4)) == nil)
        #expect(p.due(now: t0.addingTimeInterval(5)) == nil)
    }

    @Test func policyErrorAfterTwoFailures() {
        var p = ReadingProgressPolicy()
        p.opened(a)
        #expect(p.saved(ok: false) == nil)
        #expect(p.saved(ok: false) == .saveFailed)
        #expect(p.failing)
        // the note stays until a save goes through
        #expect(p.saved(ok: false) == nil)
        #expect(p.saved(ok: true) == .saveRecovered)
        #expect(!p.failing)
        #expect(p.saved(ok: false) == nil)
    }
}
