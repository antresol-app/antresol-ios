import Foundation
import VaultCore

// «Смотреть вместе» in the player: what the session logic (`TogetherController`) knows of the player, the server
// and the audio, and what it tells the screen. The logic sees the world only through these, so its rules run
// without a player, a server or a voice room.

/// What the viewer did in the player (the session tells the others).
enum TogetherTransport: Equatable {
    case play
    case pause
    /// A seek to `seconds` on the whole title.
    case seek(Double)
}

/// What a move to another title (the next episode) came to.
enum TogetherAnnounce: Equatable {
    /// The session goes there, this player too.
    case go
    /// The server refused (a profile in the session may not watch it): this player stays, with the server's words.
    case refused(String)
}

/// What the session does to the local video; the player gives it (`VideoPlayerTogetherPort`).
@MainActor
protocol TogetherPlayerPort: AnyObject {
    /// The title now loaded (library item id).
    var itemId: Int64 { get }
    /// Seconds on the whole title (all parts, a restarted transcode session included), as exactly as the player knows.
    func position() -> Double
    /// Seconds in the whole title (0 until it is known).
    func duration() -> Double
    /// The player is paused (or asked to be).
    func isPaused() -> Bool
    /// The title is loaded and has shown its first frame. A load (the first, the next episode's, a seek that
    /// restarts the stream) is not a stall: nobody is made to wait for it.
    func isReady() -> Bool
    /// The picture stalls for data while it should play (after `isReady`).
    func isBuffering() -> Bool
    /// The player is stopped by something of its own (an error, a kid's time is up, closed): leave it be.
    func isBlocked() -> Bool
    func play()
    func pause()
    /// A seek that is not the viewer's: the session must not hear of it as a change. It lands on the frame asked
    /// for (a keyframe near it would leave the drift over its limit and be corrected again, for ever).
    func seek(to seconds: Double)
    /// The speed the player plays at (1 when it does not).
    func rate() -> Double
    func setRate(_ rate: Double)
    /// The film's gain from ducking (1 = as the viewer set it).
    func setGain(_ gain: Double)
    /// Another title is on (the next episode): go to it.
    func goToItem(_ itemId: Int64)
    /// The audio session is about to change for the voice: a stop it causes is not the viewer's pause.
    func audioSessionChanging()
    /// The audio session has changed: the film plays on if it was playing (a category change may stop the engine).
    func keepPlaying()
}

/// The server's side of a session. The real one asks `APIClient`; tests script it.
@MainActor
protocol TogetherService: AnyObject {
    func putState(sessionId: Int64, state: TogetherState) async throws -> TogetherStateResult
    func session(id: Int64) async throws -> TogetherSessionView
    func clockSample() async throws -> ClockSample
    func join(id: Int64) async throws -> TogetherJoin
    func leave(id: Int64) async throws
    /// The voice's diagnostics for the server's log (best effort: a refusal or a failure is dropped).
    func diag(id: Int64, _ diag: TogetherVoiceDiag) async
}

extension TogetherService {
    func diag(id: Int64, _ diag: TogetherVoiceDiag) async {}
}

/// The audio session and the microphone's permission, apart from the player.
@MainActor
struct TogetherAudio {
    /// Whether the microphone may be used (asks once if it was never asked).
    var requestMicrophone: () async -> Bool
    /// The audio session for the voice (`.playAndRecord` with the media mode and the system's echo-cancelled
    /// input, `.voiceChat` only where that is not there).
    var enterVoice: () -> Void
    /// The video's own audio session again.
    var leaveVoice: (_ videoPlays: Bool) -> Void

    static let system = TogetherAudio(
        requestMicrophone: { await AudioSessionConfig.requestMicrophone() },
        enterVoice: { AudioSessionConfig.activateForTogether() },
        leaveVoice: { AudioSessionConfig.deactivateTogether(videoPlays: $0) })
}

/// What a caption over the picture says somebody did.
struct TogetherCaption: Equatable, Identifiable {
    enum Kind: Equatable { case pause, play, seek, next }
    var id: Int
    var kind: Kind
    var name: String
    var memberId: Int64
}

/// A reaction floating up the left edge for 2 s.
typealias TogetherFloatingReaction = TogetherFloatingReactions.Item

/// One short line over the picture (a refusal), for a few seconds.
struct TogetherNotice: Equatable, Identifiable {
    var id: Int
    var text: String
}

/// The card «Ждём …»: who the film waits for, and how each of the others is.
struct TogetherWaiting: Equatable {
    /// The names the film waits for.
    var names: [String]
    /// Every other profile in the session.
    var rows: [TogetherWaitCard.Row]
    /// «Начать без него» is offered (after 20 s of waiting).
    var canStartWithout: Bool
}

/// What the screen shows of the session. Anything in it changes → a new value.
struct TogetherView: Equatable {
    enum Link: Equatable {
        /// The room is being joined.
        case connecting
        case connected
        /// The network blinked; the room tries again by itself.
        case reconnecting
        /// The room is lost; the film goes on in step by the server's snapshot, which is asked every 5 s,
        /// and the room is joined again with a growing wait.
        case lost
    }

    var link: Link = .connecting
    /// Everyone of the session, this profile first.
    var members: [TogetherMember] = []
    /// The profiles speaking now (ids; this one's too).
    var speaking: Set<Int64> = []
    var micOn = false
    /// The microphone is not allowed (the system's answer): it stays crossed, in red.
    var micDenied = false
    /// Counts the taps on the crossed microphone: each one shows the explanation (never on its own).
    var micHint = 0
    var waiting: TogetherWaiting?
    var caption: TogetherCaption?
    var reactions: [TogetherFloatingReaction] = []
    var notice: TogetherNotice?
    /// The server closed the session.
    var ended = false

    /// «Нет связи»: the room is not there (the capsule says it).
    var offline: Bool { link == .reconnecting || link == .lost }
}
