import Foundation
import Testing
@testable import VaultCore

/// The rules of web skipSegments.test.ts and skipControls.test.tsx.
@Suite struct SkipSegmentsTests {
    private let t0 = Date(timeIntervalSinceReferenceDate: 0)
    private func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }

    @Test func keepsKnownKindsOfThreeSecondsAndMoreInOrder() {
        let segs = SkipSegments.usable([
            PlaySegment(.credits, startSec: 1250, endSec: 1300),
            PlaySegment(.intro, startSec: 89.3, endSec: 120),
            PlaySegment(.recap, startSec: 0, endSec: 2), // under 3 s
            PlaySegment(kind: "preview", startSec: 10, endSec: 30), // unknown kind
        ])
        #expect(segs.map(\.kind) == ["intro", "credits"])
        #expect(SkipSegments.usable(nil).isEmpty)

        #expect(SkipSegments.segment(segs, at: 89) == nil)
        #expect(SkipSegments.segment(segs, at: 89.3)?.known == .intro)
        #expect(SkipSegments.segment(segs, at: 119.9) == nil) // a seek to the end lands just before it
        #expect(SkipSegments.segment(segs, at: 1260)?.known == .credits)
    }

    @Test func tellsASceneAfterTheCredits() {
        #expect(SkipSegments.postCreditsScene(PlaySegment(.credits, startSec: 1200, endSec: 1250), durationSec: 1300))
        #expect(!SkipSegments.postCreditsScene(PlaySegment(.credits, startSec: 1200, endSec: 1290), durationSec: 1300))
        #expect(SkipSegments.creditsToEnd(PlaySegment(.credits, startSec: 1200, endSec: 1300), durationSec: 1300))
        #expect(!SkipSegments.creditsToEnd(PlaySegment(.credits, startSec: 1200, endSec: 1250), durationSec: 1300))
    }

    @Test func countdownAndPillTimes() {
        #expect(SkipSegments.countdown(playedSec: 0) == 0)
        #expect(SkipSegments.countdown(playedSec: 5) == 0.5)
        #expect(SkipSegments.countdown(playedSec: 40) == 1)
        #expect(SkipSegments.countdown(playedSec: -3) == 0)
        #expect(SkipSegments.pillVisible(entered: t0, now: at(7.999), controlsShown: false))
        #expect(!SkipSegments.pillVisible(entered: t0, now: at(8), controlsShown: false))
        #expect(SkipSegments.pillVisible(entered: t0, now: at(60), controlsShown: true))
    }

    @Test func offersSkipIntroInsideTheIntroForEightSecondsAlone() {
        var s = SkipTracker(segments: [PlaySegment(.intro, startSec: 60, endSec: 100)], durationSec: 1300)
        #expect(s.advance(time: 30, now: t0, playing: true, autoSkip: AutoSkip()) == nil)
        #expect(s.pill(time: 30, now: t0, controlsShown: true) == nil)
        _ = s.advance(time: 61, now: at(1), playing: true, autoSkip: AutoSkip())
        let pill = s.pill(time: 61, now: at(1), controlsShown: false)
        #expect(pill == .skip(.intro, to: 100))
        #expect(s.activate(pill!) == .seek(100))
        // 8 s on its own, then only with the controls
        _ = s.advance(time: 69, now: at(9), playing: true, autoSkip: AutoSkip())
        #expect(s.pill(time: 69, now: at(9), controlsShown: false) == nil)
        #expect(s.pill(time: 69, now: at(9), controlsShown: true) == .skip(.intro, to: 100))
        #expect(s.pill(time: 100, now: at(10), controlsShown: true) == nil)
    }

    @Test func ignoresSegmentsUnderThreeSeconds() {
        let s = SkipTracker(segments: [PlaySegment(.intro, startSec: 60, endSec: 62)])
        #expect(s.pill(time: 61, now: t0, controlsShown: true) == nil)
    }

    @Test func autoSkipSkipsOnceWithANoteThatTakesItBack() {
        let auto = AutoSkip(intro: true)
        var s = SkipTracker(segments: [PlaySegment(.intro, startSec: 60, endSec: 100)])
        // paused: nothing is skipped
        #expect(s.advance(time: 60.5, now: t0, playing: false, autoSkip: auto) == nil)
        #expect(s.waitOut(60.5, from: 0, auto: auto) == .seek(100))
        #expect(s.advance(time: 100, now: at(3), playing: true, autoSkip: auto) == nil)
        #expect(s.note(now: at(3))?.kind == .intro)
        #expect(s.undo() == 60)
        #expect(s.note(now: at(3)) == nil)
        // taken back: it plays, the pill is there, no second skip
        #expect(s.waitOut(61, from: 4, auto: auto) == nil)
        #expect(s.pill(time: 61, now: at(6), controlsShown: false) == .skip(.intro, to: 100))
    }

    @Test func noteGoesAfterSixSecondsAndRecapIsNotTheIntro() {
        var s = SkipTracker(segments: [PlaySegment(.recap, startSec: 0, endSec: 40), PlaySegment(.intro, startSec: 40, endSec: 80)])
        let auto = AutoSkip(recap: true)
        #expect(s.waitOut(0, from: 0, auto: auto) == .seek(40))
        // the note stays beside the intro's pill
        #expect(s.advance(time: 40.5, now: at(3), playing: true, autoSkip: auto) == nil)
        #expect(s.note(now: at(3))?.kind == .recap)
        #expect(s.pill(time: 40.5, now: at(3), controlsShown: false) == .skip(.intro, to: 80))
        _ = s.advance(time: 46, now: at(8.5), playing: true, autoSkip: auto)
        #expect(s.note(now: at(8.5)) == nil)
    }

    @Test func nextEpisodeFillsOverTenSecondsThenPlays() {
        var s = SkipTracker(segments: [PlaySegment(.credits, startSec: 1250, endSec: 1300)], durationSec: 1300, hasNext: true)
        #expect(s.tick(1251, now: 0) == nil)
        #expect(s.offersNext(at: 1251))
        #expect(s.pill(time: 1251, now: t0, controlsShown: false) == .next(fill: 0))
        // a tick a second, playing: ten seconds of it fill the pill
        for k in 1..<5 { _ = s.tick(1251 + Double(k), now: Double(k)) }
        #expect(s.tick(1256, now: 5) == nil)
        #expect(s.pill(time: 1256, now: at(5), controlsShown: false) == .next(fill: 0.5))
        for k in 6..<10 { #expect(s.tick(1251 + Double(k), now: Double(k)) == nil) }
        #expect(s.tick(1261, now: 10) == .next)
        // once
        #expect(s.tick(1262, now: 11) == nil)
        #expect(s.activate(.next(fill: 1)) == nil)
    }

    /// tvOS testSeekingForwardInTheCreditsDoesNotSkipTheCountdown
    @Test func seekingForwardInTheCreditsDoesNotSkipTheCountdown() {
        var s = SkipTracker(segments: [PlaySegment(.credits, startSec: 1250, endSec: 1300)], durationSec: 1300, hasNext: true)
        _ = s.tick(1250, now: 0)
        _ = s.tick(1251, now: 1)
        // +30 s, then the position moves on: the fill follows the playing time, not the file's
        #expect(s.tick(1280, now: 1.5) == nil)
        #expect(s.pill(time: 1280, now: at(1.5), controlsShown: false) == .next(fill: 0.15))
        _ = s.tick(1281, now: 2)
        #expect(s.pill(time: 1281, now: at(2), controlsShown: false) == .next(fill: 0.2))
        // a jump back into the credits keeps counting too
        _ = s.tick(1260, now: 2.5)
        #expect(s.pill(time: 1260, now: at(2.5), controlsShown: false) == .next(fill: 0.25))
    }

    /// tvOS testCountdownCountsOnlyPlayingTime
    @Test func countdownCountsOnlyPlayingTime() {
        var s = SkipTracker(segments: [PlaySegment(.credits, startSec: 1250, endSec: 1300)], durationSec: 1300, hasNext: true)
        func fill(_ t: Double, _ now: Double) -> SkipPill? { s.pill(time: t, now: at(now), controlsShown: false) }
        _ = s.tick(1250, now: 0)
        // paused for half a minute: nothing fills, and resuming does not add the pause
        _ = s.tick(1250, now: 5, playing: false)
        _ = s.tick(1250, now: 30, playing: false)
        #expect(fill(1250, 30) == .next(fill: 0))
        _ = s.tick(1250.25, now: 30.25)
        #expect(fill(1250.25, 30.25) == .next(fill: 0))
        _ = s.tick(1250.75, now: 30.75)
        #expect(fill(1250.75, 30.75) == .next(fill: 0.05))
        // a stall (no tick for 30 s while "playing") counts for one second at most
        _ = s.tick(1251, now: 60.75)
        #expect(fill(1251, 60.75) == .next(fill: 0.15))
    }

    /// tvOS testLeavingAndEnteringTheCreditsFillsAfresh
    @Test func leavingAndEnteringTheCreditsFillsAfresh() {
        var s = SkipTracker(segments: [PlaySegment(.credits, startSec: 1250, endSec: 1300)], durationSec: 1300, hasNext: true)
        _ = s.tick(1250, now: 0)
        _ = s.tick(1251, now: 1)
        _ = s.tick(1252, now: 2)
        #expect(s.pill(time: 1252, now: at(2), controlsShown: false) == .next(fill: 0.2))
        _ = s.tick(1200, now: 3)
        #expect(s.pill(time: 1200, now: at(3), controlsShown: false) == nil)
        _ = s.tick(1250, now: 4)
        #expect(s.pill(time: 1250, now: at(4), controlsShown: false) == .next(fill: 0))
        _ = s.tick(1251, now: 5)
        #expect(s.pill(time: 1251, now: at(5), controlsShown: false) == .next(fill: 0.1))
    }

    @Test func watchCreditsDismisses() {
        var s = SkipTracker(segments: [PlaySegment(.credits, startSec: 1250, endSec: 1300)], durationSec: 1300, hasNext: true)
        _ = s.advance(time: 1251, now: t0, playing: true, autoSkip: AutoSkip())
        s.dismissCredits()
        #expect(s.advance(time: 1270, now: at(19), playing: true, autoSkip: AutoSkip()) == nil)
        #expect(s.pill(time: 1270, now: at(19), controlsShown: true) == nil)
        #expect(!s.offersNext(at: 1270))
    }

    @Test func sceneAfterTheCreditsButtonOnly() {
        var s = SkipTracker(segments: [PlaySegment(.credits, startSec: 1200, endSec: 1250)], durationSec: 1300, hasNext: true)
        _ = s.advance(time: 1201, now: t0, playing: true, autoSkip: AutoSkip())
        #expect(s.advance(time: 1230, now: at(29), playing: true, autoSkip: AutoSkip()) == nil)
        let pill = s.pill(time: 1230, now: at(29), controlsShown: false)
        #expect(pill == .next(fill: nil))
        #expect(s.activate(pill!) == .next)
        // after the credits: the card of the last 30 s is the up-next again
        #expect(!s.offersNext(at: 1285))
    }

    @Test func lastEpisodeSkipCredits() {
        var toEnd = SkipTracker(segments: [PlaySegment(.credits, startSec: 1250, endSec: 1300)], durationSec: 1300)
        _ = toEnd.advance(time: 1251, now: t0, playing: true, autoSkip: AutoSkip())
        let pill = toEnd.pill(time: 1251, now: t0, controlsShown: false)
        #expect(pill == .skipCredits(to: 1300, endsFile: true))
        #expect(toEnd.activate(pill!) == .end)
        #expect(!toEnd.offersNext(at: 1251))
        // never skipped by themselves
        #expect(toEnd.advance(time: 1252, now: at(1), playing: true, autoSkip: AutoSkip(recap: true, intro: true)) == nil)

        var scene = SkipTracker(segments: [PlaySegment(.credits, startSec: 1200, endSec: 1250)], durationSec: 1300)
        _ = scene.advance(time: 1201, now: t0, playing: true, autoSkip: AutoSkip())
        #expect(scene.pill(time: 1201, now: t0, controlsShown: false) == .skipCredits(to: 1250, endsFile: false))
        #expect(scene.pill(time: 1215, now: at(14), controlsShown: false) == nil)
    }

    @Test func aNewSessionKeepsWhatWasDecided() {
        var s = SkipTracker(segments: [PlaySegment(.credits, startSec: 1250, endSec: 1300)], durationSec: 1300, hasNext: true)
        _ = s.advance(time: 1251, now: t0, playing: true, autoSkip: AutoSkip())
        s.dismissCredits()
        s.setPart(0, segments: [PlaySegment(.credits, startSec: 1250, endSec: 1300)], durationSec: 1300, hasNext: true)
        #expect(s.pill(time: 1260, now: at(9), controlsShown: true) == nil)
        #expect(SkipTracker().segments.isEmpty)
    }

    /// web: autoDone is keyed part:kind:start for the whole file.
    @Test func partsOfAFileShareTheAutomaticSkips() {
        let auto = AutoSkip(recap: true)
        let recap = [PlaySegment(.recap, startSec: 0, endSec: 40)]
        var s = SkipTracker()
        s.setPart(0, segments: recap, durationSec: 3000, hasNext: false)
        #expect(s.waitOut(1, from: 0, auto: auto) == .seek(40))
        // the next part has a recap at the same place: its own
        s.setPart(1, segments: recap, durationSec: 3000, hasNext: true)
        #expect(s.waitOut(1, from: 3, auto: auto) == .seek(40))
        // back in the first part: already decided
        s.setPart(0, segments: recap, durationSec: 3000, hasNext: false)
        #expect(s.waitOut(1, from: 6, auto: auto) == nil)
    }

    @Test func anotherPartForgetsWatchCredits() {
        let credits = [PlaySegment(.credits, startSec: 2900, endSec: 3000)]
        var s = SkipTracker()
        s.setPart(0, segments: credits, durationSec: 3000, hasNext: true)
        s.dismissCredits()
        s.setPart(0, segments: credits, durationSec: 3000, hasNext: true) // a new session of it
        #expect(s.creditsDismissed)
        s.setPart(1, segments: credits, durationSec: 3000, hasNext: true)
        #expect(!s.creditsDismissed)
    }

    /// tvOS testAutoCreditsGoesToNextOrEndUnlessASceneFollows
    @Test func autoCreditsGoesToNextOrEndUnlessASceneFollows() {
        let auto = AutoSkip(credits: true)
        let credits = [PlaySegment(.credits, startSec: 1250, endSec: 1300)]
        var next = SkipTracker(segments: credits, durationSec: 1300, hasNext: true)
        #expect(next.waitOut(1250, from: 0, auto: auto) == .next)
        // once; a press of «Следующая серия» after the automatic one does nothing
        #expect(next.tick(1253, now: 3, auto: auto) == nil)
        #expect(next.activate(.next(fill: 0.1)) == nil)
        // the last episode, a film: the credits end it
        var last = SkipTracker(segments: credits, durationSec: 1300, hasNext: false)
        #expect(last.waitOut(1250, from: 0, auto: auto) == .end)
        #expect(last.tick(1253, now: 3, auto: auto) == nil)
        // a scene after them: no automatic way on, only the pill
        var scene = SkipTracker(segments: [PlaySegment(.credits, startSec: 1200, endSec: 1250)], durationSec: 1300, hasNext: true)
        #expect(scene.tick(1200, now: 0, auto: auto) == nil)
        #expect(scene.pill(time: 1200, now: t0, controlsShown: false) == .next(fill: nil))
        // paused: nothing by itself
        var paused = SkipTracker(segments: credits, durationSec: 1300, hasNext: true)
        #expect(paused.tick(1250, now: 0, playing: false, auto: auto) == nil)
        #expect(paused.waitOut(1250, from: 1, auto: auto) == .next)
    }

    /// «Смотреть титры» keeps the viewer: no next episode by itself, countdown or not.
    @Test func watchCreditsStopsTheAutomaticNext() {
        let credits = [PlaySegment(.credits, startSec: 1250, endSec: 1300)]
        var s = SkipTracker(segments: credits, durationSec: 1300, hasNext: true)
        _ = s.tick(1250, now: 0)
        s.dismissCredits()
        #expect(s.tick(1251, now: 1, auto: AutoSkip(credits: true)) == nil)
        for k in 2..<20 { #expect(s.tick(1250 + Double(k), now: Double(k), auto: AutoSkip(credits: true)) == nil) }
        #expect(s.pill(time: 1270, now: at(20), controlsShown: true) == nil)
    }

    /// Credits are the profile's own switch: the recap's and the intro's do not move them.
    @Test func autoSkipKindsAreSeparate() {
        let a = AutoSkip(recap: false, intro: true, credits: false)
        #expect(a.isOn("intro") && !a.isOn("recap") && !a.isOn("credits") && !a.isOn("preview"))
        #expect(a.any && !AutoSkip().any)
        var b = AutoSkip()
        b.set(.credits, true)
        #expect(b == AutoSkip(credits: true))
        // the recap and intro alone never end a file
        var s = SkipTracker(segments: [PlaySegment(.credits, startSec: 1250, endSec: 1300)], durationSec: 1300)
        #expect(s.tick(1250, now: 0, auto: AutoSkip(recap: true, intro: true)) == nil)
        #expect(s.waitOut(1251, from: 1, auto: AutoSkip(credits: true)) == .end)
    }

    /// A tracker the player swaps in while it goes on to the next episode: the
    /// old file's credits must not show «Пропустить титры» (it would end the
    /// player) or run an automatic way on.
    @Test func aFreshTrackerOffersNothingAtTheCredits() {
        var s = SkipTracker()
        #expect(!s.hasSegments)
        #expect(s.tick(2500, now: 0, auto: AutoSkip(recap: true, intro: true, credits: true)) == nil)
        #expect(s.pill(time: 2500, now: t0, controlsShown: true) == nil)
    }

    @Test func autoSkipDecodesPartiallyAndSavesByKind() throws {
        let some = try JSONDecoder().decode(AutoSkip.self, from: Data(#"{"intro":true}"#.utf8))
        #expect(some == AutoSkip(intro: true))
        let all = try JSONDecoder().decode(AutoSkip.self, from: Data(#"{"recap":false,"intro":true,"credits":true}"#.utf8))
        #expect(all == AutoSkip(intro: true, credits: true))
        // the profile's prefs: older servers say nothing
        let old = try APIClient.decoder.decode(PlaybackPrefs.self, from: Data(#"{"audioLangs":["ru"],"subMode":"off"}"#.utf8))
        #expect(old.autoSkip == nil)
        let now = try APIClient.decoder.decode(PlaybackPrefs.self, from: Data(#"{"audioLangs":["ru"],"subMode":"off","autoSkip":{"recap":true,"intro":false,"credits":true}}"#.utf8))
        #expect(now.autoSkip == AutoSkip(recap: true, credits: true))
    }

    @Test func decodesSegmentsOfPlay() throws {
        let json = #"{"mode":"direct","url":"/api/stream/5","segments":[{"kind":"intro","startSec":60.5,"endSec":100},{"kind":"credits","startSec":1250,"endSec":1300}]}"#
        let r = try APIClient.decoder.decode(PlayResponse.self, from: Data(json.utf8))
        #expect(r.segments == [PlaySegment(.intro, startSec: 60.5, endSec: 100), PlaySegment(.credits, startSec: 1250, endSec: 1300)])
        let none = try APIClient.decoder.decode(PlayResponse.self, from: Data(#"{"mode":"direct","url":"/api/stream/5","segments":null}"#.utf8))
        #expect(none.segments.isEmpty)
        let back = try APIClient.decoder.decode(PlayResponse.self, from: APIClient.encoder.encode(r))
        #expect(back.segments == r.segments)
    }
    // MARK: an automatic skip waits, its pill filling

    @Test func anAutomaticSkipWaitsTwoSecondsOfPlaying() {
        var s = SkipTracker(segments: [PlaySegment(.intro, startSec: 60, endSec: 100)])
        let auto = AutoSkip(intro: true)
        #expect(s.tick(60, now: 0, auto: auto) == nil)
        #expect(s.tick(60.5, now: 0.5, auto: auto) == nil)
        #expect(s.tick(61, now: 1, auto: auto) == nil)
        #expect(s.note(now: at(1)) == nil)
        #expect(s.tick(61.5, now: 1.5, auto: auto) == nil)
        #expect(s.tick(62, now: 2, auto: auto) == .seek(100))
        #expect(s.note(now: at(2))?.kind == .intro)
    }

    @Test func aPauseStopsTheWaitAndASeekOutCancelsIt() {
        var s = SkipTracker(segments: [PlaySegment(.intro, startSec: 60, endSec: 100)])
        let auto = AutoSkip(intro: true)
        _ = s.tick(60, now: 0, auto: auto)
        _ = s.tick(61, now: 1, auto: auto)
        // half a minute paused adds nothing
        #expect(s.tick(61, now: 1, playing: false, auto: auto) == nil)
        #expect(s.tick(61, now: 30, playing: false, auto: auto) == nil)
        #expect(s.tick(61, now: 31, auto: auto) == nil)
        #expect(s.tick(61.5, now: 31.5, auto: auto) == nil)
        // out of the segment and back: the wait starts over
        #expect(s.tick(30, now: 32, auto: auto) == nil)
        #expect(s.tick(60, now: 33, auto: auto) == nil)
        #expect(s.tick(61, now: 34, auto: auto) == nil)
        #expect(s.tick(62, now: 35, auto: auto) == .seek(100))
    }

    @Test func theWaitingPillFillsBetweenTheTicksAndStopsWithAPause() {
        var s = SkipTracker(segments: [PlaySegment(.intro, startSec: 60, endSec: 100)])
        let auto = AutoSkip(intro: true)
        _ = s.tick(60, now: 0, auto: auto)
        #expect(s.isCounting)
        #expect(s.pill(time: 60, now: t0, controlsShown: false) == .skip(.intro, to: 100, fill: 0))
        #expect(s.pill(time: 60, now: at(0.5), controlsShown: false) == .skip(.intro, to: 100, fill: 0.25))
        _ = s.tick(61, now: 1, auto: auto)
        // paused half a second later: what was played stays, and nothing more fills
        _ = s.tick(61.5, now: 1.5, playing: false, auto: auto)
        #expect(s.pill(time: 61.5, now: at(1.5), controlsShown: false) == .skip(.intro, to: 100, fill: 0.75))
        #expect(s.pill(time: 61.5, now: at(40), controlsShown: false) == .skip(.intro, to: 100, fill: 0.75))
    }

    /// A film's credits: the same wait on «Пропустить титры», and «Смотреть титры» ends the wait for an episode.
    @Test func theFilmsCreditsWaitAndWatchCreditsCancels() {
        let credits = [PlaySegment(.credits, startSec: 1250, endSec: 1300)]
        let auto = AutoSkip(credits: true)
        var film = SkipTracker(segments: credits, durationSec: 1300)
        _ = film.tick(1250, now: 0, auto: auto)
        #expect(film.pill(time: 1250, now: t0, controlsShown: false) == .skipCredits(to: 1300, endsFile: true, fill: 0))
        var episode = SkipTracker(segments: credits, durationSec: 1300, hasNext: true)
        _ = episode.tick(1250, now: 0, auto: auto)
        episode.dismissCredits()
        #expect(!episode.isCounting)
        #expect(episode.waitOut(1251, from: 1, auto: auto) == nil)
        #expect(episode.pill(time: 1251, now: at(4), controlsShown: true) == nil)
    }

    /// With the credits skipped by themselves the next episode's pill fills over the same 2 s, not 10.
    @Test func automaticCreditsFillTheNextPillOverTwoSeconds() {
        var s = SkipTracker(segments: [PlaySegment(.credits, startSec: 1250, endSec: 1300)], durationSec: 1300, hasNext: true)
        let auto = AutoSkip(credits: true)
        #expect(s.tick(1250, now: 0, auto: auto) == nil)
        #expect(s.pill(time: 1250, now: at(0), controlsShown: false) == .next(fill: 0))
        #expect(s.tick(1251, now: 1, auto: auto) == nil)
        #expect(s.pill(time: 1251, now: at(1), controlsShown: false) == .next(fill: 0.5))
        #expect(s.tick(1252, now: 2, auto: auto) == .next)
    }

    /// A press jumps at once, and that was the segment's skip.
    @Test func aPressDuringTheWaitIsTheSkip() {
        var s = SkipTracker(segments: [PlaySegment(.intro, startSec: 60, endSec: 100)])
        let auto = AutoSkip(intro: true)
        _ = s.tick(60, now: 0, auto: auto)
        let pill = s.pill(time: 60, now: t0, controlsShown: false)!
        #expect(s.activate(pill) == .seek(100))
        // back into it: nothing skips by itself
        _ = s.tick(30, now: 1, auto: auto)
        for k in 0...6 { #expect(s.tick(60 + Double(k), now: 2 + Double(k), auto: auto) == nil) }
    }
}

private extension SkipTracker {
    /// One tick of the player: the file clock `sec` at `now` seconds.
    mutating func tick(_ sec: Double, now: Double, playing: Bool = true, auto: AutoSkip = AutoSkip()) -> SkipAction? {
        advance(time: sec, now: Date(timeIntervalSinceReferenceDate: now), playing: playing, autoSkip: auto)
    }

    /// The 2 s an automatic skip waits, played from `start`: a tick a second, the file clock going on.
    /// What the last tick (or the one that acted) asks.
    mutating func waitOut(_ sec: Double, from start: Double, auto: AutoSkip) -> SkipAction? {
        for k in 0...2 {
            if let action = tick(sec + Double(k) * 0.1, now: start + Double(k), auto: auto) { return action }
        }
        return nil
    }
}
