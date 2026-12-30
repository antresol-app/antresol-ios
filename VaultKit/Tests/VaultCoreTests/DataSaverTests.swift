import Foundation
import Testing
@testable import VaultCore

/// «Экономия трафика»: what the saver changes in what the app asks the server for.
@Suite struct DataSaverTests {
    private func defaults() -> UserDefaults { UserDefaults(suiteName: UUID().uuidString)! }

    @Test func isOffUntilSwitchedOn() {
        let d = defaults()
        #expect(!DataSaver.isOn(d))
        d.set(true, forKey: DataSaver.key)
        #expect(DataSaver.isOn(d))
        d.set(false, forKey: DataSaver.key)
        #expect(!DataSaver.isOn(d))
        #expect(DataSaver.key == "vault.player.dataSaver")
    }

    // On: whatever was picked plays at 480p; 480p stays; off: the pick as it is.
    @Test func effectiveQualityIsFourEightyWhenOn() {
        for q in ["auto", "original", "1080", "720", "480"] {
            #expect(DataSaver.effectiveQuality(q, on: true) == "480", "\(q)")
            #expect(DataSaver.effectiveQuality(q, on: false) == q, "\(q)")
        }
        // a value the server does not know would be «auto» there: capped too
        #expect(DataSaver.effectiveQuality("bogus", on: true) == "480")
    }

    @Test func effectiveQualityReadsTheDevicesSwitch() {
        let d = defaults()
        #expect(DataSaver.effectiveQuality("1080", defaults: d) == "1080")
        d.set(true, forKey: DataSaver.key)
        #expect(DataSaver.effectiveQuality("1080", defaults: d) == "480")
        #expect(DataSaver.effectiveQuality("auto", defaults: d) == "480")
    }

    // The caps protect a file whose probed bitrate is 0: 480 lines and 2 Мбит/с, never raising a lower cap.
    @Test func capsCarryFourEightyAndTwoMbitWhenOn() throws {
        let base = PlayCaps.apple(av1: false)
        #expect(DataSaver.caps(base, on: false) == base)
        let on = DataSaver.caps(base, on: true)
        #expect(on.maxHeight == 480 && on.maxBitrate == 2_000_000)
        #expect(on.videoCodecs == base.videoCodecs && on.audioCodecs == base.audioCodecs
                && on.containers == base.containers && on.hevcNeedsHvc1 == base.hevcNeedsHvc1)
        let lower = ClientCaps(videoCodecs: ["h264"], audioCodecs: ["aac"], containers: ["mp4"], maxHeight: 360, maxBitrate: 1_000_000, hevcNeedsHvc1: true)
        let kept = DataSaver.caps(lower, on: true)
        #expect(kept.maxHeight == 360 && kept.maxBitrate == 1_000_000)
        let higher = ClientCaps(videoCodecs: ["h264"], audioCodecs: ["aac"], containers: ["mp4"], maxHeight: 1080, maxBitrate: 8_000_000, hevcNeedsHvc1: true)
        let cut = DataSaver.caps(higher, on: true)
        #expect(cut.maxHeight == 480 && cut.maxBitrate == 2_000_000)
    }

    // What goes on the wire: «480» and the caps, as the server reads them.
    @Test func thePlayRequestCarriesFourEightyAndTheCaps() throws {
        let req = PlayRequest(caps: DataSaver.caps(PlayCaps.apple(av1: false), on: true), startSec: 12,
                              quality: DataSaver.effectiveQuality("original", on: true))
        let json = try #require(try JSONSerialization.jsonObject(with: APIClient.encoder.encode(req)) as? [String: Any])
        #expect(json["quality"] as? String == "480")
        let caps = try #require(json["caps"] as? [String: Any])
        #expect(caps["maxHeight"] as? Int == 480 && caps["maxBitrate"] as? Int == 2_000_000)
    }

    // A live channel's master asks for `q=480`.
    @Test func aLiveChannelAsksForFourEighty() {
        #expect(Channels.liveQuery(quality: DataSaver.effectiveQuality("auto", on: true)).map(\.value) == ["480"])
        #expect(Channels.liveQuery(quality: DataSaver.effectiveQuality("auto", on: false)).isEmpty)
    }
}
