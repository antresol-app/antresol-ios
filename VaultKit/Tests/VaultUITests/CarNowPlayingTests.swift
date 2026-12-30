import Foundation
import MediaPlayer
import Testing
import VaultCore
@testable import VaultUI

/// Inside `NowPlayingTests` (serialized), which reads the shared command center.
extension NowPlayingTests {
    @Test func carButtonsForMusic() async throws {
        let server = FakeServer()
        let base = AudioPlayerTests()
        let m = try await base.signedIn(server)
        let p = base.player(m, FakeAudioEngine())
        await base.play(m, try base.album())
        let state = CarNowPlayingState(player: p)
        #expect(state.buttons == [.shuffle, .repeating, .favorite])
        #expect(state.upNextTitle == L10n.queue)
        #expect(state.upNextEnabled)
        #expect(state.albumButton)
        // a tick is no change; repeat and shuffle are
        #expect(CarNowPlayingState(player: p) == state)
        p.cycleRepeat()
        #expect(CarNowPlayingState(player: p) != state)
        // the star is off without the server, and comes back with it
        #expect(state.canStar)
        #expect(!CarNowPlayingState(player: p, serverUnavailable: true).canStar)
    }

    @Test func carButtonsForABook() async throws {
        let server = FakeServer()
        let base = AudioPlayerTests()
        let m = try await base.signedIn(server)
        server.route("PUT /api/progress/30", status: 204, body: Data())
        let p = base.player(m, FakeAudioEngine())
        try await base.playBook(m, server, fromMs: 0)
        let state = CarNowPlayingState(player: p)
        #expect(state.buttons == [.speed, .sleep])
        #expect(state.upNextTitle == L10n.chapters)
        #expect(state.upNextEnabled)
        #expect(!state.albumButton)
        var plain = AudioPlayerTests.book()
        plain.chapters = []
        await p.playBook(plain, fromMs: 0)
        #expect(!CarNowPlayingState(player: p).upNextEnabled)
    }

    @Test func theSpeedButtonGoesRoundThePresets() {
        #expect(CarNowPlayingState.nextRate(after: 1) == 1.3)
        #expect(CarNowPlayingState.nextRate(after: 2) == 0.8)
        #expect(CarNowPlayingState.nextRate(after: 1.4) == 1.5)
        #expect(CarNowPlayingState.nextRate(after: 3) == 0.8)
    }

    @Test func aBookInTheCarSkipsSecondsInsteadOfTracks() async throws {
        let server = FakeServer()
        let base = AudioPlayerTests()
        let m = try await base.signedIn(server)
        server.route("PUT /api/progress/30", status: 204, body: Data())
        let p = base.player(m, FakeAudioEngine())
        let center = MPRemoteCommandCenter.shared()
        try await base.playBook(m, server, fromMs: 0)
        #expect(center.nextTrackCommand.isEnabled && center.previousTrackCommand.isEnabled)
        p.nowPlaying.carConnected = true
        #expect(!center.nextTrackCommand.isEnabled && !center.previousTrackCommand.isEnabled)
        #expect(center.skipForwardCommand.isEnabled && center.skipBackwardCommand.isEnabled)
        #expect(!p.nowPlaying.commands.enabled.contains("nextTrack"))
        // a video took the commands and gave them back: still the car's set
        p.yieldSession()
        p.reclaimSession()
        #expect(!center.nextTrackCommand.isEnabled)
        p.nowPlaying.carConnected = false
        #expect(center.nextTrackCommand.isEnabled && center.previousTrackCommand.isEnabled)
        // songs keep theirs
        p.nowPlaying.carConnected = true
        await base.play(m, try base.album())
        #expect(center.nextTrackCommand.isEnabled && !center.skipForwardCommand.isEnabled)
        p.nowPlaying.carConnected = false
    }
}

extension NowPlayingTests {
    /// The car's shuffle and repeat buttons draw themselves from the command center.
    @Test func theCarSeesShuffleAndRepeat() async throws {
        let server = FakeServer()
        let base = AudioPlayerTests()
        let m = try await base.signedIn(server)
        let p = base.player(m, FakeAudioEngine())
        let center = MPRemoteCommandCenter.shared()
        p.nowPlaying.carConnected = true
        await base.play(m, try base.album())
        #expect(center.changeShuffleModeCommand.isEnabled && center.changeRepeatModeCommand.isEnabled)
        #expect(center.changeShuffleModeCommand.currentShuffleType == .off)
        p.setShuffle(true)
        p.cycleRepeat()
        #expect(center.changeShuffleModeCommand.currentShuffleType == .items)
        #expect(center.changeRepeatModeCommand.currentRepeatType == .all)
        p.nowPlaying.handle(.setShuffle(false))
        p.nowPlaying.handle(.setRepeat(.one))
        #expect(!p.queue.isShuffled && p.queue.repeatMode == .one)
        p.nowPlaying.carConnected = false
        #expect(!center.changeShuffleModeCommand.isEnabled && !center.changeRepeatModeCommand.isEnabled)
    }
}
