import Foundation
import VaultCore

/// A video that is not a library file: a stream an addon makes (`x/app`
/// run → `play`) or one the core's input player serves (`run` → `input`).
/// The player asks it for the stream like it asks `/api/play` for a file,
/// tells it where playback is, and lets it go at the end.
public struct WayStream: Sendable {
    public var title: String
    public var subtitle: String?
    /// The title's poster (an image reference), for the lock screen.
    public var poster: String?
    /// Where to start, seconds (what the server remembers).
    public var startSec: Double
    /// The length, when the answer says it (0: the player reads it from the stream).
    public var durationMs: Int64
    /// The player's «Качество» applies: the core transcodes (an input), not a stream played as it is.
    public var choosesQuality: Bool
    /// Seconds between two position reports while playing; nil: none are sent.
    public var reportEvery: TimeInterval?
    /// The stream for a request (the player's `PlayRequest`: where to start, which quality).
    public var open: @Sendable (PlayRequest) async throws -> PlayResponse
    /// A position the player wants saved.
    public var report: @Sendable (ProgressEvent) async -> Void
    /// The player is done with it.
    public var release: @Sendable () async -> Void
    /// «Озвучка и источник…»: opens the way's own step-by-step choice over the player; what it
    /// chooses replaces this stream where it is (`VideoPlayerController.switchStream`). nil: the
    /// stream has no choice of its own to offer (the core's input player).
    public var chooseSource: (@MainActor (VideoPlayerController) -> Void)?
    /// A slow start: the stream offered while there is no picture yet.
    public var instead: OfferInstead?
    /// «Продолжить на TV»: what a TV needs to play this stream itself (the addon's title and the play-ref
    /// `x/app/run` gave), or nil while there is no ref. nil: the stream cannot be handed over (an input).
    public var sendOnline: (@Sendable () async -> SendOnline?)?

    public init(title: String, subtitle: String? = nil, startSec: Double = 0, durationMs: Int64 = 0, choosesQuality: Bool = false,
                reportEvery: TimeInterval? = nil,
                open: @escaping @Sendable (PlayRequest) async throws -> PlayResponse,
                report: @escaping @Sendable (ProgressEvent) async -> Void = { _ in },
                release: @escaping @Sendable () async -> Void = {}) {
        self.title = title
        self.subtitle = subtitle
        self.startSec = startSec
        self.durationMs = durationMs
        self.choosesQuality = choosesQuality
        self.reportEvery = reportEvery
        self.open = open
        self.report = report
        self.release = release
    }

    /// How often the app reports while playing when the addon names a pace:
    /// its own, kept within what the server can use.
    static func pace(_ every: Double?) -> TimeInterval? {
        guard let every, every.isFinite, every > 0 else { return nil }
        return min(max(every, 3), 120)
    }

    /// The core's input player: `/api/play/input/{id}` plays it (direct or
    /// transcoded, with its tracks and quality), `…/progress` takes the position.
    public static func input(api: APIClient, info: InputInfo, title: String, subtitle: String?) -> WayStream {
        let id = info.id
        return WayStream(
            title: title.isEmpty ? info.name : title, subtitle: subtitle, startSec: info.startSec, choosesQuality: true,
            reportEvery: VaultCore.ProgressReporter.interval,
            open: { try await api.playInput(id: id, $0) },
            report: { event in
                try? await api.inputProgress(id: id, positionMs: event.positionMs, durationMs: event.durationMs, keepalive: event.isFinal)
            })
    }

    /// A stream the addon serves itself: the first answer is the stream; a
    /// new one (the link went stale, the player reloaded, another quality
    /// chosen in the player's «…») runs the way again for the same choice
    /// with `refresh`, and lets the old session go. The ref the answer gave
    /// (the file and the quality it plays) is what runs again; an answer
    /// without one runs the call as it was. `byHand` and `voices` go with every position (`WayProgress`).
    public static func direct(api: APIClient, addon: String, run: WayRunCall, play: WayPlay, title: String, subtitle: String?,
                              poster: String? = nil, byHand: Bool = false, voices: [String] = []) -> WayStream {
        let state = WaySession(first: play)
        let target = run.call.target
        let way = run.call.way
        var stream = WayStream(
            title: title, subtitle: subtitle, startSec: play.startSec, durationMs: play.durationMs,
            reportEvery: pace(play.progress?.every),
            open: { request in
                if let first = await state.takeFirst() { return first.playResponse() }
                if let old = await state.session { try? await api.wayStop(addon: addon, session: old) }
                var again = run
                again.refresh = true
                again.quick = false
                again.startSec = request.startSec
                again.call.ref = await state.ref ?? run.call.ref
                // another of the qualities the addon offered (the player's own «auto» is none of them)
                if await state.offers(request.quality) { again.quality = request.quality }
                guard case .play(let fresh) = try await api.wayRun(addon: addon, again) else { throw APIError.server(status: 0, message: nil) }
                await state.set(fresh)
                return fresh.playResponse()
            },
            report: { event in
                guard play.progress != nil else { return }
                let finished = event.isFinal && Double(event.positionMs) >= Double(event.durationMs) * VideoTimeline.finished
                let body = WayProgress(session: await state.session, way: way, target: target, positionMs: event.positionMs,
                                       durationMs: event.durationMs, finished: finished, byHand: byHand, voices: voices)
                try? await api.wayReport(addon: addon, path: play.progress?.path, body)
            },
            release: {
                if let session = await state.session { try? await api.wayStop(addon: addon, session: session) }
            })
        stream.poster = poster
        // the ref the last answer gave is the only form a TV takes; none yet: nothing to send
        stream.sendOnline = {
            guard let ref = await state.ref, !ref.isEmpty else { return nil }
            // a movie's season and episode go as 0, as the server reads them (and the Android app sends them)
            return SendOnline(addon: addon, way: way, kind: target.kind, tmdbId: target.tmdbId, season: target.season ?? 0,
                              episode: target.episode ?? 0, ref: ref, title: title.isEmpty ? nil : title,
                              poster: poster?.isEmpty == false ? poster : nil)
        }
        return stream
    }
}

/// The session of a stream an addon serves: the first answer waits to be
/// taken, a later one replaces the session.
actor WaySession {
    private var first: WayPlay?
    private(set) var session: String?
    /// The ref that plays the current stream again (nil: the addon gave none).
    private(set) var ref: String?
    private var options: [String]

    init(first: WayPlay) {
        self.first = first
        session = first.session
        ref = first.ref
        options = first.playResponse().streamQuality?.options ?? []
    }

    /// `name` is one of the qualities the current stream offers.
    func offers(_ name: String) -> Bool { options.contains(name) }

    func takeFirst() -> WayPlay? {
        defer { first = nil }
        return first
    }

    func set(_ play: WayPlay) {
        session = play.session
        ref = play.ref ?? ref
        options = play.playResponse().streamQuality?.options ?? options
    }
}
