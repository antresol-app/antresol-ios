import Foundation
import VaultCore

/// An invitation to watch together, as the banner shows it.
public struct TogetherInvitation: Equatable, Sendable, Identifiable {
    public var sessionId: Int64
    public var from: TogetherProfile
    /// The title as the inviter's apps show it («Сериал · серия»).
    public var title: String
    public var id: Int64 { sessionId }
}

/// The server's side of one session for `TogetherController`: the signed-in profile's API client.
@MainActor
final class APITogetherService: TogetherService {
    private let api: APIClient

    init(_ api: APIClient) {
        self.api = api
    }

    func putState(sessionId: Int64, state: TogetherState) async throws -> TogetherStateResult {
        try await api.putTogetherState(id: sessionId, state: state)
    }

    func session(id: Int64) async throws -> TogetherSessionView { try await api.togetherSession(id: id) }
    func clockSample() async throws -> ClockSample { try await api.sampleTogetherClock() }
    func join(id: Int64) async throws -> TogetherJoin { try await api.joinTogether(id: id) }
    func leave(id: Int64) async throws { try await api.leaveTogether(id: id) }
    func diag(id: Int64, _ diag: TogetherVoiceDiag) async { try? await api.postTogetherDiag(id: id, diag) }
}

extension AppModel {
    /// How long a line about the session stays over the player.
    static let togetherNoticeFor: Duration = .seconds(4)

    /// The voice service answers on this server (asked each time a player opens; a server without it, or an older one, says no).
    func refreshTogetherConfig() async {
        guard togetherRoom != nil, let api, !isOffline else {
            togetherAvailable = false
            return
        }
        let available = (try? await api.togetherConfig())?.available ?? false
        if togetherAvailable != available { togetherAvailable = available }
    }

    // MARK: events

    /// `together.invited`, `together.changed` and `together.ended` (`ServerEvent.together`: who it is for is the
    /// server's business; the session, who asked and the title come with an invitation).
    func receiveTogether(_ event: ServerEvent) {
        guard togetherRoom != nil, let event = event.together else { return }
        let sessionId = event.sessionId
        switch event {
        case .invited(let asked):
            // an invitation that does not say who asks is not shown
            guard together?.sessionId != sessionId, !togetherHidden.contains(sessionId), asked.from.id > 0 else { return }
            togetherInvitation = TogetherInvitation(sessionId: sessionId, from: asked.from, title: asked.item.title)
        case .changed:
            if together?.sessionId == sessionId {
                together?.refresh()
            } else if togetherInvitation?.sessionId == sessionId {
                // answered somewhere else, or taken back
                togetherTask = Task { await refreshTogether() }
            }
        case .ended:
            if togetherInvitation?.sessionId == sessionId { togetherInvitation = nil }
            if together?.sessionId == sessionId {
                together?.end()
                dropTogether()
                showTogetherNotice(L10n.togetherEnded)
            }
        }
    }

    /// When the event stream opens: whether the voice service answers, and only then what came meanwhile
    /// (`refreshTogether`). Without it nothing of Watch Together is asked or held: no list of sessions, no banner.
    func refreshTogetherOnConnect() async {
        await refreshTogetherConfig()
        guard togetherAvailable else {
            togetherInvitation = nil
            return
        }
        await refreshTogether()
    }

    /// The invitations that came while the stream was away, and the session this device is in.
    func refreshTogether() async {
        guard togetherRoom != nil, let api, phase == .main else { return }
        do {
            let sessions = try await api.togetherSessions()
            let asked = sessions.first { $0.from != nil && !togetherHidden.contains($0.id) && $0.id != together?.sessionId }
            togetherInvitation = asked.flatMap { s in
                s.from.map { TogetherInvitation(sessionId: s.id, from: $0, title: s.item.title) }
            }
            if let current = together, !sessions.contains(where: { $0.id == current.sessionId }) {
                // the session ended while the stream was away
                current.end()
                dropTogether()
                showTogetherNotice(L10n.togetherEnded)
            } else {
                together?.refresh()
            }
        } catch {
            _ = consume(error)
        }
    }

    /// «Позже»: the banner goes away, the invitation stands (it is not declined).
    public func hideTogetherInvitation() {
        guard let asked = togetherInvitation else { return }
        togetherHidden.insert(asked.sessionId)
        togetherInvitation = nil
    }

    // MARK: starting and joining

    /// The player's «Смотреть вместе»: starts a session for the title on screen, asks `invite`, and takes this
    /// player in. The player stays as it is; the others join where it is.
    public func startTogether(itemId: Int64, invite: [Int64]) async throws {
        guard let api, let controller = video else { return }
        let created = try await api.startTogether(itemId: itemId, invite: invite)
        let join = try await api.joinTogether(id: created.id)
        attachTogether(join, to: controller, receivedAt: Self.nowMs())
        // a saved copy of other files than the session's streams on from here
        await controller.followSessionFiles()
    }

    /// Comes into a session this profile is asked to (the banner, the push, the link): the player opens at the
    /// shared place.
    public func joinTogether(id: Int64) async {
        guard let api, togetherRoom != nil else { return }
        if together?.sessionId == id { return }
        do {
            let join = try await api.joinTogether(id: id)
            let received = Self.nowMs()
            if togetherInvitation?.sessionId == id { togetherInvitation = nil }
            let session = join.session
            let itemId = session.state.itemId > 0 ? session.state.itemId : session.item.id
            // a joiner starts at where the session is now (the host: where it left the title)
            let isHost = session.host.id == account?.userId
            let place = isHost ? nil : TogetherController.startPosition(of: join, receivedAt: received, now: Self.nowMs())
            nowPlayingOpen = false
            queueOpen = false
            playVideo(itemId: itemId, fileId: nil, fromStart: false, at: place, together: (join, received))
        } catch {
            if consume(error) { return }
            showTogetherNotice(AppModel.message(for: error, fallback: L10n.togetherJoinFailed))
        }
    }

    /// Puts the session logic on a player: what the viewer does goes to the session, and the next episode asks the
    /// session first.
    func attachTogether(_ join: TogetherJoin, to controller: VideoPlayerController, receivedAt: Int64) {
        guard let api, let connector = togetherRoom, let userId = account?.userId,
              let member = join.session.members.first(where: { $0.id == userId }) else { return }
        leaveTogether(videoPlays: true)
        let me = TogetherProfile(id: member.id, name: member.name, avatar: member.avatar, photo: member.photo)
        let session = TogetherController(join: join, me: me, port: VideoPlayerTogetherPort(controller), connector: connector,
                                         service: APITogetherService(api), joinedAt: receivedAt)
        controller.onTransport = { [weak session] in session?.transport($0) }
        controller.nextGate = { [weak session] itemId in
            guard let session else { return true }
            return await session.announceItem(itemId) == .go
        }
        controller.syncedStart = true
        together = session
        if togetherInvitation?.sessionId == join.session.id { togetherInvitation = nil }
        session.start(rtc: join.rtc)
    }

    // MARK: leaving

    /// This profile leaves the session (the button, or the player closing); `videoPlays`: the player stays open.
    public func leaveTogether(videoPlays: Bool) {
        guard let session = together else { return }
        dropTogether()
        // the session ends here and now (the player may close or be replaced right after, and the loop must not
        // touch it then); only the server is told later
        if session.leaveNow(videoPlays: videoPlays) {
            Task { await session.informServerOfLeaving() }
        }
        if videoPlays { showTogetherNotice(L10n.togetherLeft) }
    }

    /// The session is no more this device's: the player is a plain one again.
    private func dropTogether() {
        together = nil
        video?.onTransport = nil
        video?.nextGate = nil
        video?.syncedStart = false
    }

    func showTogetherNotice(_ text: String) {
        togetherNoticeKey += 1
        togetherNotice = TogetherNotice(id: togetherNoticeKey, text: text)
    }

    func clearTogetherNotice(_ id: Int) {
        if togetherNotice?.id == id { togetherNotice = nil }
    }

    static func nowMs() -> Int64 { Int64((Date().timeIntervalSince1970 * 1000).rounded()) }
}
