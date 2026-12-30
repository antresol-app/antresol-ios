import Foundation
import Synchronization
import Testing
@testable import VaultCore

/// «Смотреть вместе»: the shared position and how a client follows it, the voice ducking, the data channel,
/// the server calls and the events. The rules and numbers are the web's and Android's, case for case.
@Suite enum TogetherTests {
    /// `a` is within `tolerance` of `b`.
    static func near(_ a: Double, _ b: Double, _ tolerance: Double = 1e-9) -> Bool { abs(a - b) <= tolerance }

    // MARK: sync rules

    /// Where the shared position is, how a client follows it, and the server's clock: the numbers every platform shares.
    @Suite struct SyncRules {
        private func state(position: Double = 100, playing: Bool = true, rate: Double = 1, atMs: Int64 = 50_000) -> TogetherState {
            TogetherState(itemId: 7, position: position, rate: rate, playing: playing, atMs: atMs, by: 2, seq: 3)
        }

        // expectedPosition

        @Test func expectedPositionOfAPausedStateDoesNotMove() {
            #expect(near(TogetherSync.expectedPosition(state(playing: false), nowServerMs: 80_000), 100))
        }

        @Test func expectedPositionOfAPlayingStateAdvancesWithTheServersClock() {
            #expect(near(TogetherSync.expectedPosition(state(), nowServerMs: 50_000), 100))
            #expect(near(TogetherSync.expectedPosition(state(), nowServerMs: 52_500), 102.5))
        }

        @Test func expectedPositionAdvancesAtTheStatesRate() {
            #expect(near(TogetherSync.expectedPosition(state(rate: 1.5), nowServerMs: 53_333 + 1), 105, 1e-2))
            #expect(near(TogetherSync.expectedPosition(state(rate: 2), nowServerMs: 55_000), 110))
        }

        @Test func aClockBehindTheStatesMomentAddsNothing() {
            #expect(near(TogetherSync.expectedPosition(state(), nowServerMs: 49_000), 100))
        }

        @Test func theTitleNeverStartsBeforeItsStart() {
            #expect(near(TogetherSync.expectedPosition(state(position: -3, playing: false), nowServerMs: 0), 0))
            #expect(near(TogetherSync.expectedPosition(state(position: -3, rate: 1), nowServerMs: 50_000), 0))
        }

        // correction

        @Test func correctionAtOneHundredMsDoesNothing() {
            #expect(TogetherSync.correction(local: 10.1, expected: 10.0) == .none)
            #expect(TogetherSync.correction(local: 10.0, expected: 10.1) == .none)
        }

        @Test func correctionAtHalfASecondNudgesTheSpeed() {
            #expect(TogetherSync.correction(local: 10.0, expected: 10.5) == .rate(1.05))
            #expect(TogetherSync.correction(local: 10.5, expected: 10.0) == .rate(0.95))
        }

        @Test func correctionJustUnderTwoSecondsStillNudgesTheSpeed() {
            #expect(TogetherSync.correction(local: 10.0, expected: 11.9) == .rate(1.05))
            #expect(TogetherSync.correction(local: 11.9, expected: 10.0) == .rate(0.95))
        }

        @Test func correctionOverTwoSecondsSeeksToTheExpectedPosition() {
            #expect(TogetherSync.correction(local: 10.0, expected: 12.5) == .seek(to: 12.5))
            #expect(TogetherSync.correction(local: 12.5, expected: 10.0) == .seek(to: 10.0))
        }

        @Test func theThresholdsThemselvesBelongToTheNudge() {
            #expect(TogetherSync.correction(local: 10.0, expected: 10.15) == .rate(1.05))
            #expect(TogetherSync.correction(local: 10.0, expected: 12.0) == .rate(1.05))
            #expect(TogetherSync.correction(local: 10.0, expected: 12.0001) == .seek(to: 12.0001))
            // exactly on the limits (no rounding noise in the drift): 150 ms and 2 s are inclusive, as is 50 ms of a nudge in force
            #expect(TogetherSync.correction(local: 0, expected: 0.15) == .rate(1.05))
            #expect(TogetherSync.correction(local: 0.15, expected: 0) == .rate(0.95))
            #expect(TogetherSync.correction(local: 0, expected: 2) == .rate(1.05))
            #expect(TogetherSync.correction(local: 2, expected: 0) == .rate(0.95))
            #expect(TogetherSync.correction(local: 0, expected: 0.05, rateActive: true) == .rate(1.05))
        }

        @Test func aNudgeInForceGoesOnUntilTheDriftIsUnderFiftyMs() {
            #expect(TogetherSync.correction(local: 10.1, expected: 10.0) == .none)
            #expect(TogetherSync.correction(local: 10.1, expected: 10.0, rateActive: true) == .rate(0.95))
            #expect(TogetherSync.correction(local: 10.0, expected: 10.06, rateActive: true) == .rate(1.05))
            #expect(TogetherSync.correction(local: 10.0, expected: 10.04, rateActive: true) == .none)
            #expect(TogetherSync.correction(local: 10.0, expected: 13.0, rateActive: true) == .seek(to: 13.0))
        }

        @Test func theRatesAndLimitsAreThePlansNumbers() {
            #expect(TogetherSync.rateSlow == 0.95)
            #expect(TogetherSync.rateFast == 1.05)
            #expect(TogetherSync.ignoreDriftSec == 0.15)
            #expect(TogetherSync.seekDriftSec == 2.0)
            #expect(TogetherSync.releaseDriftSec == 0.05)
            #expect(TogetherSync.bufferWaitSec == 1.0)
            #expect(TogetherSync.startWithoutMs == 20_000)
        }

        // estimateOffset

        /// A round trip of `rtt` ms that left at `sent` and was answered at the server time that makes the offset `offset`.
        private func sample(_ sent: Int64, rtt: Int64, offset: Int64) -> ClockSample {
            ClockSample(sentMs: sent, serverMs: sent + rtt / 2 + offset, recvMs: sent + rtt)
        }

        @Test func estimateOffsetOfOneSampleIsItsOffset() {
            #expect(near(TogetherSync.estimateOffset([sample(10_000, rtt: 40, offset: 1_500)]), 1_500))
        }

        @Test func estimateOffsetIgnoresAnOutlier() {
            let samples = [
                sample(1_000, rtt: 40, offset: 1_500),
                sample(2_000, rtt: 44, offset: 1_502),
                sample(3_000, rtt: 900, offset: 1_900), // a slow answer that landed asymmetric
                sample(4_000, rtt: 38, offset: 1_498),
                sample(5_000, rtt: 42, offset: 1_501),
            ]
            #expect(near(TogetherSync.estimateOffset(samples), 1_501))
        }

        @Test func estimateOffsetOfAnEvenCountIsTheMeanOfTheMiddleTwo() {
            let samples = [
                sample(1_000, rtt: 40, offset: 100), sample(2_000, rtt: 40, offset: 110),
                sample(3_000, rtt: 40, offset: 500), sample(4_000, rtt: 40, offset: 90),
            ]
            #expect(near(TogetherSync.estimateOffset(samples), 105))
        }

        @Test func estimateOffsetWithoutSamplesIsZero() {
            #expect(TogetherSync.estimateOffset([]) == 0)
        }

        @Test func theOffsetIsServerMinusTheMidpointOfTheRoundTrip() {
            // Sent at 1000, answered at 1100 by a server clock reading 5090: the midpoint 1050 is 4040 behind it.
            #expect(near(TogetherSync.estimateOffset([ClockSample(sentMs: 1_000, serverMs: 5_090, recvMs: 1_100)]), 4_040))
        }
    }

    // MARK: ducking

    /// The film's volume while somebody speaks: −12 dB for another member, −6 dB for this device's own voice.
    @Suite struct Ducking {
        /// The gains `apply` was given.
        final class Applied: @unchecked Sendable {
            var values: [Double] = []
        }

        private let applied = Applied()
        private let ducker: Ducker
        private let full = 1.0
        private let ducked = TogetherBalance.duckGain(0.5)
        private let ownDucked = TogetherBalance.selfDuckGain(0.5)
        private let swing = 1 - TogetherBalance.duckGain(0.5)

        init() {
            let log = applied
            ducker = Ducker { log.values.append($0) }
        }

        private func gain(at nowMs: Int64) -> Double {
            ducker.tick(nowMs: nowMs)
            return ducker.gain
        }

        @Test func theFilmStartsAtFullGainAndNothingIsApplied() {
            ducker.tick(nowMs: 0)
            ducker.tick(nowMs: 5_000)
            #expect(ducker.gain == full)
            #expect(applied.values.isEmpty)
        }

        @Test func anotherMembersSpeechDucksTheFilmToTheDefaultLevelInOneHundredFiftyMs() {
            ducker.remoteLevel(0.5, nowMs: 0)
            #expect(near(gain(at: 75), 1 - swing / 2, 1e-3))
            #expect(near(gain(at: 150), ducked))
            #expect(near(applied.values.last ?? 0, ducked))
        }

        @Test func theGainStaysDuckedWhileTheSpeechGoesOn() {
            for t in stride(from: Int64(0), through: 1_000, by: 50) { ducker.remoteLevel(0.3, nowMs: t) }
            #expect(near(gain(at: 1_000), ducked))
            #expect(near(gain(at: 1_150), ducked))
        }

        @Test func aLevelUnderTheThresholdIsNotSpeech() {
            ducker.remoteLevel(0.039, nowMs: 0)
            #expect(gain(at: 500) == full)
            #expect(applied.values.isEmpty)
        }

        @Test func aLevelAtTheThresholdIsSpeech() {
            ducker.remoteLevel(0.04, nowMs: 0)
            #expect(near(gain(at: 150), ducked))
        }

        @Test func theFilmComesBackOverSixHundredMsAfterEightHundredMsOfSilence() {
            // The last loud reading at 500; speech is held to 700; 800 ms of silence to 1500; full again at 2100.
            for t in stride(from: Int64(0), through: 500, by: 50) { ducker.remoteLevel(0.5, nowMs: t) }
            #expect(near(gain(at: 1_499), ducked))
            #expect(near(gain(at: 1_800), ducked + (1 - ducked) * 0.5))
            #expect(near(gain(at: 2_100), full))
            #expect(gain(at: 5_000) == full)
            #expect(applied.values.last == full)
        }

        @Test func aGapShorterThanTheSilenceDoesNotLetTheFilmBack() {
            ducker.remoteLevel(0.5, nowMs: 0)
            #expect(near(gain(at: 900), ducked))
            ducker.remoteLevel(0.5, nowMs: 900)
            #expect(near(gain(at: 1_700), ducked))
            // Only the fall was ever applied, never a rise.
            #expect(applied.values.count == 1)
        }

        @Test func theAttackIsALineFromWhereTheGainIs() {
            ducker.remoteLevel(0.5, nowMs: 0)
            #expect(near(gain(at: 100), 1 - swing * 100 / 150))
        }

        @Test func aSparseTickSeesTheWholeStoryBetween() {
            // Speech 0..200, silence to 1000, then up over 600 ms: 300 ms into the way up at 1300.
            ducker.remoteLevel(0.5, nowMs: 0)
            #expect(near(gain(at: 1_300), ducked + swing * 0.5))
            #expect(near(gain(at: 1_600), full))
        }

        @Test func speechThatReturnsDuringTheReleaseDucksFromWhereTheGainIs() {
            ducker.remoteLevel(0.5, nowMs: 0)
            #expect(near(gain(at: 1_300), 1 - swing / 2))
            ducker.remoteLevel(0.5, nowMs: 1_300)
            // 40 ms of the 150 ms swing, then what is left of it takes 75 ms in all.
            #expect(near(gain(at: 1_340), 1 - swing / 2 - swing * 40 / 150))
            #expect(near(gain(at: 1_375), ducked))
        }

        @Test func ownVoiceDucksTheFilmHalfAsFarInDecibels() {
            ducker.selfLevel(0.2, nowMs: 0)
            #expect(near(gain(at: 50), 1 - swing * 50 / 150, 1e-3))
            #expect(near(gain(at: 150), ownDucked))
            #expect(near(gain(at: 199), ownDucked))
        }

        @Test func ownVoiceComesBackLikeTheOthers() {
            ducker.selfLevel(0.2, nowMs: 0)
            #expect(near(gain(at: 1_000), ownDucked))
            #expect(near(gain(at: 1_600), 1.0))
        }

        @Test func whenBothSpeakTheLowerGainWins() {
            ducker.selfLevel(0.2, nowMs: 0)
            ducker.remoteLevel(0.2, nowMs: 0)
            #expect(near(gain(at: 150), ducked))
        }

        @Test func whenOthersStopWhileOwnVoiceGoesOnTheGainRisesToOwnLevel() {
            ducker.remoteLevel(0.5, nowMs: 0)
            for t in stride(from: Int64(0), through: 2_000, by: 50) { ducker.selfLevel(0.2, nowMs: t) }
            #expect(near(gain(at: 2_000), ownDucked))
        }

        @Test func aReadingFromThePastIsReadAsNow() {
            ducker.tick(nowMs: 1_000)
            ducker.remoteLevel(0.5, nowMs: 500)
            #expect(near(gain(at: 1_150), ducked))
        }

        @Test func applyIsCalledOnlyWhenTheGainChanged() {
            ducker.remoteLevel(0.5, nowMs: 0)
            ducker.tick(nowMs: 150)
            let count = applied.values.count
            ducker.tick(nowMs: 150)
            ducker.tick(nowMs: 160)
            #expect(applied.values.count == count)
        }

        @Test func theThresholdsAreThePlansNumbers() {
            #expect(Ducker.levelThreshold == 0.04)
            #expect(Ducker.holdMs == 200)
            #expect(Ducker.attackMs == 150)
            #expect(Ducker.silenceMs == 800)
            #expect(Ducker.releaseMs == 600)
            #expect(Ducker.remoteSustainMs == 200)
        }

        /// A voice has to last 200 ms at the threshold before it ducks: a short leak of the film through a
        /// microphone is not speech.
        @Test func aShortLeakDoesNotDuckButASustainedVoiceDoes() {
            let log = applied
            let sustained = Ducker(remoteSustainMs: Ducker.remoteSustainMs) { log.values.append($0) }
            // 150 ms loud (readings every 50 ms), then quiet: nothing was ever applied
            for t in stride(from: Int64(0), through: 150, by: 50) { sustained.remoteLevel(0.2, nowMs: t) }
            sustained.remoteLevel(0.0, nowMs: 200)
            sustained.tick(nowMs: 2_000)
            #expect(sustained.gain == full)
            #expect(applied.values.isEmpty)

            // loud for 200 ms without a gap: it counts from the reading that completes the 200 ms, and the ramp starts there
            for t in stride(from: Int64(3_000), through: 3_200, by: 50) { sustained.remoteLevel(0.2, nowMs: t) }
            sustained.tick(nowMs: 3_350)
            #expect(near(sustained.gain, ducked))
        }

        @Test func aGapRestartsTheSustainOfAVoiceThatDidNotCountYet() {
            let sustained = Ducker(remoteSustainMs: Ducker.remoteSustainMs) { _ in }
            sustained.remoteLevel(0.2, nowMs: 0)
            sustained.remoteLevel(0.2, nowMs: 100)
            sustained.remoteLevel(0.0, nowMs: 150)
            sustained.remoteLevel(0.2, nowMs: 200)
            sustained.remoteLevel(0.2, nowMs: 300)
            sustained.tick(nowMs: 1_000)
            #expect(sustained.gain == full)
        }

        @Test func aVoiceThatCountsIsHeldThroughAShortGap() {
            let sustained = Ducker(remoteSustainMs: Ducker.remoteSustainMs) { _ in }
            for t in stride(from: Int64(0), through: 200, by: 50) { sustained.remoteLevel(0.2, nowMs: t) }
            // a breath between words, shorter than the hold: the next loud reading goes on at once
            sustained.remoteLevel(0.0, nowMs: 250)
            sustained.remoteLevel(0.2, nowMs: 300)
            sustained.remoteLevel(0.0, nowMs: 350)
            sustained.tick(nowMs: 1_000)
            #expect(near(sustained.gain, ducked))
        }

        @Test func ownVoiceNeverWaitsForTheSustain() {
            let sustained = Ducker(remoteSustainMs: Ducker.remoteSustainMs) { _ in }
            sustained.selfLevel(0.2, nowMs: 0)
            sustained.tick(nowMs: 150)
            #expect(near(sustained.gain, ownDucked))
        }

        /// Without a sustain (the default) a single loud reading ducks, as before.
        @Test func withoutASustainASingleLoudReadingDucks() {
            ducker.remoteLevel(0.2, nowMs: 0)
            #expect(near(gain(at: 150), ducked))
        }

        /// The hold counts as speech and the 0.8 s of silence starts after it: a last loud reading at 0 keeps the
        /// film down to 200 + 800 = 1000 ms and no rise has begun at 999.
        @Test func theHoldCountsAsSpeechAndTheSilenceStartsAfterIt() {
            ducker.remoteLevel(0.5, nowMs: 0)
            #expect(near(gain(at: 999), ducked))
            #expect(near(gain(at: 1_000), ducked))
            #expect(gain(at: 1_001) > ducked)
        }
    }

    // MARK: data channel

    /// The room's data channel: the JSON every platform sends and reads.
    @Suite struct Channel {
        private let state = TogetherState(itemId: 7, position: 61.25, rate: 1, playing: true, atMs: 1_700_000_000_123, by: 2, seq: 9)

        private func object(_ message: TogetherMessage) throws -> [String: Any] {
            try #require(try JSONSerialization.jsonObject(with: TogetherProtocol.encode(message)) as? [String: Any])
        }

        @Test func stateIsWrittenWithTheKindInTAndTheStateInS() throws {
            let obj = try object(.state(state))
            #expect(Set(obj.keys) == ["t", "s"])
            #expect(obj["t"] as? String == "state")
            let s = try #require(obj["s"] as? [String: Any])
            #expect(Set(s.keys) == ["itemId", "position", "rate", "playing", "atMs", "by", "seq"])
            #expect(s["itemId"] as? Int64 == 7)
            #expect(s["position"] as? Double == 61.25)
            #expect(s["rate"] as? Double == 1.0)
            #expect(s["playing"] as? Bool == true)
            #expect(s["atMs"] as? Int64 == 1_700_000_000_123)
            #expect(s["by"] as? Int64 == 2)
            #expect(s["seq"] as? Int64 == 9)
        }

        @Test func theServersOwnStateIsMarkedAndAnyOtherIsNot() throws {
            let marked = try object(.state(state, server: true))
            #expect(Set(marked.keys) == ["t", "s", "server"])
            #expect(marked["server"] as? Bool == true)
            // a state of a client's own has no such key at all
            #expect(try object(.state(state, server: false)).keys.contains("server") == false)
            let text = #"{"t":"state","s":{"seq":4},"server":true}"#
            #expect(TogetherProtocol.decode(text) == .state(TogetherState(seq: 4), server: true))
            #expect(TogetherProtocol.decode(text) != .state(TogetherState(seq: 4)))
            // only the literal true marks it
            for other in ["false", "1", "\"true\"", "null"] {
                #expect(TogetherProtocol.decode(#"{"t":"state","s":{"seq":4},"server":"#+other+"}") == .state(TogetherState(seq: 4)))
            }
        }

        @Test func reactWaitAndHelloAreWrittenWithTheirFields() throws {
            let react = try object(.react(TogetherProtocol.reactions[1], by: 3))
            #expect(Set(react.keys) == ["t", "e", "by"])
            #expect(react["t"] as? String == "react")
            #expect(react["e"] as? String == TogetherProtocol.reactions[1])
            #expect(react["by"] as? Int64 == 3)

            let wait = try object(.wait(by: 4, waiting: true))
            #expect(Set(wait.keys) == ["t", "by", "waiting"])
            #expect(wait["t"] as? String == "wait")
            #expect(wait["waiting"] as? Bool == true)

            let hello = try object(.hello)
            #expect(Set(hello.keys) == ["t"])
            #expect(hello["t"] as? String == "hello")
        }

        @Test func everyMessageReadsBackAsItWasWritten() {
            let messages: [TogetherMessage] = [
                .state(state), .state(state, server: true), .state(TogetherState()), .react(TogetherProtocol.reactions[0], by: 1), .wait(by: 5, waiting: false), .hello,
            ]
            for message in messages {
                #expect(TogetherProtocol.decode(TogetherProtocol.encode(message)) == message)
            }
        }

        @Test func aMessageFromAnotherPlatformReads() {
            let text = #"{"t":"state","s":{"itemId":12,"position":3.5,"rate":1,"playing":false,"atMs":1700000000000,"by":4,"seq":2}}"#
            #expect(TogetherProtocol.decode(text)
                == .state(TogetherState(itemId: 12, position: 3.5, rate: 1, playing: false, atMs: 1_700_000_000_000, by: 4, seq: 2)))
            #expect(TogetherProtocol.decode(#"{"t":"hello"}"#) == .hello)
            #expect(TogetherProtocol.decode(#"{"waiting":true,"by":2,"t":"wait"}"#) == .wait(by: 2, waiting: true))
        }

        @Test func aStateWithFieldsLeftOutReadsAsZeros() {
            #expect(TogetherProtocol.decode(#"{"t":"state","s":{"seq":4,"position":1.5}}"#)
                == .state(TogetherState(position: 1.5, seq: 4)))
            #expect(TogetherProtocol.decode(#"{"t":"state","s":{"playing":null}}"#) == .state(TogetherState()))
        }

        @Test func fieldsAMessageDoesNotKnowAreIgnored() {
            #expect(TogetherProtocol.decode(#"{"t":"hello","v":2}"#) == .hello)
            let heart = TogetherProtocol.reactions[4]
            #expect(TogetherProtocol.decode(#"{"t":"react","e":"\#(heart)","by":6,"extra":[1]}"#) == .react(heart, by: 6))
        }

        @Test func whatIsNotOurMessageReadsAsNil() {
            #expect(TogetherProtocol.decode("") == nil)
            #expect(TogetherProtocol.decode("not json") == nil)
            #expect(TogetherProtocol.decode("[1,2]") == nil)
            #expect(TogetherProtocol.decode(#"{"t":"newkind","x":1}"#) == nil)
            #expect(TogetherProtocol.decode(#"{"s":{"seq":1}}"#) == nil)
            #expect(TogetherProtocol.decode(#"{"t":"state"}"#) == nil)
            #expect(TogetherProtocol.decode(#"{"t":"react","by":1}"#) == nil)
            #expect(TogetherProtocol.decode(#"{"t":"wait","by":"x","waiting":true}"#) == nil)
            #expect(TogetherProtocol.decode(Data([0xC3, 0x28])) == nil)
        }

        @Test func aReactionOutsideTheFiveReadsAsNil() {
            #expect(TogetherProtocol.decode(#"{"t":"react","e":"🔥","by":1}"#) == nil)
            #expect(TogetherProtocol.decode(#"{"t":"react","e":"","by":1}"#) == nil)
            // The heart without its variation selector is another string.
            #expect(TogetherProtocol.decode(#"{"t":"react","e":"❤","by":1}"#) == nil)
        }

        @Test func theFiveReactionsAreExactlyThese() {
            let expected: [[UInt32]] = [[0x2764, 0xFE0F], [0x1F602], [0x1F62E], [0x1F622], [0x1F44F]]
            #expect(TogetherProtocol.reactions.map { $0.unicodeScalars.map(\.value) } == expected)
            #expect(TogetherProtocol.reactionMs == 2_000)
        }
    }

    // MARK: server calls

    /// The calls of «Смотреть вместе» against the answers the server writes.
    @Suite struct Calls {
        /// A client on a unique stub host.
        private struct Harness {
            let client: APIClient
            let stub: Stub

            init(token: String? = "tok", _ handler: @escaping @Sendable (Stub.Seen) -> Stub.Outcome) {
                let host = Stub.host()
                let base = URL(string: "http://\(host):8420")!
                stub = Stub(handler)
                Stub.register(stub, host: host)
                client = APIClient(resolver: AddressResolver(addresses: [base], probe: { _ in nil }), token: token,
                                   session: Stub.session(), plainSession: Stub.session())
            }

            /// Answers every request with `body`.
            init(_ body: String, status: Int = 200) {
                self.init { _ in .respond(.json(body, status: status)) }
            }
        }

        /// What the server writes, kept in `Fixtures/together-*.json` (the same files are in the Android app's tests): the
        /// session of Мама (profile 2) who asked Дядя (profile 3) to watch Шрек (title 42).
        private static let mama = TogetherProfile(id: 2, name: "Мама", avatar: "grad-1", photo: "/api/profiles/2/photo?v=3")
        private static let shrek = TogetherItem(id: 42, title: "Шрек", poster: "/api/images/0123456789abcdef0123456789abcdef01234567.jpg")

        /// The state a session starts with: the title, paused at 0, by the host, seq 0.
        private let startState = TogetherState(itemId: 42, position: 0, rate: 1, playing: false, atMs: 1_797_541_200_000, by: 2, seq: 0)
        /// The state Мама put at seq 2.
        private let heldState = TogetherState(itemId: 42, position: 120.5, rate: 1, playing: true, atMs: 1_797_541_260_000, by: 2, seq: 2)
        /// Our own state to offer: seq 3, a little further on.
        private let state = TogetherState(itemId: 42, position: 130, rate: 1, playing: true, atMs: 1_797_541_270_000, by: 3, seq: 3)

        /// The members of the session before and after Дядя's join.
        private func members(_ papa: String) -> [TogetherMember] {
            [TogetherMember(id: 2, name: "Мама", avatar: "grad-1", photo: "/api/profiles/2/photo?v=3", status: TogetherStatus.joined),
             TogetherMember(id: 3, name: "Дядя", avatar: "grad-3", photo: nil, status: papa)]
        }

        private func expectView(_ view: TogetherSessionView, from: TogetherProfile?, papa: String, state: TogetherState, serverMs: Int64) {
            #expect(view.id == 9)
            #expect(view.item == Self.shrek)
            #expect(view.host == Self.mama)
            #expect(view.from == from)
            #expect(view.members == members(papa))
            #expect(view.state == state)
            #expect(view.serverMs == serverMs)
        }

        /// The host's view of the session just made (`POST /api/me/together`, `GET /api/me/together/{id}`).
        private func expectHostView(_ view: TogetherSessionView) {
            expectView(view, from: nil, papa: TogetherStatus.invited, state: startState, serverMs: 1_797_541_200_321)
        }

        /// Дядя's view of it while the invitation stands: the same, and who asked.
        private func expectInvitedView(_ view: TogetherSessionView) {
            expectView(view, from: Self.mama, papa: TogetherStatus.invited, state: startState, serverMs: 1_797_541_200_654)
        }

        private func json(_ data: Data?) throws -> [String: Any] {
            let data = try #require(data)
            return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        }

        private func expectAsks(_ seen: Stub.Seen?, _ method: String, _ path: String) throws {
            let seen = try #require(seen)
            #expect(seen.method == method)
            #expect(seen.path == path)
            #expect(seen.header("Authorization") == "Bearer tok")
        }

        // config

        @Test func configSaysWhetherTheVoiceServiceIsThere() async throws {
            let h = Harness(try fixtureText("together-config"))
            let config = try await h.client.togetherConfig()
            #expect(config.available)
            #expect(config.admin == nil)
            try expectAsks(h.stub.requests.first, "GET", "/api/me/together/config")
        }

        @Test func configGivesAnAdminTheComposeBlockAndTheReason() async throws {
            let h = Harness(try fixtureText("together-config-admin-down"))
            let config = try await h.client.togetherConfig()
            #expect(!config.available)
            let block = try #require(config.admin?.block)
            #expect(block.hasPrefix("# The voice service, beside the Antresol service in the compose file:\n  together-voice:\n"))
            #expect(block.contains("image: livekit/livekit-server:v1.14.1"))
            // the sample's key pair is an obvious placeholder, the same in both apps
            #expect(block.contains(#""APIexample": "secretexample""#))
            #expect(config.admin?.reason == "Голосовой сервис не отвечает")
        }

        @Test func anAdminOfAServerWhoseVoiceServiceAnswersGetsNoReason() async throws {
            let h = Harness(try fixtureText("together-config-admin"))
            let config = try await h.client.togetherConfig()
            #expect(config.available)
            #expect(config.admin?.reason == "")
            #expect(config.admin?.block.contains("VAULT_TOGETHER_RTC_URL: http://host.docker.internal:7880") == true)
            #expect(config.admin?.block.contains(#""APIexample": "secretexample""#) == true)
        }

        @Test(arguments: [404, 405]) func aServerWithoutTheFeatureIsNotAvailable(status: Int) async throws {
            let h = Harness(#"{"error":"not found"}"#, status: status)
            #expect(try await h.client.togetherConfig().available == false)
        }

        @Test(arguments: [401, 403, 500]) func otherFailuresOfTheConfigThrow(status: Int) async throws {
            let h = Harness(#"{"error":"no"}"#, status: status)
            await #expect(throws: APIError.self) { try await h.client.togetherConfig() }
        }

        // people

        @Test func peopleAreListedForATitleWithTheReasonsOfTheGreyOnes() async throws {
            let h = Harness(try fixtureText("together-people"))
            let people = try await h.client.togetherPeople(itemId: 42)
            #expect(people == [
                TogetherPerson(id: 3, name: "Дядя", avatar: "grad-3", photo: nil, isKid: false, ok: true),
                TogetherPerson(id: 5, name: "Мара", avatar: "grad-4", photo: "/api/profiles/5/photo?v=2", isKid: false, ok: true),
                TogetherPerson(id: 4, name: "Вася", avatar: "grad-2", photo: nil, isKid: true, ok: false, reason: "не подходит по возрасту"),
            ])
            #expect(people[0].reason == nil)
            let seen = try #require(h.stub.requests.first)
            try expectAsks(seen, "GET", "/api/me/together/people")
            #expect(seen.url.query == "item=42")
        }

        @Test func aPersonTheAppCannotReadIsLeftOut() async throws {
            let h = Harness(#"[{"id":3,"name":"A"},{"name":"no id"},{"id":5,"name":"C","ok":false}]"#)
            let people = try await h.client.togetherPeople(itemId: 1)
            #expect(people.map(\.id) == [3, 5])
            #expect(people[0].ok, "ok is true unless the server says no")
        }

        // create

        @Test func createSendsTheTitleAndTheInvitedAndReadsTheSession() async throws {
            let h = Harness(try fixtureText("together-session"), status: 201)
            expectHostView(try await h.client.startTogether(itemId: 42, invite: [3]))
            let seen = try #require(h.stub.requests.first)
            try expectAsks(seen, "POST", "/api/me/together")
            #expect(seen.header("Content-Type") == "application/json")
            let body = try json(seen.body)
            #expect(Set(body.keys) == ["itemId", "invite"])
            #expect(body["itemId"] as? Int == 42)
            #expect(body["invite"] as? [Int] == [3])
        }

        @Test func aRefusedCreateCarriesTheServersText() async throws {
            let h = Harness(#"{"error":"Позвать «Вася» нельзя: не подходит по возрасту"}"#, status: 403)
            await #expect(throws: APIError.forbidden("Позвать «Вася» нельзя: не подходит по возрасту", remotePasswordless: false)) {
                try await h.client.startTogether(itemId: 42, invite: [4])
            }
        }

        @Test func aCreateOfTooManyIsRefusedWith409() async throws {
            let h = Harness(#"{"error":"В сеансе не больше четырёх участников"}"#, status: 409)
            await #expect(throws: APIError.server(status: 409, message: "В сеансе не больше четырёх участников")) {
                try await h.client.startTogether(itemId: 42, invite: [3, 4, 5, 6])
            }
        }

        @Test func aServerWithoutAVoiceServiceRefusesWith503() async throws {
            let h = Harness(#"{"error":"Голосовой сервис не настроен"}"#, status: 503)
            await #expect(throws: APIError.server(status: 503, message: "Голосовой сервис не настроен")) {
                try await h.client.startTogether(itemId: 42, invite: [3])
            }
        }

        // sessions

        @Test func aSessionIsReadWithItsMembersAndHeldState() async throws {
            let h = Harness(try fixtureText("together-session"))
            expectHostView(try await h.client.togetherSession(id: 9))
            try expectAsks(h.stub.requests.first, "GET", "/api/me/together/9")
        }

        @Test func anInvitedProfileSeesWhoAskedIt() async throws {
            let h = Harness(try fixtureText("together-session-invited"))
            expectInvitedView(try await h.client.togetherSession(id: 9))
        }

        @Test func aTitleTheProfileMayNotSeeComesWithoutText() async throws {
            let h = Harness(#"{"id":9,"item":{"id":42,"title":"","poster":""},"host":{"id":2,"name":"Мама","avatar":"grad-1"},"members":[],"state":{"itemId":42,"position":0,"rate":1,"playing":false,"atMs":1,"by":2,"seq":0},"serverMs":5}"#)
            #expect(try await h.client.togetherSession(id: 9).item == TogetherItem(id: 42, title: "", poster: ""))
        }

        @Test func aMemberTheAppCannotReadIsLeftOutOfTheView() async throws {
            let h = Harness(#"{"id":9,"members":[{"id":2,"status":"joined"},{"status":"invited"},{"id":4,"status":"declined"}]}"#)
            #expect(try await h.client.togetherSession(id: 9).members.map(\.id) == [2, 4])
        }

        @Test func mineListsTheSessionsForTheBannerWithWhoAsked() async throws {
            let h = Harness(try fixtureText("together-sessions"))
            let sessions = try await h.client.togetherSessions()
            #expect(sessions.map(\.id) == [9, 12])
            expectInvitedView(sessions[0])
            #expect(sessions[1].from == nil)
            #expect(sessions[1].members.map(\.status) == [TogetherStatus.joined, TogetherStatus.joined])
            try expectAsks(h.stub.requests.first, "GET", "/api/me/together")
        }

        @Test func noSessionsIsAnEmptyList() async throws {
            let h = Harness("[]")
            #expect(try await h.client.togetherSessions().isEmpty)
        }

        // join, leave, decline, invite

        @Test func joinGivesTheSessionAndTheVoiceRoom() async throws {
            let h = Harness(try fixtureText("together-join"))
            let join = try await h.client.joinTogether(id: 9)
            expectView(join.session, from: nil, papa: TogetherStatus.joined, state: heldState, serverMs: 1_797_541_261_000)
            #expect(join.rtc.url == "https://antresol.example/api/together/rtc")
            #expect(join.rtc.token.split(separator: ".").count == 3)
            let seen = try #require(h.stub.requests.first)
            try expectAsks(seen, "POST", "/api/me/together/9/join")
            #expect(seen.body == nil || seen.body?.isEmpty == true)
        }

        @Test func aFullSessionRefusesTheJoinWith409() async throws {
            let h = Harness(#"{"error":"Сеанс заполнен"}"#, status: 409)
            await #expect(throws: APIError.server(status: 409, message: "Сеанс заполнен")) {
                try await h.client.joinTogether(id: 9)
            }
        }

        @Test func anOldInvitationRefusesTheJoinWith410() async throws {
            let h = Harness(#"{"error":"Приглашение устарело"}"#, status: 410)
            await #expect(throws: APIError.server(status: 410, message: "Приглашение устарело")) {
                try await h.client.joinTogether(id: 9)
            }
        }

        @Test func aTitleTheProfileMayNotWatchRefusesTheJoinWith403() async throws {
            let h = Harness(#"{"error":"Этот тайтл вам недоступен: не подходит по возрасту"}"#, status: 403)
            await #expect(throws: APIError.forbidden("Этот тайтл вам недоступен: не подходит по возрасту", remotePasswordless: false)) {
                try await h.client.joinTogether(id: 9)
            }
        }

        @Test func leaveAndDeclineAnswerWithoutABody() async throws {
            let empty = Harness { _ in .respond(.data(Data(), status: 204)) }
            try await empty.client.leaveTogether(id: 9)
            try expectAsks(empty.stub.requests.first, "POST", "/api/me/together/9/leave")
            let declined = Harness { _ in .respond(.data(Data(), status: 204)) }
            try await declined.client.declineTogether(id: 9)
            try expectAsks(declined.stub.requests.first, "POST", "/api/me/together/9/decline")
        }

        @Test func aJoinedProfileCannotDeclineWith409() async throws {
            let h = Harness(#"{"error":"Вы уже в сеансе"}"#, status: 409)
            await #expect(throws: APIError.server(status: 409, message: "Вы уже в сеансе")) {
                try await h.client.declineTogether(id: 9)
            }
        }

        @Test func inviteSendsTheUsers() async throws {
            let h = Harness { _ in .respond(.data(Data(), status: 204)) }
            try await h.client.inviteToTogether(id: 9, users: [5, 6])
            let seen = try #require(h.stub.requests.first)
            try expectAsks(seen, "POST", "/api/me/together/9/invite")
            let body = try json(seen.body)
            #expect(Set(body.keys) == ["users"])
            #expect(body["users"] as? [Int] == [5, 6])
        }

        // state

        @Test func aStateTheServerKeptComesBackAsAccepted() async throws {
            // the server answers 200 with the state it holds: the profile that put it is `by`, the seq is the one sent
            let h = Harness(try fixtureText("together-state"))
            var offered = heldState
            offered.by = 0
            #expect(try await h.client.putTogetherState(id: 9, state: offered) == .accepted(heldState))
            let seen = try #require(h.stub.requests.first)
            try expectAsks(seen, "PUT", "/api/me/together/9/state")
            #expect(seen.header("Content-Type") == "application/json")
            let body = try json(seen.body)
            #expect(Set(body.keys) == ["itemId", "position", "rate", "playing", "atMs", "by", "seq"])
            #expect(body["seq"] as? Int == 2)
            #expect(body["itemId"] as? Int == 42)
            #expect(body["atMs"] as? Int64 == 1_797_541_260_000)
        }

        @Test func aStaleStateComesBackWithTheServersOwn() async throws {
            let h = Harness(try fixtureText("together-state-stale"), status: 409)
            let result = try await h.client.putTogetherState(id: 9, state: state)
            guard case .stale(let current) = result else {
                Issue.record("a 409 with a state must be stale, got \(result)")
                return
            }
            #expect(current == heldState)
            #expect(result.state == current)
        }

        @Test func a409ThatIsNoStateIsAnError() async throws {
            let h = Harness(#"{"error":"Сеанс закрыт"}"#, status: 409)
            await #expect(throws: APIError.server(status: 409, message: "Сеанс закрыт")) {
                try await h.client.putTogetherState(id: 9, state: state)
            }
        }

        @Test func anInvitedProfileMayNotPutAState() async throws {
            let h = Harness(#"{"error":"Вы не в сеансе"}"#, status: 403)
            await #expect(throws: APIError.forbidden("Вы не в сеансе", remotePasswordless: false)) {
                try await h.client.putTogetherState(id: 9, state: state)
            }
        }

        @Test func aRefusedStateIsAnError() async throws {
            let h = Harness(#"{"error":"Не найдено"}"#, status: 404)
            await #expect(throws: APIError.notFound("Не найдено")) {
                try await h.client.putTogetherState(id: 9, state: state)
            }
        }

        // clock

        @Test func clockIsTheServersMilliseconds() async throws {
            let h = Harness(try fixtureText("together-clock"))
            #expect(try await h.client.togetherClock() == 1_797_541_200_123)
            try expectAsks(h.stub.requests.first, "GET", "/api/me/together/clock")
        }

        @Test func sampleClockTakesTheDevicesClockBeforeAndAfter() async throws {
            let h = Harness(#"{"serverMs":5000}"#)
            let times = Mutex<[Int64]>([1_000, 1_080])
            let sample = try await h.client.sampleTogetherClock { times.withLock { $0.removeFirst() } }
            #expect(sample == ClockSample(sentMs: 1_000, serverMs: 5_000, recvMs: 1_080))
            #expect(near(TogetherSync.estimateOffset([sample]), 3_960))
        }

        // errors

        @Test func aRefusedTokenIsAnUnauthorizedError() async throws {
            let h = Harness(#"{"error":"unauthorized"}"#, status: 401)
            await #expect(throws: APIError.unauthorized("unauthorized")) { try await h.client.togetherSessions() }
        }

        @Test func aBodyThatIsNotTheExpectedJSONIsADecodingError() async throws {
            let h = Harness("<html>captive portal</html>")
            await #expect(throws: APIError.self) { try await h.client.togetherSession(id: 9) }
        }

        /// Starts, joins and leaves are not a change of what the app keeps (Главная, the lists): they leave it alone.
        @Test func writesOfASessionLeaveTheKeptAnswersAlone() {
            #expect(ResponseCache.change(method: "POST", path: "/api/me/together") == nil)
            #expect(ResponseCache.change(method: "POST", path: "/api/me/together/9/join") == nil)
            #expect(ResponseCache.change(method: "POST", path: "/api/me/together/9/leave") == nil)
            #expect(ResponseCache.change(method: "PUT", path: "/api/me/together/9/state") == nil)
            #expect(ResponseCache.cacheable("/api/me/together") == false)
        }
    }

    // MARK: events

    /// The `together.*` events of the stream.
    @Suite struct Events {
        private func parse(_ text: String) -> [ServerEvent] {
            var parser = EventParser()
            return text.split(separator: "\n", omittingEmptySubsequences: false).compactMap { parser.feed(line: String($0)) }
        }

        @Test func invitedChangedAndEndedWithTheirJSON() throws {
            let events = parse(try fixtureText("sse-together", ext: "txt"))
            #expect(events.map(\.type) == ["together.invited", "together.changed", "together.ended"])
            #expect(ServerEvent.togetherInvited == "together.invited")
            #expect(ServerEvent.togetherChanged == "together.changed")
            #expect(ServerEvent.togetherEnded == "together.ended")
            #expect(events[0].together == .invited(TogetherInvited(
                sessionId: 9,
                from: TogetherProfile(id: 2, name: "Мама", avatar: "grad-1", photo: "/api/profiles/2/photo?v=3"),
                item: TogetherItem(id: 42, title: "Шрек", poster: "/api/images/0123456789abcdef0123456789abcdef01234567.jpg"),
                userIds: [3])))
            #expect(events[1].together == .changed(TogetherSessionEvent(sessionId: 9, userIds: [2, 3])))
            #expect(events[2].together == .ended(TogetherSessionEvent(sessionId: 9, userIds: [2, 3])))
            #expect(events.compactMap(\.together).map(\.sessionId) == [9, 9, 9])
        }

        @Test func whatIsNotATogetherEventReadsAsNil() {
            func event(_ type: String, _ json: String) -> ServerEvent { ServerEvent(type: type, data: Data(json.utf8)) }
            #expect(event("together.ended", #"{"userIds":[1]}"#).together == nil)
            #expect(event("together.changed", "not json").together == nil)
            #expect(event("together.invited", "").together == nil)
            #expect(event("library.updated", "{}").together == nil)
            #expect(event("request.changed", #"{"sessionId":9}"#).together == nil)
        }
    }
}

private extension TogetherProtocol {
    /// The channel carries bytes; the tests write their messages as text.
    static func decode(_ text: String) -> TogetherMessage? { decode(Data(text.utf8)) }
}
