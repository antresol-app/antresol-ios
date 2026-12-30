import Foundation
import MediaPlayer
import VaultCore

/// The lock screen, Control Center and the Mac's Now Playing for a video:
/// title and episode, poster, duration, elapsed time and rate, plus play/pause,
/// ±10 s and scrubbing from the system controls.
@MainActor
final class VideoNowPlaying {
    private var targets: [(MPRemoteCommand, Any)] = []
    private var last: (elapsed: Int, rate: Float, duration: Int, title: String)?
    /// What is published, without the picture.
    private var info: [String: Any]?
    let artwork = NowPlayingArtwork()

    func attach(to player: VideoPlayerController) {
        guard targets.isEmpty else { return }
        let center = MPRemoteCommandCenter.shared()
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: VideoPlayerController.skip)]
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: VideoPlayerController.skip)]
        add(center.togglePlayPauseCommand) { [weak player] _ in
            MainActor.assumeIsolated { player?.togglePlay() }
            return .success
        }
        add(center.playCommand) { [weak player] _ in
            MainActor.assumeIsolated { if player?.wantsPlay == false { player?.togglePlay() } }
            return .success
        }
        add(center.pauseCommand) { [weak player] _ in
            MainActor.assumeIsolated { if player?.wantsPlay == true { player?.togglePlay() } }
            return .success
        }
        add(center.skipForwardCommand) { [weak player] _ in
            MainActor.assumeIsolated { player?.step(1) }
            return .success
        }
        add(center.skipBackwardCommand) { [weak player] _ in
            MainActor.assumeIsolated { player?.step(-1) }
            return .success
        }
        add(center.changePlaybackPositionCommand) { [weak player] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let position = e.positionTime
            MainActor.assumeIsolated {
                guard let player else { return }
                Task { await player.seek(to: position) }
            }
            return .success
        }
    }

    private func add(_ command: MPRemoteCommand, _ handler: @escaping @Sendable (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus) {
        command.isEnabled = true
        targets.append((command, command.addTarget(handler: handler)))
    }

    /// Cheap to call on every tick: the info changes only when a whole second does.
    func update(title: String, subtitle: String?, duration: Double, elapsed: Double, rate: Float) {
        let key = (Int(elapsed), rate, Int(duration), title)
        if let last, last.elapsed == key.0, last.rate == key.1, last.duration == key.2, last.title == key.3 { return }
        last = key
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyPlaybackDuration: max(0, duration),
            MPNowPlayingInfoPropertyElapsedPlaybackTime: max(0, elapsed),
            MPNowPlayingInfoPropertyPlaybackRate: Double(rate),
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
        ]
        if let subtitle { info[MPMediaItemPropertyArtist] = subtitle }
        self.info = info
        publish()
        #if os(macOS)
        MPNowPlayingInfoCenter.default().playbackState = rate > 0 ? .playing : .paused
        #endif
    }

    /// The poster of what plays (an episode: its series'), published as soon as it is here, paused or not.
    func setArtwork(_ source: NowPlayingArtwork.Source, local: LocalMedia, api: APIClient) {
        artwork.set(source, local: local, api: api) { [weak self] in self?.publish() }
    }

    private func publish() {
        guard var info else { return }
        if let image = artwork.image { info[MPMediaItemPropertyArtwork] = image }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    func clear() {
        artwork.clear()
        info = nil
        for (command, target) in targets { command.removeTarget(target) }
        targets = []
        last = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        #if os(macOS)
        MPNowPlayingInfoCenter.default().playbackState = .stopped
        #endif
    }
}
