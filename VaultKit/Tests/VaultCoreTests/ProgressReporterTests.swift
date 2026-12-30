import Foundation
import Testing
@testable import VaultCore

@Suite struct ProgressReporterTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }

    @Test func reporterTenSeconds() throws {
        var r = ProgressReporter(durationSec: 600)
        #expect(r.tick(positionSec: 100, playing: true, now: at(0)) == nil)
        #expect(r.tick(positionSec: 105, playing: true, now: at(5)) == nil)
        let event = r.tick(positionSec: 110, playing: true, now: at(10))
        let e = try #require(event)
        #expect(e.positionMs == 110_000)
        #expect(e.durationMs == 600_000)
        #expect(e.at == at(10))
        #expect(!e.isFinal)
        #expect(r.tick(positionSec: 115, playing: true, now: at(15)) == nil)
        #expect(r.tick(positionSec: 120, playing: true, now: at(20))?.positionMs == 120_000)
        // not playing: nothing, however long
        #expect(r.tick(positionSec: 130, playing: false, now: at(60)) == nil)
    }

    @Test func reporterSkipsSmallMoves() {
        var r = ProgressReporter(durationSec: 600)
        _ = r.tick(positionSec: 100, playing: true, now: at(0))
        #expect(r.tick(positionSec: 100, playing: true, now: at(10)) != nil)
        // buffering: the position moved 0.3 s in 10 s
        #expect(r.tick(positionSec: 100.3, playing: true, now: at(20)) == nil)
        // the next beat is 10 s later, as on the web
        #expect(r.tick(positionSec: 100.6, playing: true, now: at(21)) == nil)
        #expect(r.tick(positionSec: 100.6, playing: true, now: at(30))?.positionMs == 100_600)
    }

    @Test func reporterPauseEmits() throws {
        var r = ProgressReporter(durationSec: 600)
        let event = r.pause(positionSec: 42, now: at(1))
        let e = try #require(event)
        #expect(e.positionMs == 42_000)
        #expect(r.pause(positionSec: 42, now: at(2)) == nil)
        #expect(r.background(positionSec: 42, now: at(3)) == nil)
        #expect(r.background(positionSec: 50, now: at(4))?.positionMs == 50_000)
        // nothing to save at 0
        var fresh = ProgressReporter(durationSec: 600)
        #expect(fresh.pause(positionSec: 0, now: at(0)) == nil)
    }

    @Test func reporterFinalOnce() throws {
        var r = ProgressReporter(durationSec: 600)
        _ = r.pause(positionSec: 42, now: at(1))
        // close always sends, even at the last saved position
        let event = r.close(positionSec: 42, now: at(2))
        let e = try #require(event)
        #expect(e.isFinal)
        #expect(e.positionMs == 42_000)
        #expect(r.tick(positionSec: 60, playing: true, now: at(30)) == nil)
        #expect(r.pause(positionSec: 61, now: at(31)) == nil)
        #expect(r.background(positionSec: 62, now: at(32)) == nil)
        #expect(r.close(positionSec: 63, now: at(33)) == nil)
        #expect(r.finished(now: at(34)) == nil)
    }

    @Test func reporterFinishedSendsDuration() throws {
        var r = ProgressReporter(durationSec: 5400.5)
        let event = r.finished(now: at(9))
        let e = try #require(event)
        #expect(e.positionMs == e.durationMs)
        #expect(e.durationMs == 5_400_500)
        #expect(e.isFinal)
        #expect(r.close(positionSec: 5400, now: at(10)) == nil)
    }

    @Test func reporterNoDurationNoEvents() {
        var r = ProgressReporter(durationSec: 0)
        _ = r.tick(positionSec: 1, playing: true, now: at(0))
        #expect(r.tick(positionSec: 20, playing: true, now: at(20)) == nil)
        #expect(r.pause(positionSec: 20, now: at(21)) == nil)
        #expect(r.close(positionSec: 20, now: at(22)) == nil)
    }

    @Test func pendingFromEvent() {
        let e = ProgressEvent(positionMs: 1, durationMs: 2, at: at(0), isFinal: false)
        let p = PendingProgress(event: e, itemId: 3, userId: 4)
        #expect(p == PendingProgress(itemId: 3, userId: 4, at: at(0), positionMs: 1, durationMs: 2))
    }
}
