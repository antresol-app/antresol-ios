import Foundation
import Testing
import VaultCore
@testable import VaultUI

// The session logic of «Смотреть вместе» (`TogetherController`) with a scripted player, server, room and clock.
// Each test is one of the rules the web review found: a load is not a stall, a joiner never puts its own start,
// the room is joined before the microphone, a lost room is joined again while the snapshot keeps the film in step,
// the server's word wins at an equal number, a refused next episode stops at the end, who is who is by identity.

@MainActor
final class FakePort: TogetherPlayerPort {
    var itemId: Int64 = 7
    var pos = 100.0
    var paused = false
    var ready = true
    var buffering = false
    var blocked = false
    var playCalls = 0
    var pauseCalls = 0
    var seeks: [Double] = []
    var currentRate = 1.0
    var rates: [Double] = []
    var gains: [Double] = []
    var went: [Int64] = []
    var sessionChanges = 0
    var keepPlayingCalls = 0
    /// Where a seek lands relative to its target (a keyframe before it: negative).
    var seekLands = 0.0

    var length = 0.0
    func position() -> Double { pos }
    func duration() -> Double { length }
    func isPaused() -> Bool { paused }
    func isReady() -> Bool { ready }
    func isBuffering() -> Bool { buffering }
    func isBlocked() -> Bool { blocked }
    func play() {
        paused = false
        playCalls += 1
    }
    func pause() {
        paused = true
        pauseCalls += 1
    }
    func seek(to seconds: Double) {
        seeks.append(seconds)
        pos = seconds + seekLands
    }
    func rate() -> Double { currentRate }
    func setRate(_ rate: Double) {
        currentRate = rate
        rates.append(rate)
    }
    func setGain(_ gain: Double) { gains.append(gain) }
    func goToItem(_ itemId: Int64) { went.append(itemId) }
    func audioSessionChanging() { sessionChanges += 1 }
    func keepPlaying() { keepPlayingCalls += 1 }
}

/// What happened, in order, from the room's tasks and the logic's alike.
final class Journal: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String] = []
    func add(_ line: String) { lock.withLock { entries.append(line) } }
    var lines: [String] { lock.withLock { entries } }
}

@MainActor
final class FakeTogetherService: TogetherService {
    var puts: [TogetherState] = []
    var putResult: (TogetherState) throws -> TogetherStateResult = { .accepted($0) }
    var view: TogetherSessionView
    var sessionCalls = 0
    var sessionError: Error?
    var joins = 0
    var joinResult: TogetherJoin
    var left = false
    var clockOffset: Int64 = 0
    var now: () -> Int64 = { 0 }

    init(view: TogetherSessionView, join: TogetherJoin) {
        self.view = view
        joinResult = join
    }

    func putState(sessionId: Int64, state: TogetherState) async throws -> TogetherStateResult {
        puts.append(state)
        return try putResult(state)
    }

    func session(id: Int64) async throws -> TogetherSessionView {
        sessionCalls += 1
        if let sessionError { throw sessionError }
        return view
    }

    func clockSample() async throws -> ClockSample {
        let t = now()
        return ClockSample(sentMs: t, serverMs: t + clockOffset, recvMs: t)
    }

    func join(id: Int64) async throws -> TogetherJoin {
        joins += 1
        return joinResult
    }

    func leave(id: Int64) async throws { left = true }

    var diags: [(Int64, TogetherVoiceDiag)] = []
    func diag(id: Int64, _ diag: TogetherVoiceDiag) async { diags.append((id, diag)) }
}

final class FakeRoom: TogetherRoomHandle, @unchecked Sendable {
    private let lock = NSLock()
    private var messages: [TogetherMessage] = []
    private var micCalls: [Bool] = []
    private var gainCalls: [Double] = []
    private var closed = false
    /// Where «disconnect» is written when the room lets go.
    var journal: Journal?
    var micAnswer = true
    /// The room takes messages (false: it is not connected, they are dropped).
    var takes = true

    var sent: [TogetherMessage] { lock.withLock { messages } }
    var mics: [Bool] { lock.withLock { micCalls } }
    /// The voices' gains the session set, in order.
    var voiceGains: [Double] { lock.withLock { gainCalls } }
    var disconnected: Bool { lock.withLock { closed } }

    func send(_ message: TogetherMessage) -> Bool {
        lock.withLock {
            guard takes else { return false }
            messages.append(message)
            return true
        }
    }
    func setMic(_ on: Bool) async -> Bool {
        lock.withLock { micCalls.append(on) }
        return micAnswer
    }
    func setVoiceGain(_ gain: Double) { lock.withLock { gainCalls.append(gain) } }
    func disconnect() async {
        lock.withLock { closed = true }
        journal?.add("disconnect")
    }
}

@MainActor
final class Rig {
    static let me: Int64 = 2
    let port = FakePort()
    let service: FakeTogetherService
    let room = FakeRoom()
    var now: Int64 = 1_000_000
    var handlers: TogetherRoomHandlers?
    /// "connect", "ask", "voice", "disconnect", "leave voice" … in call order.
    let journal = Journal()
    var log: [String] { journal.lines }
    var failConnects = 0
    var micGranted = true
    var controller: TogetherController!
    /// The balance's own defaults, so a test never touches the app's.
    let defaultsName = "together-rig-\(UUID().uuidString)"
    var defaults: UserDefaults { UserDefaults(suiteName: defaultsName)! }

    static func members(me: Int64 = Rig.me, invited: Set<Int64> = []) -> [TogetherMember] {
        [(1, "Mom"), (2, "Sasha"), (3, "Dad"), (4, "Sasha")].map { id, name in
            TogetherMember(id: Int64(id), name: name, avatar: "grad-\(id)", status: invited.contains(Int64(id)) ? "invited" : "joined")
        }
    }

    /// The state `ago` ms old, playing from `position`.
    func state(position: Double = 100, playing: Bool = true, ago: Int64 = 0, seq: Int64 = 3, by: Int64 = 1, item: Int64 = 7) -> TogetherState {
        TogetherState(itemId: item, position: position, rate: 1, playing: playing, atMs: now - ago, by: by, seq: seq)
    }

    init(me: Int64 = Rig.me, host: Int64 = 1, state: TogetherState? = nil, invited: Set<Int64> = [], autoTick: Bool = false) {
        let clockNow = 1_000_000 as Int64
        let first = state ?? TogetherState(itemId: 7, position: 100, rate: 1, playing: true, atMs: clockNow, by: host, seq: 3)
        let view = TogetherSessionView(id: 5, item: TogetherItem(id: 7, title: "Film"), host: TogetherProfile(id: host, name: "Host"),
                                       members: Self.members(invited: invited), state: first, serverMs: clockNow)
        let join = TogetherJoin(session: view, rtc: TogetherRtc(url: "https://s/api/together/rtc", token: "t"))
        service = FakeTogetherService(view: view, join: join)
        let profile = TogetherProfile(id: me, name: me == 1 ? "Mom" : "Sasha", avatar: "grad-\(me)")
        // weakly: the audio session is handed back by a task that may run after a test has ended
        let audio = TogetherAudio(
            requestMicrophone: { [weak self] in
                self?.journal.add("ask")
                return self?.micGranted ?? false
            },
            enterVoice: { [weak self] in self?.journal.add("voice") },
            leaveVoice: { [weak self] plays in self?.journal.add("leave voice \(plays)") })
        room.journal = journal
        service.now = { [unowned self] in self.now }
        controller = TogetherController(
            join: join, me: profile, port: port,
            connector: { [unowned self] _, _, handlers, mic in try await self.connect(handlers, mic: mic) },
            service: service, audio: audio, joinedAt: clockNow,
            now: { [unowned self] in self.now },
            // the waits between two tries of the room are real but short; the rest only yields
            sleep: { ms in
                if ms >= 1_000 { try? await Task.sleep(for: .milliseconds(5)) } else { await Task.yield() }
            },
            autoTick: autoTick, defaults: UserDefaults(suiteName: defaultsName)!)
    }

    deinit { UserDefaults(suiteName: defaultsName)?.removePersistentDomain(forName: defaultsName) }

    func connect(_ handlers: TogetherRoomHandlers, mic: Bool) async throws -> TogetherRoomConnection {
        journal.add("connect \(mic)")
        if failConnects > 0 {
            failConnects -= 1
            throw APIError.offline
        }
        self.handlers = handlers
        return TogetherRoomConnection(handle: room, micOn: false)
    }

    func start() async {
        controller.start(rtc: TogetherRtc(url: "https://s/api/together/rtc", token: "t"))
        await controller.settle()
    }

    /// Advances the clock by `ms` and runs the loop once.
    func step(_ ms: Int64) {
        now += ms
        controller.tick()
    }

    /// Where the shared place is now, for a player that is exactly in step.
    var expected: Double { TogetherSync.expectedPosition(controller.shared, nowServerMs: now) }

    var waits: [Bool] {
        room.sent.compactMap {
            if case .wait(_, let waiting) = $0 { waiting } else { nil }
        }
    }

    var states: [TogetherState] {
        room.sent.compactMap {
            if case .state(let s, _) = $0 { s } else { nil }
        }
    }

    /// The `state` messages as sent, with their `server` mark.
    var stateMessages: [(state: TogetherState, server: Bool)] {
        room.sent.compactMap {
            if case .state(let s, let server) = $0 { (s, server) } else { nil }
        }
    }

    func message(_ m: TogetherMessage, from identity: String, name: String = "") {
        controller.onMessage(m, from: TogetherRoomPerson(identity: identity, name: name))
    }
}

@MainActor
@Suite struct TogetherControllerTests {
    // MARK: a load is not a stall

    @Test func theFirstLoadIsNotBuffering() async {
        let r = Rig()
        r.port.ready = false
        r.port.buffering = true
        await r.start()
        for _ in 0..<80 { r.step(100) }
        #expect(r.waits.isEmpty, "nobody is told to wait for a title that is still loading")
        #expect(r.service.puts.isEmpty)
        #expect(r.port.seeks.isEmpty)
        r.controller.stop()
    }

    @Test func aStallAfterTheFirstFrameIsToldAndEndsWithItsOwnPlaceFirst() async throws {
        let r = Rig()
        await r.start()
        r.port.pos = r.expected
        r.step(100)
        r.port.buffering = true
        for _ in 0..<5 { r.step(100) }
        #expect(r.waits.isEmpty, "a stall under a second is not told")
        for _ in 0..<8 { r.step(100) }
        #expect(r.waits == [true])
        r.port.buffering = false
        r.port.pos = r.expected - 0.3
        r.step(100)
        await r.controller.settle()
        #expect(r.waits == [true, false])
        // its own place goes out before «ready», so the others do not seek over the time the wait took
        let sent = r.room.sent
        let waitOff = try #require(sent.lastIndex { if case .wait(_, false) = $0 { true } else { false } })
        let place = try #require(sent.lastIndex { if case .state = $0 { true } else { false } })
        #expect(place < waitOff)
        #expect(r.service.puts.count == 1 && r.service.puts[0].by == Rig.me)
        r.controller.stop()
    }

    // MARK: a joiner follows, the host opens

    @Test func aJoinerFollowsTheSnapshotAndNeverPutsItsOwnStart() async {
        let r = Rig(state: nil)
        r.port.pos = 100
        // the session has run for 5 s since the snapshot's moment
        r.service.view.state.atMs = r.now - 5_000
        await r.start()
        r.step(100)
        #expect(r.service.puts.isEmpty, "a joiner puts nothing")
        #expect(r.states.isEmpty)
        #expect(r.port.seeks.count == 1 && abs(r.port.seeks[0] - 105.1) < 0.5, "it goes to the expected place: \(r.port.seeks)")
        r.controller.stop()
    }

    @Test func theStartPositionOfAJoinerIsTheExpectedPlace() {
        let state = TogetherState(itemId: 7, position: 40, rate: 1, playing: true, atMs: 1_000_000, by: 1, seq: 4)
        let session = TogetherSessionView(id: 5, state: state, serverMs: 1_000_000)
        let join = TogetherJoin(session: session, rtc: TogetherRtc(url: "u", token: "t"))
        #expect(TogetherController.startPosition(of: join, receivedAt: 5_000, now: 8_000) == 43)
        let paused = TogetherState(itemId: 7, position: 40, rate: 1, playing: false, atMs: 1_000_000, by: 1, seq: 4)
        let held = TogetherJoin(session: TogetherSessionView(id: 5, state: paused, serverMs: 1_000_000), rtc: TogetherRtc(url: "u", token: "t"))
        #expect(TogetherController.startPosition(of: held, receivedAt: 5_000, now: 8_000) == 40)
    }

    @Test func theHostPutsTheOpeningPlacePausedOncePlayable() async {
        let r = Rig(me: 1, host: 1, state: TogetherState(itemId: 7, position: 0, rate: 1, playing: false, atMs: 1_000_000, by: 1, seq: 0))
        r.port.pos = 12
        r.port.ready = false
        await r.start()
        r.step(100)
        #expect(r.service.puts.isEmpty, "not before its own picture is up")
        r.port.ready = true
        r.step(100)
        await r.controller.settle()
        #expect(r.service.puts.count == 1)
        let put = r.service.puts[0]
        #expect(!put.playing && put.position == 12 && put.seq == 1 && put.by == 1)
        r.controller.stop()
    }

    @Test func theHostStartsTheFilmWhenEveryoneAskedHasComeAndShownAPicture() async {
        let r = Rig(me: 1, host: 1, state: TogetherState(itemId: 7, position: 0, rate: 1, playing: false, atMs: 1_000_000, by: 1, seq: 0),
                    invited: [2, 3])
        r.port.pos = 12
        await r.start()
        r.step(100)
        await r.controller.settle()
        // held for the ones asked (and for the one of the session that has not said it has a picture)
        #expect(r.service.puts.count == 1 && !r.service.puts[0].playing)
        #expect(r.controller.view.waiting?.names.count == 3)
        // all have come: joined on the server is not yet a picture
        r.service.view.members = Rig.members()
        r.controller.refresh()
        await r.controller.settle()
        r.step(100)
        await r.controller.settle()
        #expect(r.service.puts.count == 1, "no start until the pictures are there")
        #expect(r.controller.view.waiting?.names.count == 3)
        r.message(.wait(by: 2, waiting: true), from: "u2", name: "Sasha")
        r.message(.wait(by: 2, waiting: false), from: "u2", name: "Sasha")
        r.message(.wait(by: 3, waiting: false), from: "u3", name: "Dad")
        r.step(100)
        #expect(r.controller.view.waiting?.names == ["Sasha"], "one more has not said so: \(String(describing: r.controller.view.waiting))")
        r.message(.wait(by: 4, waiting: false), from: "u4", name: "Sasha")
        r.step(100)
        await r.controller.settle()
        #expect(r.service.puts.last?.playing == true && r.service.puts.last?.position == 12)
        #expect(r.controller.view.waiting == nil)
        r.controller.stop()
    }

    @Test func aDeviceInAFilmNotStartedSaysWhenItHasAPictureAndAnswersAHello() async {
        let r = Rig(me: 3, host: 1, state: TogetherState(itemId: 7, position: 12, rate: 1, playing: false, atMs: 1_000_000, by: 1, seq: 1))
        r.port.ready = false
        await r.start()
        r.step(100)
        #expect(r.waits == [true], "in the room, with no picture yet")
        r.step(100)
        #expect(r.waits == [true], "it is said once")
        r.port.ready = true
        r.step(100)
        #expect(r.waits == [true, false])
        // a newcomer asks: it hears it again, with the place
        r.message(.hello, from: "u9")
        #expect(r.waits == [true, false, false])
        #expect(r.service.puts.isEmpty, "a newcomer never puts a place of its own")
        r.controller.stop()
    }

    @Test func aFilmUnderWayIsNotAnnounced() async {
        let r = Rig(me: 3)
        r.port.ready = false
        await r.start()
        r.step(100)
        r.port.ready = true
        r.step(100)
        r.message(.hello, from: "u9")
        #expect(r.waits.isEmpty, "coming in late is followed, not told")
        r.controller.stop()
    }

    // MARK: the room, then the microphone

    @Test func theRoomIsJoinedBeforeTheMicrophoneIsAsked() async {
        let r = Rig()
        await r.start()
        #expect(r.log == ["connect false", "ask", "voice"])
        #expect(r.room.mics == [true])
        #expect(r.port.sessionChanges == 1)
        #expect(r.controller.view.link == .connected)
        r.controller.stop()
        await r.controller.settle()
        #expect(r.log.last == "leave voice true")
    }

    /// The audio session leaves the voice category only once the room has let go of the microphone (a category
    /// change under a running input is an engine error and a route change), and the film is put right if it stopped.
    @Test func leavingLetsTheRoomGoBeforeTheAudioSessionChangesAndTheFilmPlaysOn() async {
        let r = Rig()
        await r.start()
        let changes = r.port.sessionChanges
        r.controller.stop(videoPlays: true)
        // nothing waits for the network: the loop and the film's gain are done at once
        #expect(r.controller.stopped && r.port.gains.last == 1)
        await r.controller.settle()
        #expect(r.log == ["connect false", "ask", "voice", "disconnect", "leave voice true"])
        #expect(r.port.sessionChanges == changes + 1, "the change is shielded from the player's own system-pause rule")
        #expect(r.port.keepPlayingCalls == 1)
        #expect(r.port.pauseCalls == 0)
    }

    @Test func aClosedPlayerIsNotPutBackOnAudioWhenTheSessionLeaves() async {
        let r = Rig()
        await r.start()
        r.controller.stop(videoPlays: false)
        await r.controller.settle()
        #expect(r.log.last == "leave voice false" && r.port.keepPlayingCalls == 0)
    }

    /// A refusal on the first, automatic try is quiet (the microphone stays crossed in red), is not tried again by a
    /// later join of the room, and explains itself only when the viewer taps the crossed microphone.
    @Test func aRefusedMicrophoneLeavesTheFilmGoingAndSaysWhyOnlyOnATap() async {
        let r = Rig()
        r.micGranted = false
        await r.start()
        #expect(r.controller.view.micDenied && !r.controller.view.micOn)
        #expect(r.controller.view.micHint == 0, "no alert over the film that nobody asked for")
        #expect(!r.log.contains("voice"), "the audio session stays the film's")
        #expect(r.controller.view.link == .connected)
        #expect(r.port.pauseCalls == 0)
        // the room is lost and joined again: the permission is not asked for again
        r.controller.onLink(.disconnected)
        await eventually { r.service.joins >= 1 }
        await r.controller.settle()
        await eventually { r.controller.view.link == .connected }
        await r.controller.settle()
        #expect(r.log.filter { $0 == "ask" }.count == 1 && r.controller.view.micHint == 0)
        // a tap on the crossed microphone asks again, and explains
        await r.controller.toggleMic()
        #expect(r.controller.view.micHint == 1 && r.log.filter { $0 == "ask" }.count == 2)
        await r.controller.toggleMic()
        #expect(r.controller.view.micHint == 2)
        r.controller.stop()
    }

    /// Allowed, and the room would not take it: a line of its own, not the Settings explanation.
    @Test func aMicrophoneThatIsAllowedButWillNotStartDoesNotSendThePersonToSettings() async {
        let r = Rig()
        r.room.micAnswer = false
        await r.start()
        #expect(!r.controller.view.micOn && !r.controller.view.micDenied && r.controller.view.micHint == 0)
        #expect(r.controller.view.notice == nil, "the automatic try is quiet")
        await r.controller.toggleMic()
        #expect(r.controller.view.micHint == 0 && !r.controller.view.micDenied)
        #expect(r.controller.view.notice?.text == L10n.togetherMicFailed)
        r.controller.stop()
    }

    /// A tap on the microphone while the room is not there says why nothing happens, and the microphone comes on
    /// by itself once the room is joined (owner 18.12: the tap did nothing at all).
    @Test func aMicrophoneTappedWithoutTheRoomSaysSoAndComesOnWithIt() async {
        let r = Rig()
        r.failConnects = .max / 2
        await r.start()
        #expect(r.controller.view.link == .lost)
        await r.controller.toggleMic()
        #expect(r.controller.view.notice?.text == L10n.togetherMicWhenConnected)
        #expect(!r.log.contains("ask"), "nothing is asked of a room that is not there")
        r.failConnects = 0
        await eventually { r.controller.view.micOn }
        #expect(r.controller.view.link == .connected && r.controller.view.micOn)
        r.controller.stop()
    }

    // MARK: a lost room

    @Test func aLostRoomIsJoinedAgainAndTheSnapshotIsPolled() async {
        let r = Rig()
        r.failConnects = .max / 2
        await r.start()
        #expect(r.controller.view.link == .lost && r.controller.view.offline)
        let before = r.service.sessionCalls
        for _ in 0..<3 {
            r.step(5_000)
            await r.controller.settle()
        }
        #expect(r.service.sessionCalls >= before + 3, "the snapshot every 5 s: \(r.service.sessionCalls - before)")
        // it keeps trying, with no end to it
        await eventually { r.service.joins >= 3 }
        #expect(r.service.joins >= 3)
        r.failConnects = 0
        await eventually { r.controller.view.link == .connected }
        #expect(r.controller.view.link == .connected)
        r.controller.stop()
    }

    @Test func theNetworkComingBackAsksTheServerAgain() async {
        let r = Rig()
        await r.start()
        let before = r.service.sessionCalls
        r.handlers?.onLink(.reconnecting)
        for _ in 0..<20 { await Task.yield() }
        #expect(r.controller.view.link == .reconnecting)
        r.handlers?.onLink(.connected)
        for _ in 0..<20 { await Task.yield() }
        await r.controller.settle()
        #expect(r.controller.view.link == .connected)
        #expect(r.service.sessionCalls == before + 1)
        r.controller.stop()
    }

    // MARK: who wins

    @Test func theServerWinsAtAnEqualNumber() async {
        let r = Rig()
        await r.start()
        #expect(r.controller.shared.seq == 3)
        // another client's message at the same number does not replace what is held
        r.message(.state(r.state(position: 900, seq: 3, by: 3)), from: "u3")
        #expect(r.controller.shared.position == 100)
        // the same one marked as the server's own does (the loser of a tie passes it on)
        r.message(.state(r.state(position: 700, seq: 3, by: 3), server: true), from: "u3")
        #expect(r.controller.shared.position == 700)
        // below the number held: ignored, marked or not
        r.message(.state(r.state(position: 10, seq: 2, by: 3), server: true), from: "u3")
        #expect(r.controller.shared.position == 700)
        // the server's snapshot at the same number does
        r.service.view.state = r.state(position: 500, seq: 3, by: 3)
        await r.controller.resync()
        #expect(r.controller.shared.position == 500)
        r.controller.stop()
    }

    @Test func aLoserOfTheRaceBroadcastsTheServersStateMarkedAsTheServers() async {
        let r = Rig()
        await r.start()
        let server = r.state(position: 300, playing: false, seq: 4, by: 3)
        r.service.putResult = { _ in .stale(server) }
        r.controller.transport(.pause)
        await r.controller.settle()
        #expect(r.controller.shared == server)
        // its own state first, as told; then the server's, marked, so the one that took the loser's ends on it too
        #expect(r.stateMessages.count == 2)
        #expect(r.stateMessages.last?.state == server && r.stateMessages.last?.server == true)
        #expect(r.stateMessages.first?.server == false)
        r.step(100)
        #expect(r.port.paused, "and it follows it")
        r.controller.stop()
    }

    @Test func aTieThisDeviceLostAtTheSameNumberEndsOnTheServersState() async {
        let r = Rig()
        await r.start()
        // a peer's put of the number this device is about to use reaches the room first: ignored while unmarked
        let theirs = r.state(position: 300, playing: false, seq: 4, by: 3)
        r.service.putResult = { _ in .stale(theirs) }
        r.controller.transport(.seek(700))
        r.message(.state(theirs), from: "u3")
        await r.controller.settle()
        #expect(r.controller.shared == theirs && r.controller.pending == nil)
        r.controller.stop()
    }

    @Test func anActionOfflineDoesNotMoveTheConfirmedNumberUntilThePutLands() async {
        let r = Rig()
        await r.start()
        r.service.putResult = { _ in throw APIError.offline }
        r.controller.transport(.pause)
        await r.controller.settle()
        #expect(r.controller.seq == 3 && r.controller.outSeq == 3, "no number used up")
        #expect(r.controller.pending?.seq == 4 && r.controller.shared.seq == 4)
        r.service.putResult = { .accepted($0) }
        r.step(6_000)
        await r.controller.settle()
        #expect(r.controller.seq == 4 && r.controller.pending == nil)
        #expect(r.service.puts.last?.seq == 4, "the same number is put again, not a higher one")
        r.controller.stop()
    }

    @Test func anActionTheServerNeverSawGivesWayToALaterHigherOne() async {
        let r = Rig()
        await r.start()
        r.service.putResult = { _ in throw APIError.offline }
        r.controller.transport(.pause)
        await r.controller.settle()
        let puts = r.service.puts.count
        // somebody acted later while this device was out of reach
        r.now += 2_000
        r.service.view.state = r.state(position: 500, playing: true, seq: 5, by: 3)
        r.service.putResult = { .accepted($0) }
        r.step(6_000)
        await r.controller.settle()
        #expect(r.controller.shared.position == 500 && r.controller.shared.playing)
        #expect(r.controller.pending == nil && r.controller.seq == 5)
        #expect(r.service.puts.count == puts, "the kept pause is dropped, not put")
        r.controller.stop()
    }

    @Test func anActionTheServerNeverSawIsPutAgainAboveWhatHappenedMeanwhile() async {
        let r = Rig()
        await r.start()
        r.service.putResult = { _ in throw APIError.offline }
        r.controller.transport(.pause)
        await r.controller.settle()
        // a higher number, but an older place than the kept action: the action stands, above it
        r.service.view.state = r.state(position: 300, playing: true, ago: 5_000, seq: 5, by: 3)
        r.service.putResult = { .accepted($0) }
        r.step(6_000)
        await r.controller.settle()
        #expect(r.service.puts.last?.seq == 6 && r.service.puts.last?.playing == false)
        #expect(r.controller.seq == 6 && r.controller.pending == nil)
        r.controller.stop()
    }

    @Test func aRefusalIsNotPutAgainForEver() async {
        let r = Rig()
        await r.start()
        r.service.putResult = { _ in throw APIError.forbidden("Нет доступа", remotePasswordless: false) }
        r.controller.transport(.pause)
        await r.controller.settle()
        #expect(r.controller.pending == nil, "a 403 does not get better by trying again")
        let puts = r.service.puts.count
        for _ in 0..<80 { r.step(100) }
        await r.controller.settle()
        #expect(r.service.puts.count == puts)
        r.controller.stop()
    }

    @Test func theNumberIsACounterNeverATime() async {
        let r = Rig()
        await r.start()
        r.controller.transport(.pause)
        r.controller.transport(.play)
        await r.controller.settle()
        let numbers = r.service.puts.map(\.seq)
        #expect(numbers == [4, 5], "\(numbers)")
        r.controller.stop()
    }

    // MARK: the next episode

    @Test func aRefusedNextEpisodeStopsAtTheEndWithOneLineAndNoReplay() async {
        let r = Rig()
        await r.start()
        let reason = "Серия 16+ недоступна: Саша"
        r.service.putResult = { s in
            if s.itemId == 8 { throw APIError.forbidden(reason, remotePasswordless: false) }
            return .accepted(s)
        }
        r.port.pos = 3_600
        let answer = await r.controller.announceItem(8)
        await r.controller.settle()
        #expect(answer == .refused(reason))
        #expect(r.controller.view.notice?.text == reason)
        // nobody was sent to the title; the room's place is put paused at the end, so no screen plays or seeks over it
        #expect(r.states.count == 1 && r.states[0].itemId == 7 && !r.states[0].playing && r.states[0].position == 3_600)
        #expect(r.service.puts.last?.playing == false)
        r.port.paused = true
        let plays = r.port.playCalls
        for _ in 0..<30 { r.step(100) }
        #expect(r.port.playCalls == plays && r.port.seeks.isEmpty, "no replay loop")
        // the line goes by itself
        r.step(6_000)
        #expect(r.controller.view.notice == nil)
        r.controller.stop()
    }

    @Test func aMovedOnAnswerFromTheServerIsAdoptedAndRetried() async {
        let r = Rig()
        await r.start()
        var tries = 0
        r.service.putResult = { s in
            tries += 1
            // somebody put the same episode a moment earlier: its state is the server's
            if tries == 1 { return .stale(TogetherState(itemId: 8, position: 0, rate: 1, playing: true, atMs: s.atMs, by: 3, seq: 4)) }
            return .accepted(s)
        }
        #expect(await r.controller.announceItem(8) == .go)
        #expect(tries == 1, "it already goes there: nothing more to put")
        #expect(r.controller.shared.itemId == 8)
        r.controller.stop()
    }

    @Test func aTitleThatMovedOnIsFollowed() async {
        let r = Rig()
        await r.start()
        r.message(.state(r.state(position: 0, seq: 4, by: 3, item: 8)), from: "u3")
        #expect(r.port.went == [8])
        #expect(r.port.seeks.isEmpty, "the new title is loaded, then followed")
        r.controller.stop()
    }

    /// A joiner whose player is still opening its first title (no item yet) is not sent to load it a second time
    /// (a second load races the first and starts from 0): the load already on its way ends at the session's title,
    /// and a player that has a title other than the session's is then sent there, once, and asked again if it did not take.
    @Test func aPlayerStillOpeningItsTitleIsNotSentToLoadItAgain() async {
        let r = Rig()
        r.port.itemId = 0
        await r.start()
        r.message(.state(r.state(position: 0, seq: 4, by: 3, item: 8)), from: "u3")
        r.step(100)
        #expect(r.port.went.isEmpty, "nothing is loaded twice while the first load is on its way")
        #expect(r.controller.shared.itemId == 8)
        // it opened a title that is not the session's
        r.port.itemId = 7
        r.step(100)
        #expect(r.port.went == [8])
        r.step(100)
        #expect(r.port.went == [8], "once, not every tick")
        r.step(3_000)
        #expect(r.port.went == [8, 8], "asked again when it did not take")
        r.port.itemId = 8
        r.step(3_000)
        #expect(r.port.went == [8, 8])
        r.controller.stop()
    }

    // MARK: a seek lands where it can

    /// A paused room whose picture lands 0.4 s off the place asked for (the nearest keyframe is as close as it
    /// gets) is left there: no seek every three seconds for ever, each of which buffers.
    @Test func aPausedPictureThatLandedAsNearAsItCanIsNotSoughtAgainForEver() async {
        let r = Rig(state: TogetherState(itemId: 7, position: 100, rate: 1, playing: false, atMs: 1_000_000, by: 1, seq: 3))
        r.port.paused = true
        r.port.pos = 50
        await r.start()
        r.step(100)
        #expect(r.port.seeks == [100])
        // the player landed 0.4 s before it
        r.port.seekLands = -0.4
        r.port.pos = 99.6
        for _ in 0..<40 { r.step(1_000) }
        #expect(r.port.seeks == [100], "one seek: \(r.port.seeks)")
        // somebody moved the place: that is followed
        r.message(.state(r.state(position: 300, playing: false, seq: 4, by: 3)), from: "u3")
        r.step(100)
        #expect(r.port.seeks == [100, 300])
        r.controller.stop()
    }

    // MARK: what the room says is heard in the order it was said

    @Test func theRoomsMessagesAreHeardInTheOrderTheyCame() async {
        let r = Rig()
        await r.start()
        let dad = TogetherRoomPerson(identity: "u3", name: "Dad")
        // «wait», then «ready»: handled the other way round, Dad would stay in the waiters and the film held
        r.handlers?.onMessage(.wait(by: 3, waiting: true), dad)
        r.handlers?.onMessage(.state(r.state(position: 100, seq: 4, by: 3)), dad)
        r.handlers?.onMessage(.wait(by: 3, waiting: false), dad)
        for _ in 0..<40 { await Task.yield() }
        #expect(r.controller.view.waiting == nil, "Dad is no longer waited for")
        #expect(r.controller.shared.seq == 4)
        #expect(!r.port.paused)
        r.controller.stop()
    }

    // MARK: speed

    @Test func theSpeedNudgeSurvivesTheItemBeingReplaced() async {
        let r = Rig()
        await r.start()
        r.port.pos = r.expected + 0.5
        r.step(100)
        #expect(r.port.rates == [0.95])
        // a new item replaced the old one and the player is at its own speed again
        r.port.currentRate = 1
        r.port.pos = r.expected + 0.5
        r.step(100)
        #expect(r.port.rates == [0.95, 0.95], "put again: \(r.port.rates)")
        // back in step: normal speed
        r.port.pos = r.expected + 0.1
        r.step(100)
        #expect(r.port.rates.last == 1)
        r.controller.stop()
    }

    // MARK: who is who

    @Test func aSpeakerIsFoundByIdentityNotName() async {
        let r = Rig()
        await r.start()
        // two profiles are called Sasha (this one's own and the other: ids 2 and 4); u4 sent a state
        r.message(.state(r.state(seq: 4, by: 4)), from: "u4", name: "Sasha")
        r.controller.onParticipants([TogetherRoomPerson(identity: "u4", name: "Sasha"), TogetherRoomPerson(identity: "u9", name: "Sasha")])
        r.controller.onLevels(own: 0, others: ["u4": 0.5])
        #expect(r.controller.view.speaking == [4])
        // a voice nothing is known of, with a name that two profiles have: nobody is lit
        r.step(1_000)
        r.controller.onLevels(own: 0, others: ["u9": 0.5])
        #expect(r.controller.view.speaking.isEmpty)
        r.controller.stop()
    }

    @Test func aNameThatOnlyOneProfileHasIsEnoughWhenNothingWasSaid() async {
        let r = Rig()
        await r.start()
        r.controller.onParticipants([TogetherRoomPerson(identity: "u3", name: "Dad")])
        r.controller.onLevels(own: 0, others: ["u3": 0.5])
        #expect(r.controller.view.speaking == [3])
        r.controller.stop()
    }

    @Test func aWaiterIsTheProfileThatSaidSoNotTheOneWithItsName() async {
        let r = Rig()
        await r.start()
        r.controller.onParticipants([TogetherRoomPerson(identity: "u4", name: "Sasha")])
        r.message(.wait(by: 4, waiting: true), from: "u4", name: "Sasha")
        let waiting = r.controller.view.waiting
        #expect(waiting?.names == ["Sasha"])
        let rows = Dictionary(uniqueKeysWithValues: (waiting?.rows ?? []).map { ($0.member.id, $0.state) })
        #expect(rows[4] == .buffering && rows[3] == .ready && rows[2] == nil)
        #expect(r.port.paused, "the film is held")
        // it left the room: not waited for any more
        r.controller.onParticipants([])
        #expect(r.controller.view.waiting == nil)
        r.controller.stop()
    }

    @Test func startWithoutIsOfferedAfterTwentySecondsAndGoesOnWithoutThem() async {
        let r = Rig()
        await r.start()
        r.controller.onParticipants([TogetherRoomPerson(identity: "u3", name: "Dad")])
        r.message(.wait(by: 3, waiting: true), from: "u3")
        r.step(19_000)
        #expect(r.controller.view.waiting?.canStartWithout == false)
        r.step(2_000)
        #expect(r.controller.view.waiting?.canStartWithout == true)
        r.controller.startWithout()
        await r.controller.settle()
        #expect(r.controller.view.waiting == nil)
        #expect(r.service.puts.last?.playing == true && r.service.puts.last?.by == Rig.me)
        r.controller.stop()
    }

    @Test func aWaitTheRoomDidNotTakeIsNotCountedAsTold() async {
        let r = Rig()
        await r.start()
        r.port.pos = r.expected
        r.step(100)
        r.room.takes = false
        r.port.buffering = true
        for _ in 0..<20 { r.step(100) }
        #expect(r.waits.isEmpty)
        r.room.takes = true
        r.step(100)
        #expect(r.waits == [true], "told as soon as the room can take it")
        // the end of the stall: the place first, then «ready» (owed until the room takes it)
        r.port.buffering = false
        r.room.takes = false
        r.step(100)
        #expect(r.waits == [true])
        r.room.takes = true
        r.step(100)
        #expect(r.waits == [true, false])
        r.controller.stop()
    }

    @Test func aNewcomerIsToldWithoutAskingAndOnlyOnce() async {
        let r = Rig(me: 3, host: 1, state: TogetherState(itemId: 7, position: 12, rate: 1, playing: false, atMs: 1_000_000, by: 1, seq: 1))
        r.port.ready = false
        await r.start()
        r.step(100)
        let mom = TogetherRoomPerson(identity: "u1", name: "Mom")
        let dad = TogetherRoomPerson(identity: "u9", name: "Dad")
        r.controller.onParticipants([mom])
        #expect(r.stateMessages.count == 1 && r.waits == [true, true], "the place and whether this device is ready")
        r.controller.onParticipants([mom])
        #expect(r.stateMessages.count == 1, "nobody new: nothing")
        r.controller.onParticipants([mom, dad])
        #expect(r.stateMessages.count == 2)
        r.controller.stop()
    }

    @Test func aWaitFromASenderTheRoomDoesNotListYetIsHeard() async {
        let r = Rig()
        await r.start()
        r.message(.wait(by: 3, waiting: true), from: "", name: "Dad")
        #expect(r.controller.view.waiting?.names == ["Dad"])
        // the room lists it later: found by its name, and it leaves with it
        r.controller.onParticipants([TogetherRoomPerson(identity: "u3", name: "Dad")])
        #expect(r.controller.view.waiting?.names == ["Dad"])
        r.controller.onParticipants([])
        #expect(r.controller.view.waiting == nil, "somebody who left the room is not waited for")
        r.controller.stop()
    }

    @Test func aPausedRoomIsNotPlayedForEvenWhileTheVideoLoads() async {
        let r = Rig(me: 3, host: 1, state: TogetherState(itemId: 7, position: 50, rate: 1, playing: false, atMs: 1_000_000, by: 1, seq: 4))
        r.port.ready = false
        r.port.paused = false
        await r.start()
        r.step(100)
        #expect(r.port.paused && r.port.pauseCalls == 1)
        r.controller.stop()
    }

    @Test func theRoomsPlaceIsHeldToTheTitlesEnd() async {
        let r = Rig(state: TogetherState(itemId: 7, position: 119.5, rate: 1, playing: true, atMs: 1_000_000, by: 1, seq: 3))
        r.port.length = 120
        r.port.pos = 119.5
        await r.start()
        r.step(100)
        // the room's place runs on past the end: nobody seeks to a place that is not there, or nudges the speed
        r.step(60_000)
        r.step(100)
        #expect(r.port.seeks.isEmpty && r.port.rates.isEmpty)
        r.controller.stop()
    }

    @Test func aMicrophoneTurnedOffStaysOffWhenTheRoomIsJoinedAgain() async {
        let r = Rig()
        r.room.micAnswer = true
        await r.start()
        #expect(r.controller.view.micOn)
        await r.controller.toggleMic()
        #expect(!r.controller.view.micOn && r.room.mics == [true, false])
        // the room is lost and joined again: the microphone is not turned back on
        r.controller.onLink(.disconnected)
        await eventually { r.service.joins >= 1 }
        await r.controller.settle()
        await eventually { r.controller.view.link == .connected }
        await r.controller.settle()
        #expect(r.controller.view.link == .connected)
        #expect(r.room.mics == [true, false], "no new try to turn it on")
        r.controller.stop()
    }

    // MARK: the viewer's own actions

    @Test func theViewersPauseAndSeekArePutAndTold() async {
        let r = Rig()
        await r.start()
        r.port.pos = 321
        r.controller.transport(.pause)
        r.controller.transport(.seek(500))
        await r.controller.settle()
        #expect(r.service.puts.map(\.position) == [321, 500])
        #expect(r.service.puts.map(\.playing) == [false, false])
        #expect(r.states.count == 2)
        r.controller.stop()
    }

    @Test func leavingEndsTheSessionAndHandsTheAudioBack() async {
        let r = Rig()
        await r.start()
        await r.controller.leave(videoPlays: true)
        await r.controller.settle()
        #expect(r.service.left && r.room.disconnected)
        #expect(r.port.gains.last == 1)
        #expect(r.log.last == "leave voice true")
        // a later tick or message changes nothing
        r.step(100)
        r.message(.state(r.state(seq: 9)), from: "u1")
        #expect(r.controller.shared.seq == 3)
    }

    @Test func aReactionIsToldAndShownForTwoSeconds() async {
        let r = Rig()
        await r.start()
        r.controller.react(TogetherProtocol.reactions[0])
        #expect(r.controller.view.reactions.count == 1)
        #expect(r.room.sent.contains { if case .react(_, by: Rig.me) = $0 { true } else { false } })
        r.step(2_100)
        #expect(r.controller.view.reactions.isEmpty)
        // and one of another profile is shown too
        r.message(.react(TogetherProtocol.reactions[1], by: 3), from: "u3")
        #expect(r.controller.view.reactions.first?.name == "Dad")
        r.controller.stop()
    }

    @Test func aCaptionSaysWhoPausedAndGoes() async {
        let r = Rig()
        await r.start()
        r.message(.state(r.state(position: 100, playing: false, seq: 4, by: 3)), from: "u3")
        #expect(r.controller.view.caption?.kind == .pause && r.controller.view.caption?.name == "Dad")
        r.step(2_100)
        #expect(r.controller.view.caption == nil)
        r.controller.stop()
    }

    @Test func aHelloIsAnsweredWithTheHeldState() async {
        let r = Rig()
        await r.start()
        let before = r.states.count
        r.message(.hello, from: "u3")
        #expect(r.states.count == before + 1 && r.states.last == r.controller.shared)
        r.controller.stop()
    }

    @Test func theServerEndingTheSessionStopsIt() async {
        let r = Rig()
        await r.start()
        r.controller.end()
        await r.controller.settle()
        #expect(r.controller.view.ended && r.controller.stopped)
        #expect(r.room.disconnected)
    }

    // MARK: the film/voices balance

    @Test func theRoomGetsTheVoicesGainOfTheStoredBalanceWhenItIsJoined() async {
        let r = Rig()
        await r.start()
        #expect(r.controller.balance == 0.5)
        #expect(r.room.voiceGains == [TogetherBalance.voiceGain(0.5)])
        r.controller.stop()
    }

    @Test func theSliderAppliesLiveStoresTheBalanceAndChangesHowFarTheFilmGoesDown() async {
        let r = Rig()
        await r.start()
        r.controller.setBalance(1)
        #expect(r.controller.balance == 1)
        #expect(r.room.voiceGains.last == TogetherBalance.voiceGain(1))
        #expect(r.defaults.double(forKey: TogetherBalance.key) == 1)
        // somebody else speaks: the film goes to the balance's level
        r.controller.onLevels(own: 0, others: ["u3": 0.5])
        r.step(100)
        r.controller.onLevels(own: 0, others: ["u3": 0.5])
        r.step(300)
        r.controller.onLevels(own: 0, others: ["u3": 0.5])
        r.step(200)
        #expect(abs((r.port.gains.last ?? 1) - TogetherBalance.duckGain(1)) < 1e-9, "gains: \(r.port.gains)")
        // the same value again changes nothing
        let calls = r.room.voiceGains.count
        r.controller.setBalance(1)
        #expect(r.room.voiceGains.count == calls)
        r.controller.stop()
    }

    // MARK: the voice's diagnostics

    @Test func theRoomsDiagnosticsGoToTheServerUnderTheSession() async throws {
        let r = Rig()
        await r.start()
        var d = TogetherVoiceDiag()
        d.out = "BluetoothA2DPOutput"
        d.voices = [TogetherVoiceDiagIn(jbMs: 40)]
        try #require(r.handlers?.onDiag != nil)
        r.handlers?.onDiag?(d)
        for _ in 0..<50 where r.service.diags.isEmpty {
            await Task.yield()
            await r.controller.settle()
        }
        #expect(r.service.diags.count == 1)
        #expect(r.service.diags.first?.0 == r.controller.sessionId && r.service.diags.first?.1 == d)
        r.controller.stop()
    }
}
