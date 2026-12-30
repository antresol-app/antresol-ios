import Foundation
import Testing
@testable import VaultCore

@Suite struct PlayCapsTests {
    @Test func capsDefault() {
        let caps = PlayCaps.apple(av1: false)
        #expect(caps.videoCodecs == ["h264", "hevc"])
        #expect(caps.audioCodecs == ["aac", "mp3", "ac3", "eac3", "alac"])
        #expect(caps.containers == ["mp4", "mov"])
        #expect(!caps.containers.contains("mkv") && !caps.containers.contains("matroska") && !caps.containers.contains("webm"))
        #expect(!caps.audioCodecs.contains("opus") && !caps.audioCodecs.contains("flac"))
        #expect(caps.hevcNeedsHvc1 == true)
        #expect(caps.maxHeight == nil && caps.maxBitrate == nil)
    }

    @Test func capsAV1() {
        let caps = PlayCaps.apple(av1: true)
        #expect(caps.videoCodecs == ["h264", "hevc", "av1"])
        #expect(caps.hevcNeedsHvc1)
    }

    @Test func playRequestEncodesCamelCase() throws {
        let req = PlayRequest(caps: PlayCaps.apple(av1: false), audioIndex: 2, startSec: 612.5, quality: "720", replaceSession: "abc123")
        let data = try APIClient.encoder.encode(req)
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let caps = try #require(json["caps"] as? [String: Any])
        #expect(caps["videoCodecs"] as? [String] == ["h264", "hevc"])
        #expect(caps["audioCodecs"] as? [String] == ["aac", "mp3", "ac3", "eac3", "alac"])
        #expect(caps["containers"] as? [String] == ["mp4", "mov"])
        #expect(caps["hevcNeedsHvc1"] as? Bool == true)
        #expect(caps["maxHeight"] == nil && caps["maxBitrate"] == nil)
        #expect(json["startSec"] as? Double == 612.5)
        #expect(json["audioIndex"] as? Int == 2)
        #expect(json["quality"] as? String == "720")
        #expect(json["replaceSession"] as? String == "abc123")

        let capped = ClientCaps(videoCodecs: ["h264"], audioCodecs: ["aac"], containers: ["mp4"], maxHeight: 720, maxBitrate: 4_000_000, hevcNeedsHvc1: true)
        let c2 = try #require(try JSONSerialization.jsonObject(with: APIClient.encoder.encode(capped)) as? [String: Any])
        #expect(c2["maxHeight"] as? Int == 720)
        #expect(c2["maxBitrate"] as? Int == 4_000_000)
    }

    @Test func playRequestOmitsNilFields() throws {
        let req = PlayRequest(caps: PlayCaps.apple(av1: false), startSec: 0)
        let json = try #require(try JSONSerialization.jsonObject(with: APIClient.encoder.encode(req)) as? [String: Any])
        #expect(json["audioIndex"] == nil)
        #expect(json["replaceSession"] == nil)
        #expect(json["quality"] as? String == "auto")
    }

    @Test func decodePlayDirect() throws {
        let resp = try APIClient.decoder.decode(PlayResponse.self, from: fixture("play-direct"))
        #expect(resp.mode == .direct)
        #expect(resp.reason == nil)
        #expect(resp.url.hasPrefix("/api/stream/"))
        #expect(resp.subtitles.isEmpty)
        #expect(resp.audio.count == 1)
        #expect(resp.durationMs == 6000)
        #expect(resp.quality?.applied == "original")
        #expect(resp.quality?.remote == false)
    }

    @Test func decodePlayHLS() throws {
        let resp = try APIClient.decoder.decode(PlayResponse.self, from: fixture("play-hls"))
        #expect(resp.mode == .remux)
        #expect(resp.isHLS)
        #expect(resp.reason?.isEmpty == false)
        #expect(resp.url.hasSuffix("/index.m3u8"))
        #expect(resp.hlsSessionId != nil)
        #expect(resp.audio.count == 2)
        #expect(resp.audioIndex == resp.audio[0].index)
        #expect(resp.subtitles.first?.url?.hasPrefix("/api/subs/") == true)
        #expect(resp.startSec == 0)
    }

    @Test func decodeProgress() throws {
        let p = try APIClient.decoder.decode(ServerProgress.self, from: fixture("progress"))
        #expect(p.positionMs == 2500)
        #expect(p.durationMs == 6000)
        #expect(!p.finished)
        #expect(p.locator == nil)
        #expect(p.updatedAt != nil)
        let empty = try APIClient.decoder.decode(ServerProgress.self, from: Data(#"{"positionMs":0,"durationMs":0,"finished":false,"locator":"","fraction":0,"updatedAt":null}"#.utf8))
        #expect(empty.updatedAt == nil)
    }
}
