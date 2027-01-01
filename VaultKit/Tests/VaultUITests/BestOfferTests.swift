import Foundation
import Testing
import VaultCore
@testable import VaultUI

// The offers' rules and their state on the page: the waits, the starts and what is tried after a failed one, the
// choice made by hand, and an older server.

/// A clock the test moves by hand: `sleep` waits until `advance` has passed its time.
@MainActor
final class TestClock {
    private(set) var now = Date(timeIntervalSince1970: 1_000_000)
    private var sleepers: [(id: UUID, at: Date, wake: CheckedContinuation<Void, Error>)] = []

    func sleep(_ duration: Duration) async throws {
        let id = UUID()
        let parts = duration.components
        let at = now.addingTimeInterval(Double(parts.seconds) + Double(parts.attoseconds) / 1e18)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (wake: CheckedContinuation<Void, Error>) in
                if Task.isCancelled { wake.resume(throwing: CancellationError()) } else { sleepers.append((id, at, wake)) }
            }
        } onCancel: {
            Task { @MainActor in self.cancel(id) }
        }
    }

    private func cancel(_ id: UUID) {
        guard let i = sleepers.firstIndex(where: { $0.id == id }) else { return }
        sleepers.remove(at: i).wake.resume(throwing: CancellationError())
    }

    /// Moves on by `seconds`, waking each sleeper at its own time and letting it run.
    func advance(_ seconds: Double) async {
        let end = now.addingTimeInterval(seconds)
        await settle()
        while let next = sleepers.filter({ $0.at <= end }).min(by: { $0.at < $1.at }) {
            now = next.at
            sleepers.removeAll { $0.id == next.id }
            next.wake.resume()
            await settle()
        }
        now = end
        await settle()
    }

    func settle() async {
        for _ in 0..<60 { await Task.yield() }
    }
}

/// The offers' server and the app's side of them, scripted.
@MainActor
final class OfferWorld {
    let clock = TestClock()
    /// One answer for each question, the last one repeated; nil: the call fails (an older server).
    var answers: [OffersAnswer?] = [OffersAnswer()]
    var asked: [OffersRequest] = []
    var askedAt: [Double] = []
    var continueHas = false
    var choices: [TitleChoice] = []
    var runs: [(ref: String, byHand: Bool)] = []
    var voices: [[String]] = []
    var todayWay: String?
    var said: [String?] = []
    var failing = Set<String>()
    /// Starts that answer only after 100 s, unless dropped.
    var slow = Set<String>()
    var insteads: [OfferInstead?] = []
    var dropped: [String] = []
    var stops = false
    var todays = 0
    let start: Date
    let owner = UUID().uuidString

    init() { start = clock.now }

    func deps() -> OfferDependencies {
        OfferDependencies(
            owner: { self.owner },
            caps: { OfferCaps(videoCodecs: ["h264", "hevc"], hevcTS: false) },
            offers: { _, request in
                self.asked.append(request)
                self.askedAt.append((self.clock.now.timeIntervalSince(self.start) * 10).rounded() / 10)
                let answer = self.answers.count > 1 ? self.answers.removeFirst() : self.answers[0]
                guard let answer else { throw APIError.notFound(nil) }
                return answer
            },
            inContinue: { _ in self.continueHas },
            choice: { _ in self.choices.last },
            remember: { choice, _ in self.choices.append(choice) },
            run: { row, _, start in
                self.runs.append((row.offer.ref, start.byHand))
                self.voices.append(start.voices)
                self.insteads.append(start.instead)
                if self.slow.contains(row.offer.ref) {
                    try? await self.clock.sleep(.seconds(100))
                    if Task.isCancelled {
                        self.dropped.append(row.offer.ref)
                        return .failed(stop: true)
                    }
                }
                return self.failing.contains(row.offer.ref) ? .failed(stop: self.stops, words: "no \(row.offer.ref)") : .started
            },
            todayWay: { _ in self.todayWay },
            say: { self.said.append($0) },
            now: { self.clock.now },
            sleep: { try await self.clock.sleep($0) }
        )
    }

    static let ways = [
        WayEntry(addon: "alpha", way: AddonWay(id: "go", label: "Here", episodes: true)),
        WayEntry(addon: "beta", way: AddonWay(id: "view", label: "Now", episodes: true)),
    ]

    func model(_ subject: OfferSubject? = OfferSubject(target: WayTarget(kind: "movie", tmdbId: 603)),
               cache: OfferCache? = nil) -> BestOffer {
        let model = BestOffer(deps: deps(), cache: cache ?? OfferCache())
        model.ways = Self.ways
        model.attach(subject)
        return model
    }

    func press(_ model: BestOffer) {
        model.press { self.todays += 1 }
    }
}

private func offer(_ ref: String, addon: String = "alpha", resolution: Int = 1080, start: String = "now", voice: String = "Dub",
                   label: String = "Source", live: Bool = false, habit: Bool = false) -> RankedOffer {
    RankedOffer(addonId: addon, label: label, way: addon == "alpha" ? "go" : "view", ref: ref, resolution: resolution, start: start,
                voice: voice, live: live, habit: habit)
}

/// The habit's voice as it downloads, and a stream in another one.
private func liveOffers(more: Bool = false, stream: Bool = true) -> OffersAnswer {
    var offers = [offer("live", addon: "beta", start: "prepare", voice: "Mine", live: true, habit: true)]
    if stream { offers.append(offer("stream", voice: "Other")) }
    return OffersAnswer(offers: offers, more: more, habit: VoiceHabit(voice: "Mine", here: true))
}

@MainActor
struct BestOfferTests {
    @Test func asksAfterPointEightThenEveryOneAndAHalfWhileMore() async {
        let world = OfferWorld()
        world.answers = [OffersAnswer(offers: [offer("a")], more: true)]
        let model = world.model()
        await world.clock.advance(0.7)
        #expect(world.askedAt == [])
        await world.clock.advance(3.2)
        #expect(world.askedAt == [0.8, 2.3, 3.8])
        await world.clock.advance(60)
        // at most 20 s of asking, counted from the first question
        #expect(abs(world.askedAt.last! - 20.3) < 0.01)
        #expect(world.asked.count == 14)
        #expect(model.rows.map(\.offer.ref) == ["a"])
    }

    @Test func asksOnlyWhileOnScreen() async {
        let world = OfferWorld()
        world.answers = [OffersAnswer(offers: [], more: true)]
        let model = world.model()
        await world.clock.advance(1)
        model.setVisible(false)
        let before = world.asked.count
        await world.clock.advance(30)
        #expect(world.asked.count == before)
        model.setVisible(true)
        await world.clock.advance(1)
        #expect(world.asked.count > before)
    }

    @Test func anAnswerIsKeptFiveMinutes() async {
        let world = OfferWorld()
        world.answers = [OffersAnswer(offers: [offer("a")])]
        let cache = OfferCache()
        let first = world.model(cache: cache)
        await world.clock.advance(2)
        #expect(first.rows.count == 1)
        #expect(world.asked.count == 1)
        let again = world.model(cache: cache)
        await world.clock.advance(2)
        #expect(world.asked.count == 1)
        #expect(again.rows.count == 1)
        await world.clock.advance(301)
        let later = world.model(cache: cache)
        await world.clock.advance(2)
        #expect(later.rows.count == 1)
        #expect(world.asked.count == 2)
    }

    @Test func playStartsTheBestOfferAndNamesIt() async {
        let world = OfferWorld()
        world.answers = [OffersAnswer(offers: [offer("a", resolution: 2160), offer("b")])]
        let model = world.model()
        await world.clock.advance(1)
        #expect(model.shown?.offer.ref == "a")
        world.press(model)
        await world.clock.settle()
        #expect(world.runs.map(\.ref) == ["a"])
        #expect(world.todays == 0)
        // a start the ranking made is never stored
        #expect(world.choices == [])
    }

    @Test func anEarlyPressAsksAtOnceAndTakesTheAnswer() async {
        let world = OfferWorld()
        world.answers = [OffersAnswer(offers: [offer("a")])]
        let model = world.model()
        world.press(model)
        await world.clock.settle()
        #expect(world.askedAt == [0])
        #expect(world.runs.map(\.ref) == ["a"])
        #expect(!(model.busy))
    }

    @Test func anEarlyPressWaitsAtMostTwoAndAHalfSecondsForTheStreamBesideALiveStart() async {
        let world = OfferWorld()
        world.continueHas = true
        world.answers = [liveOffers(more: true, stream: false)]
        let model = world.model()
        world.press(model)
        await world.clock.advance(2.4)
        #expect(model.waiting)
        #expect(world.runs.isEmpty)
        await world.clock.advance(0.2)
        #expect(!model.waiting && !model.searching)
        #expect(world.runs.map(\.ref) == ["live"])
        #expect(world.todays == 0)
    }

    @Test func aFetchIsNotStartedWhileOthersMayStillCome() async {
        let world = OfferWorld()
        world.answers = [
            OffersAnswer(offers: [offer("slow", start: "prepare")], more: true),
            OffersAnswer(offers: [offer("now"), offer("slow", start: "prepare")]),
        ]
        let model = world.model()
        await world.clock.advance(1)
        #expect(model.shown?.offer.ref == "slow")
        world.press(model)
        await world.clock.settle()
        #expect(world.runs.count == 0)
        #expect(model.waiting)
        await world.clock.advance(1.5)
        #expect(world.runs.map(\.ref) == ["now"])
    }

    @Test func anOlderServerPlaysAsToday() async {
        let world = OfferWorld()
        world.answers = [nil]
        let model = world.model()
        await world.clock.advance(1)
        #expect(model.rows == [])
        #expect(model.shown == nil)
        world.press(model)
        #expect(world.todays == 1)
        #expect(!(model.busy))
        await world.clock.advance(30)
        #expect(world.asked.count == 1)
    }

    @Test func anEarlyPressOnAnOlderServerGoesOnAtOnce() async {
        let world = OfferWorld()
        world.answers = [nil]
        let model = world.model()
        world.press(model)
        await world.clock.settle()
        #expect(world.todays == 1)
    }

    @Test func anOlderAddonAnswersNothingAndPlaysAsToday() async {
        let world = OfferWorld()
        let model = world.model()
        await world.clock.advance(1)
        world.press(model)
        #expect(world.todays == 1)
        #expect(model.shown == nil)
    }

    @Test func aTitleInProgressGoesOnAsToday() async {
        let world = OfferWorld()
        world.continueHas = true
        world.answers = [OffersAnswer(offers: [offer("a")])]
        let model = world.model()
        await world.clock.advance(1)
        #expect(model.shown == nil)
        world.press(model)
        #expect(world.todays == 1)
        #expect(model.rows.count == 1)
    }

    @Test func aFailedAutomaticStartTriesMoreStreamsFourInAllThenToday() async {
        let world = OfferWorld()
        world.answers = [OffersAnswer(offers: [
            offer("a"), offer("fetch", start: "prepare"), offer("b", voice: "B"), offer("c", voice: "C"), offer("d", voice: "D"),
            offer("e", voice: "E"),
        ])]
        world.failing = ["a", "b"]
        let model = world.model()
        await world.clock.advance(1)
        world.press(model)
        await world.clock.settle()
        #expect(world.runs.map(\.ref) == ["a", "b", "c"])
        #expect(world.todays == 0)
        world.runs = []
        world.failing = ["a", "b", "c", "d", "e"]
        world.press(model)
        await world.clock.settle()
        // four starts in all, never the one that has to be fetched
        #expect(world.runs.map(\.ref) == ["a", "b", "c", "d"])
        #expect(world.runs.allSatisfy { !$0.byHand })
        #expect(world.todays == 1)
        #expect(world.said.isEmpty)
        #expect(!(model.busy))
    }

    @Test func allFailedAndTodaysRunWouldFetchShowsTheFailure() async {
        let world = OfferWorld()
        // today's way (the remembered one) only has a title to fetch
        world.todayWay = "beta/view"
        world.answers = [OffersAnswer(offers: [offer("a"), offer("fetch", addon: "beta", start: "prepare"), offer("b", voice: "B")])]
        world.failing = ["a", "b"]
        let model = world.model()
        await world.clock.advance(1)
        world.press(model)
        await world.clock.settle()
        #expect(world.runs.map(\.ref) == ["a", "b"])
        #expect(world.todays == 0)
        #expect(world.said == ["no a"])
        #expect(!(model.busy))
    }

    @Test func aBegunTitleWhoseWayHasNoStreamTakesAnotherOnes() async {
        let world = OfferWorld()
        world.continueHas = true
        world.todayWay = "beta/view"
        world.answers = [
            OffersAnswer(offers: [offer("a")], more: true),
            OffersAnswer(offers: [offer("a"), offer("fetch", addon: "beta", start: "prepare")]),
        ]
        let model = world.model()
        await world.clock.advance(1)
        // its way may still offer a stream: the press waits, for a while
        #expect(model.shown?.offer.ref == "a")
        world.press(model)
        await world.clock.settle()
        #expect(model.waiting)
        await world.clock.advance(1.5)
        #expect(world.runs.map(\.ref) == ["a"])
        #expect(world.todays == 0)
    }

    @Test func aBegunTitleTakesTheStreamThereIsWhileMoreMayCome() async {
        let world = OfferWorld()
        world.continueHas = true
        world.todayWay = "beta/view"
        world.answers = [OffersAnswer(offers: [offer("a")], more: true)]
        let model = world.model()
        await world.clock.advance(1)
        world.press(model)
        await world.clock.advance(1)
        #expect(world.runs.isEmpty)
        await world.clock.advance(2)
        #expect(world.runs.map(\.ref) == ["a"])
        #expect(world.todays == 0)
    }

    @Test func theHabitualVoiceThatIsNotOfferedIsSaidBeforeTheOneThatPlays() async {
        let world = OfferWorld()
        world.answers = [OffersAnswer(offers: [offer("a", resolution: 2160, voice: "Dub"), offer("b", voice: "B"), offer("c", voice: "B")],
                                      habit: VoiceHabit(voice: "Mine", here: false))]
        let model = world.model()
        await world.clock.advance(1)
        #expect(model.detail == "4K · \(L10n.offerNoHabit("Mine")) · Dub")
        // a row picked by hand goes with the voices there were
        model.pick(model.rows[1])
        await world.clock.settle()
        #expect(world.voices == [["Dub", "B"]])
    }

    @Test func aBegunSeriesStillSaysTheVoiceIsNotThere() async {
        let world = OfferWorld()
        world.continueHas = true
        world.answers = [OffersAnswer(offers: [offer("a")], habit: VoiceHabit(voice: "Mine", here: false))]
        let model = world.model()
        await world.clock.advance(1)
        #expect(model.shown == nil)
        #expect(model.detail == L10n.offerNoHabit("Mine"))
    }

    @Test func streamsThatFailWaitForTheNextOne() async {
        let world = OfferWorld()
        let first = offer("r2", addon: "beta")
        world.answers = [OffersAnswer(offers: [first], more: true), OffersAnswer(offers: [first], more: true),
                         OffersAnswer(offers: [first, offer("late", addon: "beta", voice: "Late")])]
        world.failing = ["r2"]
        let model = world.model()
        await world.clock.advance(1)
        world.press(model)
        await world.clock.settle()
        #expect(world.runs.map(\.ref) == ["r2"])
        #expect(model.busy && !model.locked)
        await world.clock.advance(5)
        #expect(world.runs.map(\.ref) == ["r2", "late"])
        #expect(world.todays == 0 && world.said.isEmpty && !model.busy)
    }

    @Test func whenNoStreamComesTheFailureIsSaidAndTheWayThatOfferedNothingIsNotRun() async {
        let world = OfferWorld()
        let only = OffersAnswer(offers: [offer("r2", addon: "beta")], more: true)
        world.answers = [only, OffersAnswer(offers: only.offers)]
        world.failing = ["r2"]
        let model = world.model()
        await world.clock.advance(1)
        world.press(model)
        await world.clock.advance(5)
        #expect(world.runs.map(\.ref) == ["r2"])
        #expect(world.todays == 0 && world.said.count == 1 && !model.busy)

        // four streams failed while more may still come
        let four = OfferWorld()
        four.answers = [OffersAnswer(offers: (1...5).map { offer("s\($0)", addon: "beta") }, more: true)]
        four.failing = ["s1", "s2", "s3", "s4", "s5"]
        let tried = four.model()
        await four.clock.advance(1)
        four.press(tried)
        await four.clock.settle()
        #expect(four.runs.count == 4)
        #expect(four.todays == 0 && four.said.count == 1)
    }

    @Test func leavingThePageOrARowPickedEndsTheWaitForTheNextStream() async {
        let world = OfferWorld()
        world.answers = [OffersAnswer(offers: [offer("r2", addon: "beta")], more: true)]
        world.failing = ["r2"]
        let model = world.model()
        await world.clock.advance(1)
        world.press(model)
        await world.clock.advance(1)
        model.setVisible(false)
        #expect(!model.busy)
        model.setVisible(true)
        await world.clock.advance(30)
        #expect(world.runs.count == 1 && world.todays == 0 && world.said.isEmpty)

        let other = OfferWorld()
        other.answers = [OffersAnswer(offers: [offer("r2", addon: "beta"), offer("fetch", addon: "beta", start: "prepare")], more: true)]
        other.failing = ["r2"]
        let picked = other.model()
        await other.clock.advance(1)
        other.press(picked)
        await other.clock.advance(1)
        picked.pick(picked.rows[1])
        await other.clock.advance(30)
        #expect(other.runs.map(\.ref) == ["r2", "fetch"])
        #expect(other.runs[1].byHand && other.todays == 0 && other.said.isEmpty && !picked.busy)
    }

    @Test func playOnlineEndsTheWaitForTheNextStream() async {
        let world = OfferWorld()
        world.continueHas = true
        world.answers = [liveOffers(more: true)]
        world.failing = ["live", "stream"]
        let model = world.model()
        await world.clock.advance(1)
        world.press(model)
        await world.clock.settle()
        #expect(world.runs.map(\.ref) == ["live", "stream"])
        world.insteads[0]?.start()
        await world.clock.advance(30)
        #expect(world.runs.map(\.ref) == ["live", "stream", "stream"])
        #expect(world.runs[2].byHand && world.todays == 0 && world.said.isEmpty && !model.busy)
    }

    @Test func aPressHoldsOnForAStreamWhileMoreMayCome() async {
        let world = OfferWorld()
        let nothing = OffersAnswer(offers: [], more: true)
        let fetch = OffersAnswer(offers: [offer("fetch", addon: "beta", start: "prepare")], more: true)
        world.answers = [nothing, nothing, fetch, fetch, fetch,
                         OffersAnswer(offers: [offer("stream"), offer("fetch", addon: "beta", start: "prepare")])]
        let model = world.model()
        await world.clock.advance(1)
        world.press(model)
        await world.clock.advance(2)
        #expect(model.waiting && !model.searching)
        await world.clock.advance(1)
        #expect(model.searching)
        #expect(model.detail == L10n.offerSearching)
        #expect(world.runs.isEmpty && world.todays == 0)
        await world.clock.advance(6)
        #expect(world.runs.map(\.ref) == ["stream"])
        #expect(!model.searching && world.todays == 0)
    }

    @Test func aHeldPressDoesWhatItWouldWhenNothingMoreComes() async {
        let world = OfferWorld()
        let fetch = OffersAnswer(offers: [offer("fetch", addon: "beta", start: "prepare")], more: true)
        world.answers = [fetch, fetch, fetch, fetch, OffersAnswer(offers: fetch.offers)]
        let model = world.model()
        await world.clock.advance(1)
        world.press(model)
        await world.clock.advance(3)
        #expect(model.searching && world.runs.isEmpty)
        await world.clock.advance(5)
        #expect(world.runs.map(\.ref) == ["fetch"])
        #expect(!model.searching)
    }

    @Test func aPressHoldsOnNoLongerThanTheOffersAreAskedFor() async {
        let world = OfferWorld()
        world.answers = [OffersAnswer(offers: [], more: true)]
        let model = world.model()
        await world.clock.advance(1)
        world.press(model)
        for _ in 0..<12 { await world.clock.advance(1.5) }
        #expect(model.searching && world.todays == 0)
        for _ in 0..<3 { await world.clock.advance(1.5) }
        #expect(world.todays == 1)
        #expect(!model.waiting && !model.searching)
    }

    @Test func aRowPickedOrAWayChosenEndsTheWait() async {
        let world = OfferWorld()
        world.answers = [OffersAnswer(offers: [offer("fetch", addon: "beta", start: "prepare")], more: true)]
        let model = world.model()
        await world.clock.advance(1)
        world.press(model)
        await world.clock.advance(3)
        #expect(model.searching)
        model.pick(model.rows[0])
        await world.clock.settle()
        #expect(world.runs.map(\.ref) == ["fetch"])
        #expect(world.runs[0].byHand && !model.waiting && !model.searching)
        await world.clock.advance(30)
        #expect(world.runs.count == 1 && world.todays == 0)

        let other = OfferWorld()
        other.answers = [OffersAnswer(offers: [], more: true)]
        let waiting = other.model()
        await other.clock.advance(1)
        other.press(waiting)
        await other.clock.advance(3)
        waiting.chose(way: "alpha/go")
        #expect(!waiting.busy && !waiting.searching)
        await other.clock.advance(30)
        #expect(other.todays == 0 && other.runs.isEmpty)
    }

    @Test func aLiveOfferInTheHabitsVoiceStartsForABegunTitleTooWithAStreamBesideIt() async {
        let world = OfferWorld()
        world.continueHas = true
        world.answers = [liveOffers()]
        world.slow = ["live"]
        let model = world.model()
        await world.clock.advance(1)
        #expect(model.shown?.offer.ref == "live")
        world.press(model)
        await world.clock.settle()
        #expect(world.runs.map(\.ref) == ["live"])
        #expect(model.instead?.offer.ref == "stream")
        #expect(model.instead?.since == world.clock.now)
        #expect(model.busy)
        // nothing switches by itself
        await world.clock.advance(30)
        #expect(world.runs.map(\.ref) == ["live"])
        #expect(model.instead?.isMain(at: world.clock.now) == true)
        #expect(model.instead?.isMain(at: model.instead!.since.addingTimeInterval(24)) == false)

        model.instead?.start()
        await world.clock.settle()
        #expect(world.dropped == ["live"])
        #expect(world.runs.map(\.ref) == ["live", "stream"])
        #expect(world.runs[1].byHand)
        #expect(world.insteads[1] == nil)
        #expect(model.instead == nil && !model.busy)
        #expect(world.todays == 0 && world.said.isEmpty)
        // for now only: the title's choice is as it was
        #expect(world.choices == [])
    }

    @Test func aLiveStartThatFailsGoesOnWithTheStreams() async {
        let world = OfferWorld()
        world.continueHas = true
        world.answers = [liveOffers()]
        world.failing = ["live"]
        let model = world.model()
        await world.clock.advance(1)
        world.press(model)
        await world.clock.settle()
        #expect(world.runs.map(\.ref) == ["live", "stream"])
        #expect(model.instead == nil && !model.busy)
    }

    @Test func aLiveOfferWaitsWhileNoStreamIsKnownAndNoButtonWithoutOne() async {
        let world = OfferWorld()
        world.continueHas = true
        world.answers = [liveOffers(more: true, stream: false), liveOffers(stream: false)]
        let model = world.model()
        await world.clock.advance(1)
        world.press(model)
        await world.clock.settle()
        #expect(model.waiting && world.runs.isEmpty)
        await world.clock.advance(1.5)
        #expect(world.runs.map(\.ref) == ["live"])
        #expect(world.insteads[0] == nil)
    }

    @Test func aStreamInTheHabitsVoiceOrAChoiceByHandComesBeforeTheLiveOne() async {
        let world = OfferWorld()
        world.continueHas = true
        world.answers = [OffersAnswer(offers: [
            offer("live", addon: "beta", start: "prepare", voice: "Mine", live: true, habit: true),
            offer("mine", voice: "Mine", habit: true),
        ])]
        let model = world.model()
        await world.clock.advance(1)
        #expect(model.shown == nil)
        world.press(model)
        #expect(world.todays == 1)

        let other = OfferWorld()
        other.continueHas = true
        other.choices = [.way("alpha/go")]
        other.answers = [liveOffers()]
        let chosen = other.model()
        await other.clock.advance(1)
        #expect(chosen.shown == nil)
        other.press(chosen)
        #expect(other.todays == 1 && other.runs.isEmpty)
    }

    @Test func aHabitThatIsOfferedAddsNothing() async {
        let world = OfferWorld()
        world.answers = [OffersAnswer(offers: [offer("a")], habit: VoiceHabit(voice: "Dub", here: true))]
        let model = world.model()
        await world.clock.advance(1)
        #expect(model.detail == "1080p · Dub")
    }

    @Test func anErrorTheWholeAppAnswersTriesNothingElse() async {
        let world = OfferWorld()
        world.answers = [OffersAnswer(offers: [offer("a"), offer("b", voice: "B")])]
        world.failing = ["a"]
        world.stops = true
        let model = world.model()
        await world.clock.advance(1)
        world.press(model)
        await world.clock.settle()
        #expect(world.runs.map(\.ref) == ["a"])
        #expect(world.todays == 0)
    }

    @Test func aPickedRowIsRememberedAndItsFailureTriesNothingElse() async {
        let world = OfferWorld()
        world.answers = [OffersAnswer(offers: [offer("a"), offer("b", voice: "B")])]
        world.failing = ["b"]
        let model = world.model()
        await world.clock.advance(1)
        model.pick(model.rows[1])
        await world.clock.settle()
        #expect(world.runs.map(\.ref) == ["b"])
        #expect(world.runs[0].byHand)
        #expect(world.todays == 0)
        #expect(world.choices == [.offer(OfferChoice(offer("b", voice: "B")))])
        #expect(model.shown?.offer.ref == "b")
    }

    @Test func aRememberedRowWinsOverTheRankingAndAPlaceInTheTitle() async {
        let world = OfferWorld()
        world.continueHas = true
        world.choices = [.offer(OfferChoice(offer("old-ref", voice: "B")))]
        world.answers = [OffersAnswer(offers: [offer("a"), offer("b", voice: "B")])]
        let model = world.model()
        await world.clock.advance(1)
        world.press(model)
        await world.clock.settle()
        #expect(world.runs.map(\.ref) == ["b"])
    }

    @Test func aWayChosenByHandPlaysAsToday() async {
        let world = OfferWorld()
        world.answers = [OffersAnswer(offers: [offer("a")])]
        let model = world.model()
        await world.clock.advance(1)
        model.chose(way: "beta/view")
        #expect(model.shown == nil)
        world.press(model)
        #expect(world.todays == 1)
    }

    @Test func aChoiceIsNotStoredWhereThereAreNoOffers() async {
        let world = OfferWorld()
        world.answers = [nil]
        let model = world.model()
        await world.clock.advance(1)
        model.chose(way: "beta/view")
        #expect(world.choices == [])
    }

    @Test func aWaitingPressIsDroppedWhenThePageGoes() async {
        let world = OfferWorld()
        world.answers = [OffersAnswer(offers: [], more: true)]
        let model = world.model()
        world.press(model)
        await world.clock.advance(1)
        model.setVisible(false)
        await world.clock.advance(5)
        #expect(world.todays == 0)
        #expect(!(model.busy))
    }

    @Test func anEpisodesOffersAreAskedForIt() async {
        let world = OfferWorld()
        let title = WayTarget(kind: "series", tmdbId: 5555)
        let model = world.model(OfferSubject(target: WayTarget(kind: title.kind, tmdbId: title.tmdbId, season: 1, episode: 2)))
        await world.clock.advance(1)
        #expect(model.subject != nil)
        #expect(world.asked.first?.season == 1)
        #expect(world.asked.first?.episode == 2)
    }
}

@MainActor
struct OfferRulesTests {
    private let ways = [
        WayEntry(addon: "alpha", way: AddonWay(id: "go", label: "Here")),
        WayEntry(addon: "beta", way: AddonWay(id: "view", label: "Now")),
    ]

    @Test func rowsKeepTheServersOrderAndReadOnce() {
        let rows = OfferRules.rows([offer("a"), offer("a2"), offer("x", addon: "gone"), offer("b", addon: "beta")], ways: ways)
        #expect(rows.map(\.offer.ref) == ["a", "a2", "b"])
        #expect(OfferRules.list(rows).map(\.offer.ref) == ["a", "b"])
        let many = OfferRules.rows((0..<9).map { offer("r\($0)", voice: "v\($0)") }, ways: ways)
        #expect(OfferRules.list(many).count == 6)
    }

    @Test func newRowsAreAddedBelowAndNeverReorder() {
        let first = OfferRules.rows([offer("a", resolution: 720), offer("b", resolution: 480)], ways: ways)
        let later = OfferRules.rows(
            [offer("c", resolution: 2160), offer("b2", resolution: 480), offer("a", resolution: 720)], ways: ways)
        #expect(OfferRules.addBelow(first, later).map(\.offer.ref) == ["a", "b2", "c"])
    }

    @Test func theChosenRowIsFoundByPictureThenBySound() {
        let rows = OfferRules.rows([offer("hd", resolution: 1080), offer("uhd", resolution: 2160)], ways: ways)
        #expect(OfferRules.find(OfferChoice(offer("x", resolution: 2160)), in: rows)?.offer.ref == "uhd")
        #expect(OfferRules.find(OfferChoice(offer("x", resolution: 480)), in: rows)?.offer.ref == "hd")
        #expect(OfferRules.find(OfferChoice(offer("x", voice: "Other")), in: rows) == nil)
    }

    @Test func theShowsEpisodeAndWhetherItWasWatched() {
        func e(_ s: Int, _ n: Int, _ air: String, watched: Bool = false, started: Bool = false) -> OfferRules.Episode {
            OfferRules.Episode(season: s, number: n, airDate: air, watched: watched, started: started)
        }
        let fresh = OfferRules.episode(of: [e(0, 1, "2020-01-01"), e(1, 2, "2020-01-08"), e(1, 1, "2020-01-01")], today: "2026-01-01")
        #expect(fresh?.episode.number == 1)
        #expect(fresh?.seen == false)
        let going = OfferRules.episode(of: [e(1, 1, "2020-01-01", watched: true), e(1, 2, "2020-01-08")], today: "2026-01-01")
        #expect(going?.episode.number == 2)
        #expect(going?.seen == true)
        #expect(OfferRules.episode(of: [e(1, 1, "2020-01-01", started: true)], today: "2026-01-01")?.seen == true)
        #expect(OfferRules.episode(of: [e(1, 1, "2030-01-01"), e(1, 2, "")], today: "2026-01-01") == nil)
    }

    @Test func theChoicesArePerProfileAndPerTitle() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let mine = TitleChoices(defaults: defaults, scope: "1")
        mine.remember(.way("alpha/go"), kind: "movie", tmdbId: 1)
        mine.remember(.offer(OfferChoice(offer("a"))), kind: "movie", tmdbId: 1)
        #expect(mine.choice(kind: "movie", tmdbId: 1) == .offer(OfferChoice(offer("a"))))
        #expect(mine.choice(kind: "series", tmdbId: 1) == nil)
        #expect(TitleChoices(defaults: defaults, scope: "2").choice(kind: "movie", tmdbId: 1) == nil)
        for id in 2...(TitleChoices.limit + 1) { mine.remember(.way("x"), kind: "movie", tmdbId: Int64(id)) }
        #expect(mine.choice(kind: "movie", tmdbId: 1) == nil)
    }

    @Test func theNextStreamIsOfAnAddonThatHasNotFailedWhenItIsAsGood() {
        let rows = OfferRules.rows([
            offer("a", resolution: 2160), offer("a2", resolution: 1080, voice: "v2"), offer("b720", addon: "beta", resolution: 720),
            offer("fetch", addon: "beta", resolution: 2160, start: "prepare"), offer("b", addon: "beta", resolution: 1080),
        ], ways: ways)
        func next(_ tried: [String]) -> String? {
            OfferRules.next(after: rows.filter { tried.contains($0.offer.ref) }, in: rows)?.offer.ref
        }
        #expect(next(["a"]) == "b")
        // the other addon's best left is lower than the best one: the best one
        #expect(next(["a", "b"]) == "a2")
        #expect(next(["b"]) == "a")
        #expect(next(["a", "a2", "b", "b720"]) == nil)
    }

    @Test func theLiveHabitIsTheFirstOfferOnly() {
        let live = offer("live", start: "prepare", live: true, habit: true)
        func pick(_ offers: [RankedOffer]) -> String? { OfferRules.liveHabit(OfferRules.rows(offers, ways: ways))?.offer.ref }
        #expect(pick([live, offer("a")]) == "live")
        #expect(pick([offer("a"), live]) == nil)
        #expect(pick([live, offer("mine", habit: true)]) == nil)
        #expect(pick([offer("slow", start: "prepare", habit: true)]) == nil)
        #expect(pick([offer("slow", start: "prepare", live: true)]) == nil)
        // the habit's voice may still come
        let rows = OfferRules.rows([offer("a")], ways: ways)
        #expect(OfferRules.plan(rows: rows, asking: true, choice: nil, started: true, today: "alpha/go", habitHere: true) == .wait(nil))
        #expect(OfferRules.plan(rows: rows, asking: false, choice: nil, started: true, today: "alpha/go", habitHere: true) == .today)
    }

    @Test func liveAndHabitAreReadAndAnOlderServerSendsNone() throws {
        let json = #"""
        {"offers":[{"addonId":"a","way":"w","ref":"1","start":"prepare","live":true,"habit":true},
                   {"addonId":"a","way":"w","ref":"2","start":"now"}]}
        """#
        let answer = try APIClient.decoder.decode(OffersAnswer.self, from: Data(json.utf8))
        #expect(answer.offers.map(\.live) == [true, false])
        #expect(answer.offers.map(\.habit) == [true, false])
    }

    @Test func todaysRunFetchesWhenItsWayHasNoStream() {
        let rows = OfferRules.rows([offer("a"), offer("fetch", addon: "beta", start: "prepare")], ways: ways)
        #expect(!OfferRules.todayFetches("alpha/go", rows: rows, asking: false))
        #expect(OfferRules.todayFetches("beta/view", rows: rows, asking: true))
        #expect(OfferRules.todayFetches("beta/view", rows: [], asking: false))
        #expect(!OfferRules.todayFetches("beta/view", rows: [], asking: true))
        #expect(!OfferRules.todayFetches(nil, rows: rows, asking: false))
    }

    @Test func theHabitIsReadAndAnOlderServerSendsNone() throws {
        let answer = try APIClient.decoder.decode(OffersAnswer.self, from: Data(#"{"habit":{"voice":"X","here":false}}"#.utf8))
        #expect(answer.habit == VoiceHabit(voice: "X", here: false))
        for json in [#"{}"#, #"{"habit":null}"#, #"{"habit":{"voice":""}}"#, #"{"habit":3}"#] {
            #expect(try APIClient.decoder.decode(OffersAnswer.self, from: Data(json.utf8)).habit == nil)
        }
    }

    @Test func theAnswerDropsOnlyBrokenOffers() throws {
        let json = #"""
        {"more": true, "offers": [
          {"addonId":"alpha","label":"A","way":"go","ref":"r","class":2160,"start":"now","hdr":true,"voice":"Dub","plays":"yes"},
          {"addonId":"alpha","way":"go","ref":"r2","start":"later"},
          {"addonId":"../x","way":"go","ref":"r3","start":"now"},
          {"addonId":"beta","way":"view","ref":"r4","start":"prepare","dv":true}
        ]}
        """#
        let answer = try APIClient.decoder.decode(OffersAnswer.self, from: Data(json.utf8))
        #expect(answer.more)
        #expect(answer.offers.map(\.ref) == ["r", "r4"])
        #expect(answer.offers.map(\.quality) == ["4K HDR", "Dolby Vision"])
        #expect(try APIClient.decoder.decode(OffersAnswer.self, from: Data("{}".utf8)) == OffersAnswer())
    }
}

/// A row's words are what a source really says: no hole for what it leaves out, and no word that names nobody.
@MainActor
@Suite struct OfferWordsTests {
    private func offer(_ label: String = "Online", resolution: Int = 0, start: String = "now", hdr: Bool = false, voice: String = "",
                       lang: String = "", dub: String = "") -> RankedOffer {
        RankedOffer(addonId: "a", label: label, way: "w", ref: "r", resolution: resolution, start: start, hdr: hdr, voice: voice,
                    voiceLang: lang, dub: dub)
    }

    @Test func aRowSaysOnlyWhatIsKnown() {
        #expect(offer(resolution: 1080, hdr: true, voice: "North Wind").rowTitle == "1080p HDR · North Wind")
        #expect(offer(voice: "North Wind").rowTitle == "North Wind")
        #expect(offer(resolution: 720).rowTitle == "720p")
        // nothing is known: where it comes from, said once
        #expect(offer().rowTitle == "Online" && offer().sourceText.isEmpty)
        #expect(offer(start: "prepare").sourceText == L10n.offerPrepare)
    }

    @Test func aWordThatNamesNobodyGivesWayToTheKindOrTheLanguage() {
        #expect(offer(voice: "Дублированный", lang: "ru", dub: "dub").soundText == L10n.offerDubbed)
        #expect(offer(voice: "Озвучка", lang: "ru").soundText == offer(lang: "ru").soundText && !offer(lang: "ru").soundText.isEmpty)
        #expect(offer(voice: "Озвучка").soundText.isEmpty)
        #expect(offer(voice: "Северный ветер 18+", lang: "ru").soundText == "Северный ветер 18+")
    }
}
