import Foundation
import Observation
import VaultCore

/// One «Смотреть вместе» session on this device: it keeps the shared place (the server's snapshot, then the data
/// channel's messages), makes the local video follow it by the rules of `TogetherSync`, holds the video for
/// somebody who buffers or has not come, ducks it for somebody who speaks, and says what the capsule, the
/// waiting card and the captions show. It knows the player only through `TogetherPlayerPort`, the server through
/// `TogetherService` and the voice room through `TogetherRoomConnector`.
///
/// The transport is the room's data channel (`TogetherProtocol`), the same on the web and on Android. It is not
/// `AVDelegatingPlaybackCoordinator`: the coordinator's other participants are reached only through a
/// GroupActivities session (FaceTime) or, since iOS 26, `AVPlaybackCoordinationMedium`, which joins players of
/// this one device; AVFoundation has no door for a transport of the app's own. So the rules of the other clients
/// (drift correction, a wait when somebody stalls, one shared sequence number) are applied to the AVPlayer
/// directly, as on the web.
///
/// Rules a loop needs to be kept out of (the plan's Review Focus):
/// - a position is the whole title's (parts and a restarted transcode session included), from the player;
/// - a load (the first, a joiner's, the next episode's, a seek that restarts the stream) is not buffering: nobody
///   is told to wait for it, and nothing is followed until the picture is ready; only a stall after that is a `wait`;
/// - a client that stalls for over a second says so, everyone holds, and when it is ready again it puts its own
///   place before it says it is done, so nobody has to seek over the time the wait took;
/// - a joiner never puts its own start position: it takes the server's snapshot (and the clock) and seeks to the
///   expected place; only the host puts the opening place of the session;
/// - a corrective seek is made at most every `seekCooldownMs`, never while the video loads or stalls, and leads
///   by what the last one took to load.
@MainActor @Observable
final class TogetherController {
    // MARK: the numbers

    /// A corrective seek is made at most this often (ms).
    static let seekCooldownMs: Int64 = 3_000
    /// A play that did not take is tried again after this (ms).
    static let playRetryMs: Int64 = 1_500
    /// What an action's caption stays on screen (ms).
    static let captionMs: Int64 = 2_000
    /// A refusal's line stays this long (ms).
    static let noticeMs: Int64 = 5_000
    /// The loop's period (ms).
    static let tickMs: Int64 = 100
    /// A voice counts as speaking this long after its last loud reading (ms): the glow does not flicker.
    static let speakHoldMs: Int64 = 300
    /// The player holds a seek to this much (seconds) before the title's end; the expected place is held to the same.
    static let endHoldSec = 0.5
    /// Clock pings at the start, and between them (ms).
    static let clockPings = 5
    static let clockGapMs: Int64 = 150
    /// The room is joined again after it was lost: the waits (ms), the last one repeats for as long as the session lives.
    static let rejoinWaitsMs: [Int64] = [2_000, 5_000, 10_000, 20_000, 30_000]
    /// While the room is lost (or an action waits to be put again) the server's snapshot is asked this often (ms).
    static let pollMs: Int64 = 5_000
    /// How many times a move to another title is put again after the server found the place stale.
    static let announceTries = 3
    /// The longest a corrective seek leads by (seconds).
    static let maxLead = 3.0
    /// A player that is not on the session's title is sent there again after this, if the first ask did not take (ms).
    static let followRetryMs: Int64 = 3_000
    /// What a speaker with no known profile is keyed by in `speakUntil` (this device's own voice).
    private static let selfVoice = "\u{0}self"

    // MARK: what the screen reads

    private(set) var view: TogetherView
    /// The film/voices balance (0...1, `TogetherBalance`): kept on this device, applied live to the voices' gain and
    /// to how far the film goes down while somebody speaks.
    private(set) var balance: Double

    // MARK: wiring

    let sessionId: Int64
    private let hostId: Int64
    let me: TogetherProfile
    @ObservationIgnored var port: any TogetherPlayerPort
    @ObservationIgnored private let connector: TogetherRoomConnector
    @ObservationIgnored private let service: any TogetherService
    @ObservationIgnored private let audio: TogetherAudio
    @ObservationIgnored private let now: () -> Int64
    /// Waits `ms` milliseconds (tests make it instant).
    @ObservationIgnored private let sleep: (Int64) async -> Void
    @ObservationIgnored private let autoTick: Bool
    /// Where the balance is kept (`together.balance`).
    @ObservationIgnored private let defaults: UserDefaults

    /// What the room says, in the order it said it: one queue, drained by one task, not a task per call.
    private enum RoomEvent: Sendable {
        case message(TogetherMessage, TogetherRoomPerson)
        case levels(own: Double, others: [String: Double])
        case participants([TogetherRoomPerson])
        case link(TogetherRoomLink)
        case diag(TogetherVoiceDiag)
    }
    @ObservationIgnored private let inbox: AsyncStream<RoomEvent>
    @ObservationIgnored private let inboxIn: AsyncStream<RoomEvent>.Continuation
    @ObservationIgnored private var inboxTask: Task<Void, Never>?

    // MARK: the shared place

    /// The place the video follows: the held one (optimistic when this device put it and it is not confirmed).
    @ObservationIgnored private(set) var shared: TogetherState
    /// The highest sequence number the server or a peer is known to hold (this device's own puts count once the
    /// server took them).
    @ObservationIgnored private(set) var seq: Int64
    /// The highest sequence number this device has put on its way, so that actions made in a row (a scrub) take one
    /// number each.
    @ObservationIgnored private(set) var outSeq: Int64
    /// This device's last action that the server could not be told of (out of reach): put again after the next
    /// sync. It uses up no number meanwhile.
    @ObservationIgnored private(set) var pending: TogetherState?
    /// When the server's place was last asked for (while the room is lost, or an action waits to be put again).
    @ObservationIgnored private var lastSyncAt: Int64 = .min / 2
    /// The server's clock minus this device's (ms).
    @ObservationIgnored private var offset: Double
    @ObservationIgnored private var members: [TogetherMember]

    // MARK: the room

    @ObservationIgnored private var room: (any TogetherRoomHandle)?
    @ObservationIgnored private var roomOn = false
    @ObservationIgnored private var voiceEntered = false
    /// The microphone is to be on (the default; the viewer's own choice after that).
    @ObservationIgnored private var micWanted = true
    @ObservationIgnored private var presentIdentities: [String: String] = [:]
    /// The room identities listed in the room now.
    @ObservationIgnored private var inRoom: Set<String> = []
    /// The name a room identity carries in its token, from the room's list and from its messages (a sender the room
    /// does not list yet has an empty identity, and the profile is in `by`).
    @ObservationIgnored private var names: [String: String] = [:]
    /// Room identity → profile id, learned from the messages (`by`); the voice token carries the name, not the id.
    @ObservationIgnored private var learned: [String: Int64] = [:]
    @ObservationIgnored private var rejoinTask: Task<Void, Never>?

    // MARK: holding and following

    private struct Waiter {
        var name: String
        var identity: String
    }

    /// Profiles that stall now, and those the viewer chose to start without.
    @ObservationIgnored private var waiters: [Int64: Waiter] = [:]
    @ObservationIgnored private var ignored: Set<Int64> = []
    @ObservationIgnored private var holdSince: Int64 = 0
    /// The video was paused for a hold (so it plays again when the hold ends).
    @ObservationIgnored private var heldPause = false
    /// The film has been started in this session (a playing state was shared): from then on nobody is waited for to «come».
    @ObservationIgnored private var played: Bool
    /// The ones asked have not all come yet (the film waits for them, once).
    @ObservationIgnored private var wasGathering = false
    /// The session was not started when this device came in: the film is waited for to start, and this device says
    /// whether it has a picture (`wait`).
    @ObservationIgnored private let opening: Bool
    /// This player has shown its first frame.
    @ObservationIgnored private var arrived = false
    /// What this device has told the room of its arrival (`opening` only).
    @ObservationIgnored private var reported = Arrival.none
    /// What each profile last said of itself (`wait`): false is «I have a picture».
    @ObservationIgnored private var lastWait: [Int64: Bool] = [:]

    private enum Arrival {
        case none, loading, ready
    }
    /// The host has put the opening place of the session.
    @ObservationIgnored private var opened = false
    /// The film ended where the session could not go on (the next episode was refused): it stays there.
    @ObservationIgnored private var holdAtEnd = false

    @ObservationIgnored private var bufferingSince: Int64 = 0
    @ObservationIgnored private var sentWait = false
    /// «Ready» is owed to the others (the room was not there to take it).
    @ObservationIgnored private var owedReady = false
    @ObservationIgnored private var rateActive = false
    @ObservationIgnored private var appliedRate = 1.0
    @ObservationIgnored private var lastSeekAt: Int64 = .min / 2
    @ObservationIgnored private var lastPlayTryAt: Int64 = .min / 2
    /// When the player was last sent to the session's title (a load that did not take is asked again).
    @ObservationIgnored private var lastFollowAt: Int64 = .min / 2
    /// The paused place the last corrective seek went to: a player that landed near it is not sent again.
    @ObservationIgnored private var pausedSeekTarget: Double?
    /// When the last corrective seek was asked, until the picture is ready again: what it took is the next one's lead.
    @ObservationIgnored private var seekAskedAt: Int64?
    @ObservationIgnored private var lead = 0.0

    // MARK: voices, captions

    @ObservationIgnored private var ducker: Ducker!
    @ObservationIgnored private var speakUntil: [String: Int64] = [:]
    @ObservationIgnored private var nextKey = 1
    @ObservationIgnored private var captionUntil: Int64 = 0
    @ObservationIgnored private var noticeUntil: Int64 = 0
    @ObservationIgnored private var reactionUntil: [Int: Int64] = [:]

    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private(set) var stopped = false

    init(join: TogetherJoin, me: TogetherProfile, port: any TogetherPlayerPort, connector: @escaping TogetherRoomConnector,
         service: any TogetherService, audio: TogetherAudio = .system, joinedAt: Int64? = nil,
         now: @escaping () -> Int64 = { Int64((Date().timeIntervalSince1970 * 1000).rounded()) },
         sleep: @escaping (Int64) async -> Void = { try? await Task.sleep(for: .milliseconds($0)) },
         autoTick: Bool = true, defaults: UserDefaults = .standard) {
        let session = join.session
        sessionId = session.id
        hostId = session.host.id
        self.me = me
        self.port = port
        self.connector = connector
        self.service = service
        self.audio = audio
        self.now = now
        self.sleep = sleep
        self.autoTick = autoTick
        self.defaults = defaults
        let stored = TogetherBalance.stored(in: defaults)
        balance = stored
        (inbox, inboxIn) = AsyncStream.makeStream(of: RoomEvent.self)
        shared = session.state
        seq = session.state.seq
        outSeq = session.state.seq
        // a session whose place was put more than once (the opening one is the host's, paused) is under way
        played = session.state.playing || session.state.seq > 1
        opening = !played
        // the join's own clock reading until the pings give a better one
        offset = Double(session.serverMs - (joinedAt ?? now()))
        members = Self.ordered(session.members, me: me.id)
        view = TogetherView(link: .connecting, members: Self.ordered(session.members, me: me.id))
        ducker = Ducker(remoteSustainMs: Ducker.remoteSustainMs, balance: stored) { [weak self] gain in self?.port.setGain(gain) }
    }

    /// The slider of the capsule's «Звук»: the new balance is kept, the film's ducking follows it, and the voices'
    /// gain in the room changes at once (no reconnect).
    func setBalance(_ value: Double) {
        let b = TogetherBalance.clamped(value)
        guard b != balance else { return }
        balance = b
        TogetherBalance.store(b, in: defaults)
        ducker.balance = b
        room?.setVoiceGain(TogetherBalance.voiceGain(b))
    }

    deinit {
        // a session dropped without `stop` still lets its queue's reader go
        inboxIn.finish()
    }

    /// This profile first, the others as the server lists them.
    private static func ordered(_ members: [TogetherMember], me: Int64) -> [TogetherMember] {
        members.filter { $0.id == me } + members.filter { $0.id != me }
    }

    /// Where a joiner starts: the shared place as it is now, from the join's own snapshot.
    static func startPosition(of join: TogetherJoin, receivedAt: Int64, now: Int64) -> Double {
        TogetherSync.expectedPosition(join.session.state, nowServerMs: join.session.serverMs + (now - receivedAt))
    }

    // MARK: lifecycle

    /// Joins the room, learns the server's clock and the server's snapshot, and starts the loop.
    func start(rtc: TogetherRtc) {
        guard !stopped else { return }
        if port.isReady() { arrived = true }
        inboxTask = Task { [weak self, inbox] in
            for await event in inbox {
                guard let self else { return }
                self.receive(event)
            }
        }
        if autoTick {
            timer = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(Self.tickMs))
                    guard !Task.isCancelled, let self else { return }
                    self.tick()
                }
            }
        }
        track { await self.measureClock() }
        track { await self.resync() }
        track { await self.joinRoom(rtc) }
    }

    /// Ends the session on this device at once: the loop, the film's gain and speed, and (as soon as the voice
    /// room has let go of the microphone) the audio session. Nothing here waits for the network, so the player
    /// may close right after.
    func stop(videoPlays: Bool = true) {
        guard !stopped else { return }
        stopped = true
        timer?.cancel()
        timer = nil
        rejoinTask?.cancel()
        rejoinTask = nil
        inboxIn.finish()
        inboxTask?.cancel()
        inboxTask = nil
        let leaving = room
        room = nil
        roomOn = false
        port.setGain(1)
        if appliedRate != 1 { port.setRate(1) }
        let inVoice = voiceEntered
        voiceEntered = false
        guard leaving != nil || inVoice else { return }
        let audio = audio
        let port = port
        // The room goes first: the audio session is changed only once its engine has let go of the microphone, or
        // the category would leave `.playAndRecord` under a running input. The film is not the viewer's to pause
        // meanwhile, so it is put right if the change stopped it. A player that closed with the session (`videoPlays`
        // false) deactivated the audio session while the room still held the input, which the system refused: it goes
        // off now (`leaveVoice`), with the apps that were paused for the film told.
        tasks.append(Task {
            if let leaving { await leaving.disconnect() }
            guard inVoice else { return }
            port.audioSessionChanging()
            audio.leaveVoice(videoPlays)
            if videoPlays { port.keepPlaying() }
        })
    }

    /// The viewer leaves: the session ends here at once (`stop`); false when it was over already.
    func leaveNow(videoPlays: Bool = true) -> Bool {
        guard !stopped else { return false }
        stop(videoPlays: videoPlays)
        return true
    }

    /// Tells the server this profile has left (after `leaveNow`; the others go on).
    func informServerOfLeaving() async {
        try? await service.leave(id: sessionId)
    }

    /// The viewer leaves: the others go on. `videoPlays`: the player stays open and plays on alone.
    func leave(videoPlays: Bool = true) async {
        guard leaveNow(videoPlays: videoPlays) else { return }
        await informServerOfLeaving()
    }

    /// The server closed the session (`together.ended`).
    func end() {
        patch { $0.ended = true }
        stop()
    }

    /// Tasks the logic starts on the side (tests wait for them with `settle`).
    private func track(_ work: @escaping @MainActor () async -> Void) {
        let task = Task { await work() }
        tasks.append(task)
        // finished ones are not kept for ever (only `settle`, the tests', empties it)
        if tasks.count > 64 { tasks.removeFirst(tasks.count - 64) }
    }

    /// Waits for the side tasks started so far (tests).
    func settle() async {
        while let t = tasks.popLast() { await t.value }
    }

    // MARK: the room

    private func handlers() -> TogetherRoomHandlers {
        let queue = inboxIn
        return TogetherRoomHandlers(
            onMessage: { message, from in queue.yield(.message(message, from)) },
            onLevels: { own, others in queue.yield(.levels(own: own, others: others)) },
            onParticipants: { list in queue.yield(.participants(list)) },
            onLink: { link in queue.yield(.link(link)) },
            onDiag: { diag in queue.yield(.diag(diag)) })
    }

    private func receive(_ event: RoomEvent) {
        switch event {
        case .message(let message, let from): onMessage(message, from: from)
        case .levels(let own, let others): onLevels(own: own, others: others)
        case .participants(let list): onParticipants(list)
        case .link(let link): onLink(link)
        case .diag(let diag):
            let id = sessionId
            track { [service] in await service.diag(id: id, diag) }
        }
    }

    /// Joins the room with the data channel first: the microphone's permission is asked meanwhile, not before.
    private func joinRoom(_ rtc: TogetherRtc) async {
        do {
            let connection = try await connector(rtc.url, rtc.token, handlers(), false)
            if stopped {
                await connection.handle.disconnect()
                return
            }
            room = connection.handle
            roomOn = true
            connection.handle.setVoiceGain(TogetherBalance.voiceGain(balance))
            patch { $0.link = .connected }
            // whoever has a place newer than the snapshot says so
            send(.hello)
            reportArrival()
            // the viewer's own choice stands across a lost room: a microphone turned off stays off
            if micWanted { track { await self.startMic() } }
        } catch {
            if !stopped {
                patch { $0.link = .lost }
                startRejoin()
            }
        }
    }

    func onLink(_ link: TogetherRoomLink) {
        guard !stopped else { return }
        switch link {
        case .reconnecting:
            patch { $0.link = .reconnecting }
        case .connected:
            roomOn = true
            patch { $0.link = .connected }
            // the network blinked: what was said meanwhile is lost, the server's snapshot is not
            track { await self.resync() }
            room?.send(.hello)
        case .disconnected:
            guard roomOn else { return }
            roomOn = false
            patch { $0.link = .lost }
            startRejoin()
        }
    }

    /// Joins again for as long as the session lives: a fresh pass, with a wait that grows to half a minute.
    private func startRejoin() {
        guard rejoinTask == nil, !stopped else { return }
        rejoinTask = Task { [weak self] in
            var attempt = 0
            while let self, !self.stopped, !self.roomOn {
                let waits = Self.rejoinWaitsMs
                await self.sleep(waits[min(attempt, waits.count - 1)])
                guard !self.stopped, !Task.isCancelled else { break }
                attempt += 1
                do {
                    let join = try await self.service.join(id: self.sessionId)
                    guard !self.stopped else { break }
                    let old = self.room
                    self.room = nil
                    if let old { await old.disconnect() }
                    await self.joinRoom(join.rtc)
                    if self.roomOn { await self.resync() }
                } catch let error as APIError {
                    switch error {
                    case .notFound, .forbidden, .server(status: 410, _):
                        // the session is over (404, 410), or this profile is not in it any more (403)
                        self.end()
                        return
                    default:
                        continue
                    }
                } catch {
                    continue
                }
            }
            self?.rejoinTask = nil
        }
    }

    func onParticipants(_ list: [TogetherRoomPerson]) {
        guard !stopped else { return }
        let fresh = list.filter { !inRoom.contains($0.identity) }
        inRoom = Set(list.map(\.identity))
        presentIdentities = Dictionary(list.map { ($0.identity, $0.name) }, uniquingKeysWith: { _, last in last })
        for person in list { names[person.identity] = person.name }
        for (id, waiter) in waiters {
            if waiter.identity.isEmpty {
                // its wait came before the room listed it: found by its name when only one in the room has it
                let same = list.filter { $0.name == waiter.name }
                if same.count == 1 { waiters[id]?.identity = same[0].identity }
            } else if !inRoom.contains(waiter.identity) {
                // somebody who left the room is not waited for
                waiters[id] = nil
                ignored.remove(id)
            }
        }
        // a device that has just joined may have lost the greeting it asked for: it is told without asking
        if !fresh.isEmpty { greet() }
        syncLocal()
        settle(now())
    }

    /// What a device that has just come in needs: the place held, and whether this device is ready (a film not
    /// started is waited for).
    private func greet() {
        if shared.seq > 0 { room?.send(.state(shared)) }
        if opening, reported != .none { room?.send(.wait(by: me.id, waiting: !arrived)) }
    }

    // MARK: the server's clock

    private func measureClock() async {
        var samples: [ClockSample] = []
        for i in 0..<Self.clockPings where !stopped {
            if let sample = try? await service.clockSample() { samples.append(sample) }
            if i < Self.clockPings - 1 { await sleep(Self.clockGapMs) }
        }
        if !samples.isEmpty, !stopped { offset = TogetherSync.estimateOffset(samples) }
    }

    private func serverNow() -> Int64 { now() + Int64(offset.rounded()) }

    // MARK: the shared place

    /// The session's place and its people again from the server (after a blink of the network, every few seconds
    /// while the room is lost or an action waits to be put again). The server's own state is the truth, even at the
    /// same number; an action made while the server could not be reached is put again unless somebody acted later.
    func resync() async {
        do {
            let s = try await service.session(id: sessionId)
            guard !stopped else { return }
            members = Self.ordered(s.members, me: me.id)
            let st = s.state
            if let intent = pending {
                pending = nil
                if st.seq > seq, st.atMs > intent.atMs {
                    adopt(st, fromServer: true)
                } else {
                    if st.seq > seq { seq = st.seq }
                    publish(position: TogetherSync.expectedPosition(intent, nowServerMs: serverNow()), playing: intent.playing,
                            itemId: intent.itemId)
                }
            } else {
                adopt(st, fromServer: true)
            }
            patch { _ in }
        } catch let error as APIError {
            if case .notFound = error, !stopped { end() }
        } catch {
            // the next poll or event tries again
        }
    }

    /// The roster changed (`together.changed`).
    func refresh() {
        track { await self.resync() }
    }

    /// A state from elsewhere (the channel, the server): taken when its number is above the one held. At the same
    /// number it is taken only when it is the server's own (`fromServer`: a snapshot, or a state the room passed on
    /// as the server's): two devices that put the same number at once are decided by the server, the same for
    /// everyone. A state the server has not seen (this device's own, on its way) is not replaced by an older one.
    private func adopt(_ s: TogetherState, fromServer: Bool = false) {
        let newer = s.seq > seq
        let tie = fromServer && s.seq == seq && s.seq >= shared.seq && s != shared
        guard newer || tie else { return }
        seq = max(seq, s.seq)
        outSeq = max(outSeq, seq)
        take(s)
    }

    private func take(_ s: TogetherState) {
        let prev = shared
        shared = s
        holdAtEnd = false
        if s.playing { played = true }
        if s.by != me.id { say(prev, s) }
        if s.itemId > 0, s.itemId != port.itemId {
            lastFollowAt = .min / 2
            followItem(now())
            return
        }
        lastSeekAt = .min / 2
        syncLocal()
    }

    /// The state this device would put next: its number above every one seen or put, not yet held.
    private func stateFor(position: Double, playing: Bool, itemId: Int64? = nil) -> TogetherState {
        TogetherState(itemId: itemId ?? (shared.itemId > 0 ? shared.itemId : port.itemId), position: max(0, position), rate: 1,
                      playing: playing, atMs: serverNow(), by: me.id, seq: max(seq, outSeq) + 1)
    }

    /// Takes a state of this device as the one followed and tells the room (the server's word is still to come).
    private func hold(_ s: TogetherState) {
        outSeq = max(outSeq, s.seq)
        shared = s
        if s.playing { played = true }
        room?.send(.state(s))
    }

    /// The server took this device's state: it is the server's now, whatever of the same number was taken from the
    /// room meanwhile.
    private func acked(_ s: TogetherState) {
        seq = max(seq, s.seq)
        pending = nil
        if shared.seq <= s.seq, shared != s {
            shared = s
            lastSeekAt = .min / 2
            syncLocal()
        }
    }

    /// The server turned this device's state down (a stale number): its own state is the truth, and the room is told
    /// so (marked as the server's), so the device that took ours first ends on the same one.
    private func overruled(_ theirs: TogetherState) {
        pending = nil
        adopt(theirs, fromServer: true)
        room?.send(.state(theirs, server: true))
    }

    /// The server could not be reached (or failed): the action is kept to be put again, and uses up no number
    /// meanwhile. A refusal (not in the session, not allowed) does not get better by trying again.
    private func unreached(_ s: TogetherState, _ error: Error) {
        if let api = error as? APIError {
            switch api {
            case .offline, .server(status: 500..., _), .decoding: break
            default: return
            }
        }
        pending = s
        outSeq = seq
        lastSyncAt = now()
    }

    /// Puts a new place (this device's action): held at once, told on the channel and to the server.
    private func publish(position: Double, playing: Bool, itemId: Int64? = nil) {
        let s = stateFor(position: position, playing: playing, itemId: itemId)
        hold(s)
        track {
            do {
                let result = try await self.service.putState(sessionId: self.sessionId, state: s)
                guard !self.stopped else { return }
                switch result {
                case .accepted: self.acked(s)
                case .stale(let server): self.overruled(server)
                }
            } catch {
                guard !self.stopped else { return }
                self.unreached(s, error)
            }
        }
    }

    /// The viewer pressed play or pause or moved the position.
    func transport(_ e: TogetherTransport) {
        guard !stopped else { return }
        holdAtEnd = false
        switch e {
        case .seek(let to): publish(position: to, playing: shared.playing)
        case .play: publish(position: port.position(), playing: true)
        case .pause: publish(position: port.position(), playing: false)
        }
        // a seek in flight is not a drift to correct
        lastSeekAt = now()
    }

    /// The viewer's player goes on to another title (the next episode): everyone does, when the server allows it
    /// (a profile in the session may not watch it, or it is no neighbour of the one playing: 403 and why). The
    /// server is asked first, so nobody is sent where the session cannot go; only a refusal holds this player back,
    /// with one line and no replay at the end.
    func announceItem(_ itemId: Int64) async -> TogetherAnnounce {
        if stopped || shared.itemId == itemId { return .go }
        for _ in 0..<Self.announceTries {
            let s = stateFor(position: 0, playing: true, itemId: itemId)
            outSeq = max(outSeq, s.seq)
            do {
                let result = try await service.putState(sessionId: sessionId, state: s)
                if stopped { return .go }
                switch result {
                case .accepted:
                    hold(s)
                    acked(s)
                    return .go
                case .stale(let server):
                    // somebody put a place at the same moment: theirs is the truth; if it already goes there, so does this
                    overruled(server)
                    if server.itemId == itemId { return .go }
                }
            } catch {
                if let api = error as? APIError {
                    switch api {
                    case .forbidden(let reason, _):
                        outSeq = seq
                        // the title is over here and the room's place still runs: it stops, so nobody plays or seeks over the end
                        if !stopped, shared.playing { publish(position: port.position(), playing: false) }
                        refuse(reason ?? "")
                        return .refused(reason ?? "")
                    case .notFound, .server(status: 410, _):
                        // the session is over: the viewer's player goes on alone, and nobody is told to follow
                        outSeq = seq
                        return .go
                    case .offline, .server(status: 500..., _), .decoding:
                        break
                    default:
                        // the server will not take it (a bad request): the others are not moved, and neither is this one
                        outSeq = seq
                        if !stopped, shared.playing { publish(position: port.position(), playing: false) }
                        refuse("")
                        return .refused("")
                    }
                }
                // the server is out of reach: the room still carries it, and the server is told when it is back
                if !stopped {
                    hold(s)
                    unreached(s, error)
                }
                return .go
            }
        }
        return .go
    }

    /// The next episode is refused: the film stays where it is, one line says why, and nothing starts it again.
    private func refuse(_ reason: String) {
        holdAtEnd = true
        say(notice: reason.isEmpty ? L10n.togetherCannotNext : reason)
    }

    /// One short line over the picture for a few seconds.
    private func say(notice text: String) {
        noticeUntil = now() + Self.noticeMs
        patch { $0.notice = TogetherNotice(id: self.freshKey(), text: text) }
    }

    // MARK: messages

    func onMessage(_ message: TogetherMessage, from: TogetherRoomPerson) {
        guard !stopped else { return }
        // the room may not list a sender that has only just joined yet: no identity, and the profile is in `by`
        if !from.identity.isEmpty { names[from.identity] = from.name }
        switch message {
        case .state(let s, let server):
            learn(from.identity, s.by)
            adopt(s, fromServer: server)
        case .react(let emoji, let by):
            learn(from.identity, by)
            if by != me.id { showReaction(emoji, name: nameOf(by) ?? from.name) }
        case .wait(let by, let waiting):
            learn(from.identity, by)
            if by == me.id { break }
            lastWait[by] = waiting
            if waiting {
                waiters[by] = Waiter(name: nameOf(by) ?? from.name, identity: from.identity)
            } else {
                waiters[by] = nil
                ignored.remove(by)
            }
            syncLocal()
            settle(now())
        case .hello:
            greet()
        }
    }

    private func learn(_ identity: String, _ profile: Int64) {
        if !identity.isEmpty, profile > 0 { learned[identity] = profile }
    }

    private func nameOf(_ id: Int64) -> String? {
        let name = members.first { $0.id == id }?.name
        return name?.isEmpty == false ? name : nil
    }

    /// The profile behind a room identity: learned from its messages, else the one member of that name.
    private func memberId(identity: String) -> Int64? {
        if let id = learned[identity] { return id }
        guard let name = names[identity], !name.isEmpty else { return nil }
        // a profile some other identity was seen to be is not this one
        let claimed = Set(learned.values)
        let named = members.filter { $0.name == name && $0.id != me.id && !claimed.contains($0.id) }
        return named.count == 1 ? named[0].id : nil
    }

    // MARK: following the place

    /// Who the film is held for now: those who stall, and, before it was started, those asked who have not come.
    private func holders() -> [(id: Int64, name: String)] {
        var out: [(id: Int64, name: String)] = []
        for (id, waiter) in waiters where !ignored.contains(id) {
            // a profile that has left the session is not waited for
            if members.first(where: { $0.id == id })?.status == TogetherStatus.left { continue }
            out.append((id, waiter.name))
        }
        if !played {
            for m in members where m.id != me.id && !ignored.contains(m.id) && !out.contains(where: { $0.id == m.id }) {
                if m.status == TogetherStatus.invited {
                    // the film has not been started: it waits for those asked who have not come
                    out.append((m.id, m.name))
                } else if m.status == TogetherStatus.joined, hostId == me.id, lastWait[m.id] != false {
                    // the host starts it only for those who have shown a picture: joined on the server is not yet there
                    out.append((m.id, m.name))
                }
            }
        }
        return out.sorted { $0.id < $1.id }
    }

    /// The session is on another title: this player goes there. Not while it is still opening its first title (a
    /// joiner's: that load is already on its way, a second one would race it and start from 0); then, once it has a
    /// title, it is sent. A load that did not take (the player was busy) is asked again after a few seconds.
    private func followItem(_ at: Int64) {
        guard port.itemId != 0, at - lastFollowAt >= Self.followRetryMs else { return }
        lastFollowAt = at
        port.goToItem(shared.itemId)
    }

    private func tryPlay(_ at: Int64) {
        if at - lastPlayTryAt < Self.playRetryMs { return }
        lastPlayTryAt = at
        port.play()
    }

    /// Makes the local video what the shared place says: held, paused, playing in step.
    private func syncLocal() {
        guard !stopped, !port.isBlocked() else { return }
        let at = now()
        // the session is on another title (the player is on its way there): nothing of this one to follow
        if shared.itemId > 0, shared.itemId != port.itemId {
            followItem(at)
            return
        }
        if !holders().isEmpty {
            if !port.isPaused() {
                port.pause()
                heldPause = true
            }
            return
        }
        if heldPause {
            heldPause = false
            if shared.playing, port.isPaused(), !holdAtEnd { tryPlay(at) }
        }
        // a paused room is not played for, not even by a video that has no picture yet
        if shared.seq > 0, !shared.playing, !port.isPaused() { port.pause() }
        // the picture is still loading or stalls: nothing to follow yet, and the lead of the next seek is known
        guard port.isReady() else { return }
        if let asked = seekAskedAt {
            seekAskedAt = nil
            lead = min(Self.maxLead, max(0, Double(at - asked) / 1000))
        }
        if port.isBuffering() { return }
        // no place was put yet (the host's opening one is still to come): there is none to follow
        guard shared.seq > 0 else { return }
        reassertRate()
        let local = port.position()
        var expected = TogetherSync.expectedPosition(shared, nowServerMs: serverNow())
        // the room's place runs on past the title's end: held to the title's length
        let duration = port.duration()
        if duration > 0 { expected = min(expected, max(0, duration - Self.endHoldSec)) }
        if !shared.playing {
            if rateActive { setRate(1) }
            if abs(local - expected) >= TogetherSync.ignoreDriftSec, at - lastSeekAt >= Self.seekCooldownMs {
                // a paused picture that landed within a second of the place asked for has landed where it can
                // (a keyframe, a segment): it is not sent again and again
                if let target = pausedSeekTarget, abs(target - expected) < 0.01, abs(local - target) < 1 { return }
                pausedSeekTarget = expected
                correctiveSeek(to: expected, playing: false, at: at)
            }
            return
        }
        pausedSeekTarget = nil
        if holdAtEnd { return }
        if port.isPaused() {
            tryPlay(at)
            return
        }
        switch TogetherSync.correction(local: local, expected: expected, rateActive: rateActive) {
        case .none:
            if rateActive { setRate(1) }
        case .rate(let rate):
            setRate(rate)
        case .seek(let to):
            if at - lastSeekAt >= Self.seekCooldownMs {
                if rateActive { setRate(1) }
                correctiveSeek(to: to, playing: true, at: at)
            }
        }
    }

    /// A seek the session makes: it leads by what the last one took to load (the place moves on meanwhile).
    private func correctiveSeek(to: Double, playing: Bool, at: Int64) {
        lastSeekAt = at
        seekAskedAt = at
        port.seek(to: to + (playing ? lead * shared.rate : 0))
    }

    private func setRate(_ rate: Double) {
        // the same speed is not set again every tick
        if appliedRate == rate { return }
        appliedRate = rate
        rateActive = rate != 1
        port.setRate(rate)
    }

    /// The player lost the speed (a new item, a new stream replaced the old): it is given again.
    private func reassertRate() {
        guard rateActive, !port.isPaused(), abs(port.rate() - appliedRate) > 0.001 else { return }
        port.setRate(appliedRate)
    }

    /// «Начать без него»: the film goes on without those it waits for.
    func startWithout() {
        guard !stopped else { return }
        for h in holders() { ignored.insert(h.id) }
        // a new place of this device's own: nobody is to seek over the time the wait took
        publish(position: port.position(), playing: true)
        syncLocal()
        settle(now())
    }

    // MARK: the loop

    /// One turn of the loop (every `tickMs`; tests call it with their own clock).
    func tick() {
        guard !stopped else { return }
        let at = now()
        ducker.tick(nowMs: at)
        if !arrived, port.isReady() { arrived = true }
        watchBuffering(at)
        reportArrival()
        openIfHost()
        startWhenAllCame()
        syncLocal()
        keepInStep(at)
        settle(at)
    }

    /// The host's opening place (paused), once its own picture is ready: those who come in arrive where the
    /// host is and wait for the others. A joiner never puts one: it takes the server's snapshot and goes to it.
    private func openIfHost() {
        guard !opened, shared.seq == 0, hostId == me.id, port.isReady() else { return }
        opened = true
        publish(position: port.position(), playing: false)
    }

    /// Everyone asked has come and shown a picture (theirs is the `wait` that ends): the host, whose opening place it
    /// is, starts the film from where its own picture is.
    private func startWhenAllCame() {
        guard !played, shared.by == me.id, hostId == me.id else { return }
        if !holders().isEmpty {
            wasGathering = true
            return
        }
        if wasGathering, arrived {
            wasGathering = false
            publish(position: port.position(), playing: true)
        }
    }

    /// A film not started yet is waited for: once in the room a device says it is loading (`wait`) or, with its first
    /// frame already, that it is ready, so the host does not start the film before this device has a picture. A film
    /// under way is not: coming in late is followed (the picture, then the room's place), not announced.
    private func reportArrival() {
        guard opening, roomOn, !stopped else { return }
        let now: Arrival = arrived ? .ready : .loading
        guard reported != now else { return }
        if send(.wait(by: me.id, waiting: !arrived)) { reported = now }
    }

    /// This device's own stall, after its first picture: told to the others after a second (when the room can take
    /// it); when it ends, the place is put again before «ready». The first load is not a stall, and a wait that went
    /// nowhere is not counted as told.
    private func watchBuffering(_ at: Int64) {
        guard arrived else { return }
        if port.isReady(), port.isBuffering() {
            if bufferingSince == 0 {
                bufferingSince = at
            } else if !sentWait, at - bufferingSince >= Int64(TogetherSync.bufferWaitSec * 1000) {
                if send(.wait(by: me.id, waiting: true)) { sentWait = true }
            }
        } else if bufferingSince != 0 {
            // loading again (a seek that restarts the stream): the others keep waiting until it is ready
            if sentWait, !port.isReady() { return }
            bufferingSince = 0
            if sentWait {
                sentWait = false
                // the place first, then «ready»: the others take the new place while still held, and go on from it
                publish(position: port.position(), playing: shared.playing)
                owedReady = true
            }
        }
        if owedReady, send(.wait(by: me.id, waiting: false)) { owedReady = false }
    }

    /// Sends a message to the room; false when the room is not there to take it.
    @discardableResult
    private func send(_ message: TogetherMessage) -> Bool {
        room?.send(message) ?? false
    }

    /// Without the room, or with an action the server has not taken, the server's place is asked for every few seconds.
    private func keepInStep(_ at: Int64) {
        let out = view.link == .lost || view.link == .reconnecting
        guard out || pending != nil, at - lastSyncAt >= Self.pollMs else { return }
        lastSyncAt = at
        track { await self.resync() }
    }

    /// Time-driven parts of the view: the wait's button, the speakers' glow, the caption, reactions and the notice.
    private func settle(_ at: Int64) {
        let holders = holders()
        if !holders.isEmpty, holdSince == 0 { holdSince = at }
        if holders.isEmpty { holdSince = 0 }
        let reactions = view.reactions.filter { (reactionUntil[$0.id] ?? 0) > at }
        for key in Array(reactionUntil.keys) where !reactions.contains(where: { $0.id == key }) { reactionUntil[key] = nil }
        let caption = at < captionUntil ? view.caption : nil
        let notice = at < noticeUntil ? view.notice : nil
        let speaking = speakingIds(at)
        let waiting = waitingView(at, holders: holders)
        if reactions != view.reactions || caption != view.caption || notice != view.notice || speaking != view.speaking || waiting != view.waiting {
            patch {
                $0.reactions = reactions
                $0.caption = caption
                $0.notice = notice
                $0.speaking = speaking
                $0.waiting = waiting
            }
        }
    }

    private func waitingView(_ at: Int64, holders: [(id: Int64, name: String)]) -> TogetherWaiting? {
        guard !holders.isEmpty else { return nil }
        let rows = members.filter { $0.id != me.id && $0.status != TogetherStatus.left && $0.status != TogetherStatus.declined }.map { m in
            let state: TogetherWaitCard.State = holders.contains { $0.id == m.id }
                ? (waiters[m.id] != nil ? .buffering : .expected)
                : (m.status == TogetherStatus.invited ? .expected : .ready)
            return TogetherWaitCard.Row(member: m, state: state)
        }
        return TogetherWaiting(names: holders.map(\.name), rows: rows,
                               canStartWithout: holdSince != 0 && at - holdSince >= TogetherSync.startWithoutMs)
    }

    // MARK: voices

    func onLevels(own: Double, others: [String: Double]) {
        guard !stopped else { return }
        let at = now()
        var loudest = 0.0
        for (identity, level) in others {
            loudest = max(loudest, level)
            if level >= Ducker.levelThreshold { speakUntil[identity] = at + Self.speakHoldMs }
        }
        if own >= Ducker.levelThreshold, view.micOn { speakUntil[Self.selfVoice] = at + Self.speakHoldMs }
        ducker.remoteLevel(loudest, nowMs: at)
        ducker.selfLevel(view.micOn ? own : 0, nowMs: at)
        settle(at)
    }

    private func speakingIds(_ at: Int64) -> Set<Int64> {
        var out = Set<Int64>()
        for (identity, until) in speakUntil {
            if until <= at {
                speakUntil[identity] = nil
            } else if identity == Self.selfVoice {
                out.insert(me.id)
            } else if let id = memberId(identity: identity) {
                out.insert(id)
            }
        }
        return out
    }

    /// The microphone: asked for after the room is joined, so the data channel never waits for the permission.
    /// `tapped`: the viewer's own tap on it (only that explains a refusal; the first, automatic try stays quiet
    /// and leaves the microphone crossed, and a later room join does not ask again).
    private func startMic(tapped: Bool = false) async {
        guard !stopped, let room else { return }
        guard await audio.requestMicrophone() else {
            // not allowed: crossed in red; the automatic try is not tried again, a tap tries (and explains)
            micWanted = false
            patch {
                $0.micOn = false
                $0.micDenied = true
                if tapped { $0.micHint += 1 }
            }
            return
        }
        guard !stopped else { return }
        // the voice session first (the film may stop with the category change: that is not the viewer's pause)
        if !voiceEntered {
            port.audioSessionChanging()
            audio.enterVoice()
            voiceEntered = true
        }
        let on = await room.setMic(true)
        guard !stopped else { return }
        patch {
            $0.micOn = on
            $0.micDenied = false
        }
        // allowed, and still not on (the room would not take it): a line of its own, never the Settings alert
        if !on, tapped { say(notice: L10n.togetherMicFailed) }
    }

    /// Turns the microphone on or off; a tap on the crossed one explains (`micHint`) and the film goes on. Without
    /// the voice room the tap says so, and the microphone comes on with the room (`joinRoom`).
    func toggleMic() async {
        guard !stopped else { return }
        guard roomOn, let room else {
            micWanted = true
            say(notice: L10n.togetherMicWhenConnected)
            return
        }
        if view.micOn {
            micWanted = false
            _ = await room.setMic(false)
            patch { $0.micOn = false }
        } else {
            micWanted = true
            await startMic(tapped: true)
        }
    }

    // MARK: reactions and captions

    func react(_ emoji: String) {
        guard !stopped, TogetherProtocol.reactions.contains(emoji) else { return }
        room?.send(.react(emoji, by: me.id))
        showReaction(emoji, name: me.name)
    }

    private func showReaction(_ emoji: String, name: String) {
        let key = freshKey()
        reactionUntil[key] = now() + TogetherProtocol.reactionMs
        let reaction = TogetherFloatingReaction(id: key, emoji: emoji, name: name)
        patch { $0.reactions.append(reaction) }
    }

    /// Says what another profile did: a pause, a start, a seek, another title.
    private func say(_ prev: TogetherState, _ s: TogetherState) {
        guard let name = nameOf(s.by) else { return }
        let kind: TogetherCaption.Kind
        if s.itemId > 0, prev.itemId > 0, s.itemId != prev.itemId {
            kind = .next
        } else if s.playing != prev.playing {
            kind = s.playing ? .play : .pause
        } else if abs(TogetherSync.expectedPosition(s, nowServerMs: s.atMs) - TogetherSync.expectedPosition(prev, nowServerMs: s.atMs)) > 2 {
            kind = .seek
        } else {
            return
        }
        captionUntil = now() + Self.captionMs
        let caption = TogetherCaption(id: freshKey(), kind: kind, name: name, memberId: s.by)
        patch { $0.caption = caption }
    }

    private func freshKey() -> Int {
        defer { nextKey += 1 }
        return nextKey
    }

    private func patch(_ change: (inout TogetherView) -> Void) {
        var next = view
        next.members = members
        change(&next)
        if next != view { view = next }
    }
}
