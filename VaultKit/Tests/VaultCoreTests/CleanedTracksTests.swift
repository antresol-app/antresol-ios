import Foundation
import Testing
@testable import VaultCore

/// Cleaned voice-overs (the server's voclean, «Очищено»): listed as external
/// tracks with `kind: "cleaned"`, and «Выбирать очищенную озвучку» swaps
/// the player's choice to them (web cleanedTrack.test.tsx).
@Suite struct CleanedTracksTests {
    private let tracks = [
        AudioTrack(index: 1, codec: "eac3", lang: "eng", title: "", channels: 6, default: true),
        AudioTrack(index: 2, codec: "eac3", lang: "rus", title: "LostFilm", channels: 6),
        AudioTrack(index: 2000, codec: "eac3", lang: "rus", title: "LostFilm", channels: 6, external: true, src: "c1e4",
                   studio: "LostFilm", kind: .cleaned, method: "subtraction", cleanedFrom: 2),
    ]

    private func prefs(_ langs: [String] = ["ru", "en"], cleaned: Bool = false) -> PlaybackPrefs {
        PlaybackPrefs(audioLangs: langs, custom: true, preferCleaned: cleaned)
    }

    @Test func decodesKind() throws {
        let json = Data(#"""
        [{"index":2,"codec":"eac3","lang":"rus","title":"LostFilm","channels":6,"default":false},
         {"index":2000,"codec":"eac3","lang":"rus","title":"LostFilm","channels":6,"default":false,"external":true,"src":"c1e4",
          "studio":"LostFilm","kind":"cleaned","method":"subtraction","cleanedFrom":2},
         {"index":2001,"codec":"ac3","lang":"ru","title":"Studio dub","default":false,"external":true,"src":"9f","kind":"something-new"}]
        """#.utf8)
        let t = try APIClient.decoder.decode([AudioTrack].self, from: json)
        #expect(t[0].kind == nil && !t[0].isCleaned && t[0].cleanedFrom == nil)
        #expect(t[1].isCleaned && t[1].method == "subtraction" && t[1].cleanedFrom == 2)
        // a kind this app does not know is a plain external track
        #expect(t[2].kind == nil && !t[2].isCleaned)
        #expect(try APIClient.decoder.decode([AudioTrack].self, from: APIClient.encoder.encode(t)) == t)
    }

    @Test func prefsDecodeAndEncodePreferCleaned() throws {
        let old = #"{"audioLangs":["ru"],"subMode":"off","subLangs":[],"subSize":"m","subBackground":"translucent","custom":true}"#
        #expect(try APIClient.decoder.decode(PlaybackPrefs.self, from: Data(old.utf8)).preferCleaned == false)
        let on = old.replacingOccurrences(of: "\"custom\":true", with: "\"custom\":true,\"preferCleaned\":true")
        let p = try APIClient.decoder.decode(PlaybackPrefs.self, from: Data(on.utf8))
        #expect(p.preferCleaned && p.audioLangs == ["ru"])
        let body = try #require(try JSONSerialization.jsonObject(with: APIClient.encoder.encode(p)) as? [String: Any])
        #expect(body["preferCleaned"] as? Bool == true)
    }

    @Test func pickSwapsToTheCleanedVersion() {
        #expect(TrackPicker.audio(tracks, series: nil, prefs: prefs()) == 2)
        #expect(TrackPicker.audio(tracks, series: nil, prefs: prefs(cleaned: true)) == 2000)
        // the series voice «LostFilm» is the studio's track, then its cleaned version
        let lf = TrackChoice(lang: "rus", title: "LostFilm")
        #expect(TrackPicker.audio(tracks, series: lf, prefs: prefs(["en"])) == 2)
        #expect(TrackPicker.audio(tracks, series: lf, prefs: prefs(["en"], cleaned: true)) == 2000)
        // no cleaned version of the English: it stays
        #expect(TrackPicker.audio(tracks, series: nil, prefs: prefs(["en"], cleaned: true)) == nil)
    }

    /// A cleaned voice picked by hand is remembered so, and picked again
    /// in the next episode with the switch off.
    @Test func seriesKeepsTheCleanedKind() throws {
        let c = TrackChoice(tracks[2])
        #expect(c.kind == "cleaned" && TrackChoice(tracks[1]).kind == nil)
        let body = try #require(try JSONSerialization.jsonObject(with: APIClient.encoder.encode(TrackChoice(tracks[1]))) as? [String: Any])
        #expect(body["kind"] == nil)
        #expect(TrackPicker.audio(tracks, series: c, prefs: prefs(["en"])) == 2000)
        // an episode without it: the studio's track
        #expect(TrackPicker.audio(Array(tracks.prefix(2)), series: c, prefs: prefs(["en"])) == 2)
        let back = try APIClient.decoder.decode(TrackChoice.self, from: Data(#"{"lang":"rus","title":"LostFilm","kind":"cleaned"}"#.utf8))
        #expect(back == c)
    }
}
