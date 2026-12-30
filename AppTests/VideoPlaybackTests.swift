import AVFoundation
import AVKit
import Foundation
import SwiftUI
import Testing
import VaultCore
import VaultUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The real player (AVPlayer) against the fixture server. Skipped without
/// `VAULT_FIXTURE_URL`. Serialized: one profile may stream a film to one
/// player at a time.
@MainActor
@Suite(.serialized, .enabled(if: AppTestSupport.fixtureURL != nil, "VAULT_FIXTURE_URL is not set"))
struct VideoPlaybackTests {
    /// A model signed in as «Админ» on the fixture server.
    private func signedIn() async throws -> AppModel {
        let url = try #require(AppTestSupport.fixtureURL)
        let support = FileManager.default.temporaryDirectory.appending(path: "vault-apptests-\(UUID().uuidString)")
        let model = AppModel(defaults: AppTestSupport.freshDefaults(), tokens: MemoryTokenStore(), supportDirectory: support)
        await model.connect(address: url)
        let admin = try #require(model.profiles.first { $0.hasPassword })
        await model.signIn(admin, password: AppTestSupport.adminPassword, deviceName: "VaultAppTests")
        #expect(model.phase == .main)
        return model
    }

    private func movie(_ title: String, in model: AppModel) async throws -> ItemDetail {
        let api = try #require(model.api)
        let page = try await api.items(kind: "movie")
        let card = try #require(page.items.first { $0.title == title }, "no \(title) on the fixture server")
        return try await api.item(id: card.id)
    }

    /// Polls `condition` every 100 ms for up to `seconds`.
    private func wait(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return condition()
    }

    @Test func hlsPlaysFromZero() async throws {
        let model = try await signedIn()
        let item = try await movie("Fixture Two", in: model) // HEVC 10-bit MKV: remuxed to HLS
        let c = try #require(model.makeVideoController())
        await c.start(item: item, fileIndex: 0, fromStart: true)
        #expect(c.response?.isHLS == true)
        #expect(c.error == nil)
        #expect(await wait(30) { c.engine.status == .readyToPlay })
        #expect(c.engine.currentTime < 2)
        c.close()
        await c.closeTask?.value
    }

    @Test func directPlaysMP4() async throws {
        let model = try await signedIn()
        let item = try await movie("Fixture Three", in: model) // H.264/AAC MP4
        let c = try #require(model.makeVideoController())
        await c.start(item: item, fileIndex: 0, fromStart: true)
        #expect(c.response?.mode == .direct)
        #expect(await wait(30) { c.engine.status == .readyToPlay })
        c.close()
        await c.closeTask?.value
    }

    @Test func audioSwitchRestartsSession() async throws {
        let model = try await signedIn()
        let item = try await movie("Fixture Two", in: model) // E-AC-3 + AAC
        let c = try #require(model.makeVideoController())
        await c.start(item: item, fileIndex: 0, fromStart: true)
        #expect(await wait(30) { c.engine.status == .readyToPlay })
        let first = try #require(c.response?.hlsSessionId)
        #expect(c.audio.count == 2)
        let second = try #require(c.audio.dropFirst().first)
        await c.chooseAudio(second.index)
        #expect(c.playRequests.last?.replaceSession == first)
        #expect(c.playRequests.last?.audioIndex == second.index)
        #expect(c.response?.audioIndex == second.index)
        #expect(await wait(30) { c.engine.status == .readyToPlay })
        c.close()
        await c.closeTask?.value
    }

    @Test func progressReachesServer() async throws {
        let model = try await signedIn()
        let item = try await movie("Fixture Three", in: model)
        let api = try #require(model.api)
        let c = try #require(model.makeVideoController())
        await c.start(item: item, fileIndex: 0, fromStart: true)
        // the clip is 6 s long: it ends (and closes itself) well within 12 s
        _ = await wait(12) { c.isClosed }
        c.close()
        await c.closeTask?.value
        // the end-of-video report runs on its own task: poll for it
        var saved = try await api.progress(itemId: item.id)
        for _ in 0..<50 where saved.positionMs == 0 {
            try await Task.sleep(for: .milliseconds(100))
            saved = try await api.progress(itemId: item.id)
        }
        #expect(saved.positionMs > 0)
    }

    /// Puts the player's picture in a real window (PiP needs the layer on screen).
    private func host(_ c: VideoPlayerController) -> () -> Void {
        let content = PlayerLayerView(player: c.engine.avPlayer, pip: c.pip).frame(width: 640, height: 360)
        #if os(macOS)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 360), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: content)
        window.orderFront(nil)
        return { window.close() }
        #else
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: CGRect(x: 0, y: 0, width: 640, height: 360))
        window.rootViewController = UIHostingController(rootView: content)
        window.makeKeyAndVisible()
        return { window.isHidden = true }
        #endif
    }

    /// Picture in Picture becomes possible once the player's layer is on
    /// screen, for a direct MP4 and for the remuxed HEVC 10-bit HLS.
    @Test(arguments: ["Fixture Three", "Fixture Two"])
    func pictureInPicturePossible(_ title: String) async throws {
        let model = try await signedIn()
        let item = try await movie(title, in: model)
        let c = try #require(model.makeVideoController())
        let unhost = host(c)
        defer { unhost() }
        await c.start(item: item, fileIndex: 0, fromStart: true)
        #expect(await wait(30) { c.engine.status == .readyToPlay })
        #expect(await wait(10) { c.engine.currentTime > 0.3 }, "the video plays")
        if AVPictureInPictureController.isPictureInPictureSupported() { // not on the iOS simulator
            #expect(await wait(10) { c.pip.isPossible })
        }
        c.close()
        await c.closeTask?.value
    }

    /// A transcode: the keyed playlist lists the whole film (VOD, ENDLIST)
    /// from the start, so AVPlayer knows the duration at once and Picture in
    /// Picture shows a film's controls, not a live stream's.
    @Test func transcodeListsWholeFilm() async throws {
        let model = try await signedIn()
        let api = try #require(model.api)
        let account = try #require(model.account)
        let item = try await movie("Fixture Two", in: model) // HEVC: without HEVC in the caps it is transcoded
        let h264Only = ClientCaps(videoCodecs: ["h264"], audioCodecs: ["aac", "ac3", "eac3"], containers: ["mp4", "mov"], hevcNeedsHvc1: true)
        let deps = VideoPlayerDependencies(api: api, userId: account.userId, progress: try #require(model.progressSync()),
                                           local: NoLocalMedia(), defaults: AppTestSupport.freshDefaults(),
                                           mediaKeys: MediaKeyProvider(api: api), playlistSession: .ephemeralNoCredentials,
                                           isOffline: { false }, consume: { _ in }, caps: h264Only)
        let c = VideoPlayerController(dependencies: deps, engine: AVPlayerEngine())
        let unhost = host(c)
        defer { unhost() }
        await c.start(item: item, fileIndex: 0, fromStart: true)
        let r = try #require(c.response)
        #expect(r.mode == .transcode)
        #expect(r.hlsComplete)
        // the playlist AVPlayer was given
        let playlistURL = try await MediaKeyProvider(api: api).keyed(await api.url(r.url))
        let (data, _) = try await URLSession.ephemeralNoCredentials.data(from: playlistURL)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("#EXT-X-PLAYLIST-TYPE:VOD") && text.contains("#EXT-X-ENDLIST"), "\(text)")
        #expect(await wait(30) { c.engine.status == .readyToPlay })
        // a known duration from the first ready on (an EVENT playlist is indefinite)
        #expect(c.engine.itemDuration.isFinite && abs(c.engine.itemDuration - c.total) < 1, "item \(c.engine.itemDuration), film \(c.total)")
        #expect(await wait(10) { c.engine.currentTime > 0.3 }, "the video plays")
        if AVPictureInPictureController.isPictureInPictureSupported() {
            #expect(await wait(10) { c.pip.isPossible })
        }
        c.close()
        await c.closeTask?.value
    }

    /// A saved copy's own subtitles (the server's `mov_text`): choosing one
    /// in the tracks menu makes AVPlayer render its cues.
    @Test func savedCopySubtitlesRender() async throws {
        let model = try await signedIn()
        let item = try await movie("Fixture One", in: model)
        let file = try #require(Bundle(for: FixtureToken.self).url(forResource: "subtitled", withExtension: "mp4"))
        model.localMedia = OneFile(url: file)
        let c = try #require(model.makeVideoController())
        let unhost = host(c)
        defer { unhost() }
        await c.start(item: item, fileIndex: 0, fromStart: true)
        #expect(c.isLocal)
        #expect(await wait(10) { c.engine.status == .readyToPlay })
        #expect(await wait(5) { !c.localSubtitles.isEmpty })
        #expect(!c.localSubtitles.isEmpty, "legible options: \(c.localSubtitles)") // the file's mov_text track
        let player = try #require(c.engine.avPlayer)
        let playerItem = try #require(player.currentItem)
        let cues = CueCollector()
        let output = AVPlayerItemLegibleOutput()
        output.setDelegate(cues, queue: .main)
        playerItem.add(output)
        await c.chooseSubtitle(0)
        let group = try #require(try await playerItem.asset.loadMediaSelectionGroup(for: .legible))
        #expect(playerItem.currentMediaSelection.selectedMediaOption(in: group) != nil)
        if !c.wantsPlay { c.togglePlay() }
        #expect(await wait(5) { cues.texts.contains { $0.contains("Привет из субтитров") } }, "cues: \(cues.texts)")
        c.close()
        await c.closeTask?.value
    }
}

/// The test bundle.
final class FixtureToken {}

/// A saved copy that is the bundled subtitled clip.
struct OneFile: LocalMedia {
    var url: URL
    func localVideo(itemId: Int64) async -> LocalVideo? { LocalVideo(parts: [url], partDurationsMs: [3000]) }
}

/// The cue text AVPlayer hands to a legible output (the same cues the layer draws).
final class CueCollector: NSObject, AVPlayerItemLegibleOutputPushDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [String] = []
    var texts: [String] { lock.withLock { seen } }

    func legibleOutput(_ output: AVPlayerItemLegibleOutput, didOutputAttributedStrings strings: [NSAttributedString],
                       nativeSampleBuffers nativeSamples: [Any], forItemTime itemTime: CMTime) {
        lock.withLock { seen += strings.map(\.string) }
    }
}
