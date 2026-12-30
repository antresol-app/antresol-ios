import Foundation
import Testing
@testable import VaultCore

/// Audio files beside the video (the server's extaudio): listed with the
/// file's own tracks from index 2000, chosen by index and their `src` id.
@Suite struct ExternalAudioTests {
    @Test func decodesExternalTrack() throws {
        let json = Data(#"""
        [{"index":1,"codec":"aac","lang":"eng","title":"","channels":2,"default":true},
         {"index":2000,"codec":"ac3","lang":"ru","title":"LostFilm","channels":6,"default":false,"external":true,"src":"1a2b3c4d","studio":"LostFilm"}]
        """#.utf8)
        let tracks = try APIClient.decoder.decode([AudioTrack].self, from: json)
        #expect(!tracks[0].external && tracks[0].src == nil && tracks[0].studio == nil)
        #expect(tracks[1].external && tracks[1].src == "1a2b3c4d" && tracks[1].studio == "LostFilm" && tracks[1].index == 2000)
        // what the app keeps (a saved item's detail) reads back the same
        let again = try APIClient.decoder.decode([AudioTrack].self, from: APIClient.encoder.encode(tracks))
        #expect(again == tracks)
    }

    @Test func playRequestCarriesAudioSrc() throws {
        let req = PlayRequest(caps: PlayCaps.apple(av1: false), audioIndex: 2000, audioSrc: "1a2b3c4d", startSec: 0)
        let json = try #require(try JSONSerialization.jsonObject(with: APIClient.encoder.encode(req)) as? [String: Any])
        #expect(json["audioIndex"] as? Int == 2000)
        #expect(json["audioSrc"] as? String == "1a2b3c4d")
        let plain = PlayRequest(caps: PlayCaps.apple(av1: false), audioIndex: 2, startSec: 0)
        let p = try #require(try JSONSerialization.jsonObject(with: APIClient.encoder.encode(plain)) as? [String: Any])
        #expect(p["audioSrc"] == nil)
    }

    @Test func playRequestCarriesEnhanceDialogue() throws {
        for value in ["auto", "on", "off"] {
            let req = PlayRequest(caps: PlayCaps.apple(av1: false), startSec: 0, enhanceDialogue: value)
            let json = try #require(try JSONSerialization.jsonObject(with: APIClient.encoder.encode(req)) as? [String: Any])
            #expect(json["enhanceDialogue"] as? String == value)
        }
        let plain = PlayRequest(caps: PlayCaps.apple(av1: false), startSec: 0)
        let p = try #require(try JSONSerialization.jsonObject(with: APIClient.encoder.encode(plain)) as? [String: Any])
        #expect(p["enhanceDialogue"] == nil)
    }

    @Test func playAnswerDialogue() throws {
        func play(_ extra: String) throws -> PlayResponse {
            let json = #"{"mode":"direct","url":"/api/stream/9"\#(extra)}"#
            return try APIClient.decoder.decode(PlayResponse.self, from: Data(json.utf8))
        }
        #expect(try play("").dialogue == nil)
        let preparing = try play(#","dialogue":{"on":true,"state":"preparing"}"#)
        #expect(preparing.dialogue == PlayDialogue(on: true, state: "preparing"))
        #expect(preparing.dialogue?.isPreparing == true)
        #expect(try play(#","dialogue":{"on":false,"state":"off"}"#).dialogue?.isPreparing == false)
        let newer = try play(#","dialogue":{"on":true,"state":"someday"}"#)
        #expect(newer.dialogue?.on == true && newer.dialogue?.isPreparing == false)
        #expect(try play(#","dialogue":{"on":"?"}"#).dialogue == nil)
        let again = try APIClient.decoder.decode(PlayResponse.self, from: APIClient.encoder.encode(preparing))
        #expect(again.dialogue == preparing.dialogue)
    }
}
