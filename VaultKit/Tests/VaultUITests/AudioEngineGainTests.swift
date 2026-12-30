import AVFoundation
import Foundation
import Testing
@testable import VaultUI

/// The real engine's «Выравнивание громкости»: an item never sounds at the
/// file's level before its audio mix carries the gain.
@MainActor
@Suite(.serialized) struct AudioEngineGainTests {
    /// A second of 16-bit mono silence as a WAV file.
    static func wav() throws -> URL {
        let rate: UInt32 = 8000, samples = 8000
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + samples * 2)); d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1); u32(rate); u32(rate * 2); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(UInt32(samples * 2)); d.append(Data(count: samples * 2))
        let url = FileManager.default.temporaryDirectory.appending(path: "gain-\(UUID().uuidString).wav")
        try d.write(to: url)
        return url
    }

    private func waitForMix(_ e: AVQueueAudioEngine) async {
        await eventually { e.currentMixReady }
    }

    @Test func playerVolumeCarriesTheGainUntilTheMixIsIn() async throws {
        let url = try Self.wav()
        defer { try? FileManager.default.removeItem(at: url) }
        let e = AVQueueAudioEngine()
        e.setGain(0.5, for: url)
        e.replace(with: url, startAt: 0)
        // from the first sample: the player's volume scales it
        #expect(e.appliedVolume == 0.5)
        await waitForMix(e)
        #expect(e.currentMixReady)
        // the mix carries it now: the player's volume is the plain one
        await eventually { e.appliedVolume == 1 }
        #expect(e.appliedVolume == 1)
        // the sleep fade still composes
        e.volume = 0.8
        #expect(e.appliedVolume == 0.8)
        // unity: no mix
        e.setGain(1, for: url)
        #expect(e.player.currentItem?.audioMix == nil)
        #expect(e.appliedVolume == 0.8)
        e.unload()
    }

    /// Only the items in the queue are watched for their end: one that played, or was taken out, is let go.
    @Test func onlyQueuedItemsAreWatched() throws {
        let urls = try (0..<3).map { _ in try Self.wav() }
        defer { for url in urls { try? FileManager.default.removeItem(at: url) } }
        let e = AVQueueAudioEngine()
        var advanced = 0
        e.onChange = { if case .advanced = $0 { advanced += 1 } }
        e.replace(with: urls[0], startAt: 0)
        for _ in 0..<5 {
            e.enqueue(urls[1])
            e.removeUpcoming()
        }
        #expect(e.watchedItems == 1)
        e.enqueue(urls[1])
        #expect(e.watchedItems == 2)
        NotificationCenter.default.post(name: AVPlayerItem.didPlayToEndTimeNotification, object: e.player.items().first)
        #expect(advanced == 1)
        #expect(e.watchedItems == 1)
        e.unload()
        #expect(e.watchedItems == 0)
    }
}
