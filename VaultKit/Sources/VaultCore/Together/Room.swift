import Foundation

// The voice room of a «Смотреть вместе» session as the session sees it: the data channel's messages, who is in
// the room, the levels of the voices, the link. The voice SDK is behind it (VaultVoice, which only the app
// links), so the session logic and its tests never load WebRTC.

/// How the link to the room stands.
public enum TogetherRoomLink: Sendable, Hashable {
    case connected
    /// The network blinked; the room is trying again by itself.
    case reconnecting
    /// The room is gone (the token ran out, the server closed it, the retries gave up).
    case disconnected
}

/// Somebody in the room: the room identity, and the profile's name (the voice token carries it).
public struct TogetherRoomPerson: Sendable, Hashable {
    public var identity: String
    public var name: String

    public init(identity: String, name: String) {
        self.identity = identity
        self.name = name
    }
}

/// What the room tells the session. The calls come on any thread; each is cheap and the session hops where it must.
public struct TogetherRoomHandlers: Sendable {
    /// A message of the data channel (`TogetherProtocol`) and who sent it.
    public var onMessage: @Sendable (TogetherMessage, TogetherRoomPerson) -> Void
    /// The levels (RMS, 0...1) of this device's microphone and of each other voice by room identity; every ~50 ms.
    /// The incoming track's own level, not the server's active-speaker news: that lags by ~300 ms.
    public var onLevels: @Sendable (_ own: Double, _ others: [String: Double]) -> Void
    /// Who else is in the room now.
    public var onParticipants: @Sendable ([TogetherRoomPerson]) -> Void
    public var onLink: @Sendable (TogetherRoomLink) -> Void
    /// The voice's diagnostics, every `TogetherVoiceDiag.every` while the room is joined; nil: none are read.
    public var onDiag: (@Sendable (TogetherVoiceDiag) -> Void)?

    public init(onMessage: @escaping @Sendable (TogetherMessage, TogetherRoomPerson) -> Void,
                onLevels: @escaping @Sendable (Double, [String: Double]) -> Void,
                onParticipants: @escaping @Sendable ([TogetherRoomPerson]) -> Void,
                onLink: @escaping @Sendable (TogetherRoomLink) -> Void,
                onDiag: (@Sendable (TogetherVoiceDiag) -> Void)? = nil) {
        self.onMessage = onMessage
        self.onLevels = onLevels
        self.onParticipants = onParticipants
        self.onLink = onLink
        self.onDiag = onDiag
    }
}

/// A joined room.
public protocol TogetherRoomHandle: AnyObject, Sendable {
    /// Puts a message on the data channel (reliable). False when it did not go (the room is not connected): the
    /// message is dropped, and a `wait` that went nowhere is not counted as told.
    @discardableResult
    func send(_ message: TogetherMessage) -> Bool
    /// Turns the microphone on or off; false when it could not be turned on (not allowed, none).
    func setMic(_ on: Bool) async -> Bool
    /// The other members' voices are played at this linear gain (`TogetherBalance.voiceGain`, above 1 at the middle
    /// of the balance and beyond: the platform puts a limiter after it). Takes effect at once, for the voices that
    /// are there and for those that come later.
    func setVoiceGain(_ gain: Double)
    /// Leaves the room and lets the audio go.
    func disconnect() async
}

/// A room that was joined, and whether the microphone is on in it (false: it was refused; the session goes on
/// without it).
public struct TogetherRoomConnection: Sendable {
    public var handle: any TogetherRoomHandle
    public var micOn: Bool

    public init(handle: any TogetherRoomHandle, micOn: Bool) {
        self.handle = handle
        self.micOn = micOn
    }
}

/// Joins the room at `url` (the address under the server) with the token a join gave; `mic` asks for the
/// microphone on at once. Throws when the room cannot be reached.
public typealias TogetherRoomConnector = @Sendable (_ url: String, _ token: String, _ handlers: TogetherRoomHandlers,
                                                    _ mic: Bool) async throws -> TogetherRoomConnection
