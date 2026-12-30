import AVFoundation
import Foundation
import Testing
import VaultCore
import VaultUI

/// The real audio engine (AVQueuePlayer) against the fixture server.
/// Skipped without `VAULT_FIXTURE_URL`; the audio session tests run on
/// iOS only.
@MainActor
@Suite(.serialized)
struct AudioTests {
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

    /// The fixture album's tracks: One (AAC), Two and Three (FLAC), 5 s each.
    private func album(in model: AppModel) async throws -> [TrackDTO] {
        let api = try #require(model.api)
        let home = try await api.musicHome()
        let card = try #require(home.shelves.flatMap(\.cards).first { $0.kind == "album" && $0.title == "Fixture Album" })
        return try await api.album(id: card.id).tracks
    }

    private func wait(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return condition()
    }

    private func value(_ url: URL, _ name: String) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value
    }

    private func play(_ model: AppModel, _ tracks: [TrackDTO]) async {
        model.perform(.playAudio(AudioRequest(.tracks(tracks, startIndex: 0))))
        await model.audioTask?.value
    }

    #if os(iOS)
    @Test(.enabled(if: AppTestSupport.fixtureURL != nil, "VAULT_FIXTURE_URL is not set"))
    func audioSessionPlaybackCategory() async throws {
        let model = try await signedIn()
        let tracks = try await album(in: model)
        await play(model, Array(tracks.prefix(1)))
        #expect(AVAudioSession.sharedInstance().category == .playback)
        #expect(AVAudioSession.sharedInstance().mode == .default)
        #expect(AVAudioSession.sharedInstance().routeSharingPolicy == .longFormAudio)
        model.audio.stop()
    }

    /// Music and audiobooks take the long-form route (AirPlay offers the
    /// HomePod first); video keeps the default policy.
    @Test func audioSessionLongFormForMusicAndBooks() {
        let session = AVAudioSession.sharedInstance()
        AudioSessionConfig.activateForAudio(spoken: false)
        #expect(session.category == .playback)
        #expect(session.mode == .default)
        #expect(session.routeSharingPolicy == .longFormAudio)
        AudioSessionConfig.activateForAudio(spoken: true)
        #expect(session.category == .playback)
        #expect(session.mode == .spokenAudio)
        #expect(session.routeSharingPolicy == .longFormAudio)
        AudioSessionConfig.deactivate()
    }

    @Test func videoSessionKeepsDefaultPolicy() {
        let session = AVAudioSession.sharedInstance()
        AudioSessionConfig.activateForVideo()
        #expect(session.category == .playback)
        #expect(session.mode == .moviePlayback)
        #expect(session.routeSharingPolicy == .default)
        AudioSessionConfig.deactivate()
    }

    @Test func audioAfterVideoRestoresLongForm() {
        let session = AVAudioSession.sharedInstance()
        AudioSessionConfig.activateForVideo()
        AudioSessionConfig.deactivate()
        AudioSessionConfig.activateForAudio(spoken: false)
        #expect(session.mode == .default)
        #expect(session.routeSharingPolicy == .longFormAudio)
        AudioSessionConfig.deactivate()
    }
    #endif

    @Test(.enabled(if: AppTestSupport.fixtureURL != nil, "VAULT_FIXTURE_URL is not set"))
    func directTrackSeeks() async throws {
        let model = try await signedIn()
        let tracks = try await album(in: model)
        let one = try #require(tracks.first { !$0.lossless }) // AAC: played as is
        await play(model, [one])
        let player = model.audio
        #expect(!player.currentIsTranscoded)
        #expect(await wait(20) { player.engineStatus == .readyToPlay })
        await player.seek(to: 3)
        #expect(await wait(5) { abs(player.time - 3) < 1 })
        // a direct file seeks inside the item: no new request with t=
        #expect(player.loadedURLs.count == 1)
        #expect(player.loadedURLs.allSatisfy { value($0, "t") == nil })
        player.stop()
    }

    @Test(.enabled(if: AppTestSupport.fixtureURL != nil, "VAULT_FIXTURE_URL is not set"))
    func transcodedTrackSeeksWithT() async throws {
        let model = try await signedIn()
        let tracks = try await album(in: model)
        let flac = try #require(tracks.first { $0.lossless })
        let player = model.audio
        // as a remote client would get it: 128 kbit/s, so the FLAC is transcoded
        player.extraStreamQuery = [URLQueryItem(name: "maxBitRate", value: "128")]
        await play(model, [flac])
        #expect(player.currentIsTranscoded)
        #expect(player.duration == 5)
        #expect(await wait(20) { player.engineStatus == .readyToPlay })
        await player.seek(to: 2)
        let last = try #require(player.loadedURLs.last)
        #expect(player.loadedURLs.count == 2)
        #expect(value(last, "t") == "2")
        #expect(value(last, "maxBitRate") == "128")
        #expect(value(last, "mk") != nil)
        #expect(player.time >= 2)
        #expect(await wait(20) { player.engineStatus == .readyToPlay })
        player.stop()
    }
}
