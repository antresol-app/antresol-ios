import Foundation
import MediaPlayer
import VaultCore

/// The lock screen, Control Center and the Mac's Now Playing for a channel
/// live: the programme and «10 · Комедии», marked as a live stream (no
/// scrubber, no duration, no elapsed time); play / pause, and next /
/// previous track switch the channel (the remote's channel up / down).
@MainActor
final class LiveNowPlaying {
    struct Info: Equatable {
        var title: String
        var channel: String
        var playing: Bool

        /// What `MPNowPlayingInfoCenter` gets.
        var dictionary: [String: Any] {
            [
                MPMediaItemPropertyTitle: title,
                MPMediaItemPropertyArtist: channel,
                MPNowPlayingInfoPropertyIsLiveStream: true,
                MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0,
                MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
            ]
        }
    }

    private var targets: [(MPRemoteCommand, Any)] = []
    private(set) var last: Info?
    let artwork = NowPlayingArtwork()

    var isAttached: Bool { !targets.isEmpty }

    func attach(to player: LivePlayerController) {
        guard targets.isEmpty else { return }
        let center = MPRemoteCommandCenter.shared()
        add(center.togglePlayPauseCommand) { [weak player] in player?.togglePlay() }
        add(center.playCommand) { [weak player] in if player?.wantsPlay == false { player?.togglePlay() } }
        add(center.pauseCommand) { [weak player] in if player?.wantsPlay == true { player?.togglePlay() } }
        add(center.nextTrackCommand) { [weak player] in player?.zap(1) }
        add(center.previousTrackCommand) { [weak player] in player?.zap(-1) }
        // live: nothing to seek, skip or speed up
        for c in [center.changePlaybackPositionCommand, center.skipForwardCommand, center.skipBackwardCommand,
                  center.changePlaybackRateCommand, center.seekForwardCommand, center.seekBackwardCommand] as [MPRemoteCommand] {
            c.isEnabled = false
        }
    }

    private func add(_ command: MPRemoteCommand, _ action: @escaping @MainActor () -> Void) {
        command.isEnabled = true
        let token = command.addTarget { _ in
            MainActor.assumeIsolated { action() }
            return .success
        }
        targets.append((command, token))
    }

    /// Publishes only what changed (the player calls it on every tick).
    func update(_ info: Info) {
        guard isAttached, info != last else { return }
        last = info
        publish()
        #if os(macOS)
        MPNowPlayingInfoCenter.default().playbackState = info.playing ? .playing : .paused
        #endif
    }

    /// The poster of the programme on air (none: no picture).
    func setArtwork(_ source: NowPlayingArtwork.Source, api: APIClient) {
        guard isAttached else { return }
        artwork.set(source, local: NoLocalMedia(), api: api) { [weak self] in self?.publish() }
    }

    private func publish() {
        guard var info = last?.dictionary else { return }
        if let image = artwork.image { info[MPMediaItemPropertyArtwork] = image }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    func clear() {
        artwork.clear()
        for (command, target) in targets {
            command.removeTarget(target)
            command.isEnabled = false
        }
        targets = []
        last = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        #if os(macOS)
        MPNowPlayingInfoCenter.default().playbackState = .stopped
        #endif
    }
}
