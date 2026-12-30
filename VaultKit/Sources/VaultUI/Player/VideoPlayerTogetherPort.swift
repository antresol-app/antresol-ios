import AVFoundation
import Foundation
import VaultCore

/// What the session logic (`TogetherController`) does to the video player: it reads the place and the state of
/// `VideoPlayerController` and drives it without the player telling the session back. The player is held weakly:
/// the session may outlive it by a moment (the player closed, another title replaced it), and then every call is a
/// no-op that reads as a player that is blocked.
@MainActor
final class VideoPlayerTogetherPort: TogetherPlayerPort {
    private weak var player: VideoPlayerController?

    init(_ player: VideoPlayerController) {
        self.player = player
    }

    var itemId: Int64 { player?.item?.id ?? 0 }
    func position() -> Double { player?.currentAbsolute() ?? 0 }
    func duration() -> Double { player?.total ?? 0 }
    func isPaused() -> Bool { player.map { !$0.wantsPlay } ?? true }
    func isReady() -> Bool { player.map { $0.isPlayable && !$0.isSwitching } ?? false }
    func isBuffering() -> Bool { player.map { $0.wantsPlay && $0.engine.isBuffering } ?? false }
    func isBlocked() -> Bool {
        player.map { $0.isClosed || $0.error != nil || $0.screenOver != nil || $0.isSwitching } ?? true
    }
    func play() { player?.setPlaying(true) }
    func pause() { player?.setPlaying(false) }

    func seek(to seconds: Double) {
        guard let player else { return }
        // exact: a seek to the nearest keyframe lands seconds off, the drift stays, and the loop seeks again
        player.work = Task { [weak player] in await player?.seek(to: seconds, exact: true, announce: false) }
    }

    func rate() -> Double { player.map { Double($0.engine.rate) } ?? 1 }

    /// The speed is the player's default too: a new item, and a play after a pause, start at it.
    func setRate(_ rate: Double) {
        guard let player, let avPlayer = player.engine.avPlayer else { return }
        avPlayer.defaultRate = Float(rate)
        if player.wantsPlay, avPlayer.rate > 0 { avPlayer.rate = Float(rate) }
    }

    func setGain(_ gain: Double) {
        player?.engine.avPlayer?.volume = Float(gain)
    }

    func goToItem(_ itemId: Int64) {
        guard let player else { return }
        player.work = Task { [weak player] in await player?.follow(itemId: itemId) }
    }

    func audioSessionChanging() {
        player?.shieldFromSystemPause(for: 3)
    }

    func keepPlaying() {
        player?.keepPlaying()
    }
}
