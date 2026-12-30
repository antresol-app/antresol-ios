import Foundation
import Testing
@testable import VaultCore

/// The voice's diagnostics: the window's means from the receiver's counters, the estimated mouth-to-ear, what the
/// server is sent.
@Suite struct TogetherVoiceDiagTests {
    @Test func theWindowsMeansComeFromTheLastCounters() {
        let now = 1_700_000_000_000.0
        // seconds summed over the samples: 4 800 s over 48 000 is 100 ms each
        let first = TogetherInboundCounters(jitterBufferDelay: 4_800, jitterBufferTargetDelay: 2_400, jitterBufferEmittedCount: 48_000,
                                            estimatedPlayoutTimestamp: TogetherInboundCounters.ntpUnixMs + now - 2_100)
        let v1 = first.voice(since: nil, nowMs: now)
        #expect(v1.jbMs == 100 && v1.jbTargetMs == 50 && v1.e2eMs == 2_100 && v1.emitted == 48_000)
        // the next window: the buffer grew to 2 s
        let next = TogetherInboundCounters(jitterBufferDelay: 4_800 + 96_000, jitterBufferTargetDelay: 4_800, jitterBufferEmittedCount: 96_000,
                                           packetsLost: 3, concealedSamples: 960, totalSamplesReceived: 96_000)
        let v2 = next.voice(since: first, nowMs: now + 5_000)
        #expect(v2 == TogetherVoiceDiagIn(jbMs: 2_000, jbTargetMs: 50, lost: 3, concealed: 960, samples: 96_000, emitted: 96_000))
        // nothing emitted in the window: no means
        #expect(next.voice(since: next, nowMs: now).jbMs == nil)
    }

    @Test func wordsAndMillisecondsAreWhatTheServerTakes() {
        #expect(TogetherVoiceDiag.word("BluetoothA2DPOutput") == "BluetoothA2DPOutput")
        #expect(TogetherVoiceDiag.word("Мамины AirPods") == nil)
        #expect(TogetherVoiceDiag.word(String(repeating: "a", count: 41)) == nil)
        #expect(TogetherVoiceDiag.word("") == nil)
        #expect(TogetherVoiceDiag.ms(seconds: 0.18245) == 182.5)
        #expect(TogetherVoiceDiag.ms(seconds: -1) == nil && TogetherVoiceDiag.ms(seconds: .nan) == nil)
    }

    @Test func theReportLeavesOutWhatWasNotRead() throws {
        var d = TogetherVoiceDiag()
        d.in = "MicrophoneBuiltIn"
        d.echoIn = true
        d.voices = [TogetherVoiceDiagIn(jbMs: 40)]
        let json = try JSONSerialization.jsonObject(with: APIClient.encoder.encode(d)) as? [String: Any]
        #expect(json?["platform"] as? String == "ios")
        #expect(json?["in"] as? String == "MicrophoneBuiltIn")
        #expect(json?["echoIn"] as? Bool == true)
        #expect(json?["out"] == nil && json?["rttMs"] == nil)
        #expect((json?["voices"] as? [[String: Any]])?.first?.keys.sorted() == ["jbMs"])
    }
}

/// Which stream of a stats report the diagnostics read (the iOS report said `out_pkts=0` and `emit=0` for a whole
/// session while the browser received the iPhone's voice: the first entry of the report is not always the live one).
@Suite struct TogetherRtpStreamTests {
    struct Fixture: Decodable {
        var outboundOldFirst: [TogetherRtpStream]
        var outboundLiveFirst: [TogetherRtpStream]
        var outboundWithVideo: [TogetherRtpStream]
        var outboundNoKind: [TogetherRtpStream]
        var inboundOldFirst: [TogetherRtpStream]
        var inboundNothingCounted: [TogetherRtpStream]
        var empty: [TogetherRtpStream]
    }

    private func fixture() throws -> Fixture {
        let url = try #require(Bundle.module.url(forResource: "diag-rtp-streams-ios", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
    }

    @Test func theLiveStreamIsReadWhateverThePlaceOfTheOldOne() throws {
        let f = try fixture()
        #expect(TogetherRtpStream.liveAudio(f.outboundOldFirst) == 1)
        #expect(TogetherRtpStream.liveAudio(f.outboundLiveFirst) == 0)
        #expect(TogetherRtpStream.liveAudio(f.inboundOldFirst) == 1)
        #expect(f.outboundOldFirst[TogetherRtpStream.liveAudio(f.outboundOldFirst)!].counter == 2500)
    }

    @Test func anotherKindIsNotTheVoice() throws {
        let f = try fixture()
        #expect(TogetherRtpStream.liveAudio(f.outboundWithVideo) == 1)
    }

    @Test func aReportThatLeavesTheKindOutIsStillRead() throws {
        let f = try fixture()
        #expect(TogetherRtpStream.liveAudio(f.outboundNoKind) == 1)
    }

    @Test func nothingCountedIsTheFirstAndNothingAtAllIsNil() throws {
        let f = try fixture()
        #expect(TogetherRtpStream.liveAudio(f.inboundNothingCounted) == 0)
        #expect(TogetherRtpStream.liveAudio(f.empty) == nil)
        #expect(TogetherRtpStream.liveAudio([TogetherRtpStream(kind: "video", counter: 5)]) == nil)
    }

    /// What the report then holds: the live receiver's counters give the window's means and the running counts.
    @Test func theLiveReceiverGivesTheReportsVoice() {
        let live = TogetherInboundCounters(jitterBufferDelay: 4_800, jitterBufferTargetDelay: 2_400, jitterBufferEmittedCount: 1_146_240,
                                           packetsLost: 0, concealedSamples: 1_062, totalSamplesReceived: 2_135_040)
        let voice = live.voice(since: nil, nowMs: 1_700_000_000_000)
        #expect(voice.emitted == 1_146_240 && voice.concealed == 1_062 && voice.samples == 2_135_040 && voice.lost == 0)
    }
}
