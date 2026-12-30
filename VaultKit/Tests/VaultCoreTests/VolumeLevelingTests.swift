import Foundation
import Testing
@testable import VaultCore

struct VolumeLevelingTests {
    private func db(_ lin: Double) -> Double { 20 * log10(lin) }

    @Test func trackGainPlusPreamp() {
        let g = VolumeLeveling.linearGain(ReplayGain(trackDb: -10), mode: .track)
        #expect(abs(db(g) - (-10 + VolumeLeveling.preampDb)) < 1e-9)
    }

    @Test func peakAndCeilingLimit() {
        // -10 + 4 = -6 dB: below both limits
        #expect(abs(db(VolumeLeveling.linearGain(ReplayGain(trackDb: -10, trackPeak: 0.9), mode: .track)) + 6) < 1e-9)
        // a boost: the app's ceiling is 1 (an audio mix only lowers)
        #expect(VolumeLeveling.linearGain(ReplayGain(trackDb: 2, trackPeak: 0.5), mode: .track) == 1)
        // with a higher ceiling the peak limits it: 1 / 0.9
        let g = VolumeLeveling.linearGain(ReplayGain(trackDb: -1, trackPeak: 0.9), mode: .track, ceiling: 4)
        #expect(abs(g - 1 / 0.9) < 1e-12)
    }

    @Test func unknownPeakNeverBoosts() {
        #expect(VolumeLeveling.linearGain(ReplayGain(trackDb: 2), mode: .track, ceiling: 4) == 1)
        #expect(abs(db(VolumeLeveling.linearGain(ReplayGain(trackDb: -10), mode: .track, ceiling: 4)) + 6) < 1e-9)
    }

    @Test func albumModeFallsBackToTrack() {
        let g = ReplayGain(trackDb: -10, albumDb: -14, trackPeak: 0.5, albumPeak: 1)
        #expect(abs(db(VolumeLeveling.linearGain(g, mode: .album)) + 10) < 1e-9)
        #expect(abs(db(VolumeLeveling.linearGain(ReplayGain(trackDb: -10), mode: .album)) + 6) < 1e-9)
        #expect(VolumeLeveling.linearGain(g, mode: .off) == 1)
        #expect(VolumeLeveling.linearGain(ReplayGain(), mode: .album) == 1)
        #expect(VolumeLeveling.linearGain(nil, mode: .track) == 1)
    }

    @Test func autoResolves() {
        let album: [Int64] = [7, 7, 7]
        #expect(VolumeLeveling.auto.resolved(albumIds: album, index: 1, shuffled: false) == .album)
        #expect(VolumeLeveling.auto.resolved(albumIds: album, index: 0, shuffled: false) == .album)
        #expect(VolumeLeveling.auto.resolved(albumIds: album, index: 1, shuffled: true) == .track)
        #expect(VolumeLeveling.auto.resolved(albumIds: [7, 8, 9], index: 1, shuffled: false) == .track)
        #expect(VolumeLeveling.auto.resolved(albumIds: [7], index: 0, shuffled: false) == .track)
        #expect(VolumeLeveling.album.resolved(albumIds: [7, 8], index: 0, shuffled: true) == .album)
    }

    @Test func remembered() throws {
        let d = try #require(UserDefaults(suiteName: UUID().uuidString))
        #expect(VolumeLeveling.load(d) == .auto)
        VolumeLeveling.save(.off, d)
        #expect(VolumeLeveling.load(d) == .off)
        d.set("nonsense", forKey: VolumeLeveling.key)
        #expect(VolumeLeveling.load(d) == .auto)
    }

    @Test func trackDTODecodesGains() throws {
        let json = #"{"id":1,"title":"T","gainTrackDb":-6.5,"gainAlbumDb":null,"peakTrack":0.9}"#
        let t = try JSONDecoder().decode(TrackDTO.self, from: Data(json.utf8))
        #expect(t.replayGain == ReplayGain(trackDb: -6.5, albumDb: nil, trackPeak: 0.9, albumPeak: nil))
        let old = try JSONDecoder().decode(TrackDTO.self, from: Data(#"{"id":2}"#.utf8))
        #expect(old.replayGain == ReplayGain())
    }
}
