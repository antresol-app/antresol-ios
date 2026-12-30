#if os(iOS)
import AVFoundation
import Foundation
import LiveKit
import VaultCore

/// The voice room of «Смотреть вместе» on the LiveKit Swift SDK: the one place that imports it. The app hands
/// `LiveKitRoom.connect` to VaultUI (`AppModel.togetherRoom`); the session logic only knows
/// `TogetherRoomConnector`.
///
/// The audio session is the app's (`AudioSessionConfig.activateForTogether`: `.playAndRecord`, the media mode
/// and the system's echo-cancelled input, `.voiceChat` only where that is not there): the SDK is told not to
/// configure or deactivate it, or its own choice would replace ours and the film's player would stop with the room.
/// Messages leave in the order they were sent (one queue, one task), as the protocol says delivery is.
public enum LiveKitRoom {
    /// Joins the room at `url` (`<server>/api/together/rtc`) with the pass a join gave.
    public static let connect: TogetherRoomConnector = { url, token, handlers, mic in
        let session = RoomSession(handlers: handlers)
        try await session.connect(url: url, token: token)
        let on = mic ? await session.setMic(true) : false
        return TogetherRoomConnection(handle: session, micOn: on)
    }
}

/// Notes the sample rates the voice engine connects its output and input at (the diagnostics' `engOutRate`,
/// `engInRate`), first in the SDK's chain of engine observers and passing every call on unchanged.
final class EngineFormatProbe: AudioEngineObserver, @unchecked Sendable {
    static let shared = EngineFormatProbe()

    private let lock = NSLock()
    private var nextObserver: (any AudioEngineObserver)?
    private var outRate: Double?
    private var inRate: Double?
    private var installed = false

    var next: (any AudioEngineObserver)? {
        get { lock.withLock { nextObserver } }
        set { lock.withLock { nextObserver = newValue } }
    }

    var rates: (out: Double?, in: Double?) { lock.withLock { (outRate, inRate) } }

    /// Puts the probe and the voices' gain stage (`VoiceGainStage`) in front of the SDK's own observers (the audio
    /// session's and the mixer's), once.
    static func install() {
        let first = shared.lock.withLock {
            defer { shared.installed = true }
            return !shared.installed
        }
        guard first else { return }
        let manager = AudioManager.shared
        manager.set(engineObservers: [shared, VoiceGainStage.shared, manager.audioSession, manager.mixer])
    }

    func engineWillConnectOutput(_ engine: AVAudioEngine, src: AVAudioNode, dst: AVAudioNode?, format: AVAudioFormat,
                                 context: [AnyHashable: Any]) -> Int {
        lock.withLock { outRate = format.sampleRate > 0 ? format.sampleRate : nil }
        return next?.engineWillConnectOutput(engine, src: src, dst: dst, format: format, context: context) ?? 0
    }

    func engineWillConnectInput(_ engine: AVAudioEngine, src: AVAudioNode?, dst: AVAudioNode, format: AVAudioFormat,
                                context: [AnyHashable: Any]) -> Int {
        lock.withLock { inRate = format.sampleRate > 0 ? format.sampleRate : nil }
        return next?.engineWillConnectInput(engine, src: src, dst: dst, format: format, context: context) ?? 0
    }
}

/// The RMS of what passes through an audio track, read (and reset) every few milliseconds.
final class LevelMeter: AudioRenderer, @unchecked Sendable {
    private let lock = NSLock()
    private var peak = 0.0

    func render(pcmBuffer: AVAudioPCMBuffer) {
        let frames = Int(pcmBuffer.frameLength)
        guard frames > 0 else { return }
        var sum = 0.0
        var count = 0
        let channels = Int(pcmBuffer.format.channelCount)
        if let data = pcmBuffer.floatChannelData {
            for c in 0..<channels {
                for i in 0..<frames {
                    let v = Double(data[c][i])
                    sum += v * v
                }
            }
            count = frames * channels
        } else if let data = pcmBuffer.int16ChannelData {
            for c in 0..<channels {
                for i in 0..<frames {
                    let v = Double(data[c][i]) / 32768
                    sum += v * v
                }
            }
            count = frames * channels
        }
        guard count > 0 else { return }
        let rms = (sum / Double(count)).squareRoot()
        lock.lock()
        peak = max(peak, rms)
        lock.unlock()
    }

    /// The loudest reading since the last call.
    func take() -> Double {
        lock.lock()
        defer { lock.unlock() }
        let value = peak
        peak = 0
        return value
    }
}

final class RoomSession: NSObject, RoomDelegate, TogetherRoomHandle, @unchecked Sendable {
    /// How often the voices' levels are read.
    static let levelEvery: Duration = .milliseconds(50)

    private let handlers: TogetherRoomHandlers
    private let room: Room
    private let lock = NSLock()
    private var ownMeter: LevelMeter?
    private var ownTrack: LocalAudioTrack?
    /// A remote voice: its meter and track, by track sid; the owner's room identity (not the name: two profiles may share one) by the same.
    private var remote: [String: (meter: LevelMeter, track: RemoteAudioTrack, identity: String)] = [:]
    private var levels: Task<Void, Never>?
    /// The diagnostics' loop (`handlers.onDiag`), and the last report's counters of each voice by track sid.
    private var diags: Task<Void, Never>?
    private var lastCounters: [String: TogetherInboundCounters] = [:]
    private var closed = false
    /// What the room last told the session of its link: `.connected` from the start (the session's own join says
    /// so itself), so only a change is told, once.
    private var link: TogetherRoomLink = .connected
    /// The data channel's messages, in order: `send` puts them on the queue, one task publishes them.
    private let outbox: AsyncStream<Data>
    private let outboxIn: AsyncStream<Data>.Continuation
    private var sender: Task<Void, Never>?

    init(handlers: TogetherRoomHandlers) {
        self.handlers = handlers
        (outbox, outboxIn) = AsyncStream.makeStream(of: Data.self)
        // the cancelling, noise and level control are set with the microphone (`captureOptions`): which kind depends
        // on the audio session the app set
        // the voices' receivers report their stats (once a second, read by the diagnostics every few seconds)
        room = Room(roomOptions: RoomOptions(adaptiveStream: false, dynacast: false,
                                             reportRemoteTrackStatistics: handlers.onDiag != nil))
        super.init()
        room.add(delegate: self)
    }

    func connect(url: String, token: String) async throws {
        // the app's own audio session (AudioSessionConfig), not the SDK's
        AudioManager.shared.audioSession.isAutomaticConfigurationEnabled = false
        AudioManager.shared.audioSession.isAutomaticDeactivationEnabled = false
        EngineFormatProbe.install()
        do {
            try await room.connect(url: url, token: token)
        } catch {
            await shutdown()
            throw error
        }
        startSender()
        announce()
        startLevels()
        startDiags()
    }

    /// The voice's processing for the audio session in force. In the media mode (`.default`, the system cancels the
    /// echo from the input) the SDK's own platform voice processing must stay out: the voice-processing I/O would
    /// make iOS turn the session into a call mode (quieter loudspeaker, Bluetooth headphones in the call profile),
    /// so cancelling, gain and noise are the SDK's software ones. In `.voiceChat` (the fallback) the platform's own
    /// voice processing is what cancels the film, and it is left to the SDK's default.
    static func captureOptions() -> AudioCaptureOptions {
        if AVAudioSession.sharedInstance().mode == .voiceChat {
            return AudioCaptureOptions(echoCancellation: true, autoGainControl: true, noiseSuppression: true)
        }
        return AudioCaptureOptions(echoCancellation: true, autoGainControl: true, noiseSuppression: true,
                                   echoCancellationMode: .software, autoGainControlMode: .software, noiseSuppressionMode: .software)
    }

    private func startSender() {
        let room = room
        let task = Task { [outbox] in
            for await data in outbox {
                try? await room.localParticipant.publish(data: data, options: DataPublishOptions(reliable: true))
            }
        }
        lock.lock()
        sender = task
        lock.unlock()
    }

    // MARK: TogetherRoomHandle

    func send(_ message: TogetherMessage) -> Bool {
        guard room.connectionState == .connected else { return false }
        // in order: a task of its own per message could publish them in any order, and «place, then ready» or
        // «wait, then ready» would reach the others reversed
        guard case .enqueued = outboxIn.yield(TogetherProtocol.encode(message)) else { return false }
        return true
    }

    func setMic(_ on: Bool) async -> Bool {
        guard room.connectionState == .connected else { return false }
        if on, !(await Self.microphoneAllowed()) { return false }
        do {
            let publication = try await room.localParticipant.setMicrophone(enabled: on, captureOptions: on ? Self.captureOptions() : nil)
            detachOwnMeter()
            guard on else { return true }
            guard let track = publication?.track as? LocalAudioTrack else { return false }
            let meter = LevelMeter()
            track.add(audioRenderer: meter)
            keepOwn(meter, track)
            // the microphone's sender too (packets sent, the far end's round trip)
            if handlers.onDiag != nil { await track.set(reportStatistics: true) }
            return true
        } catch {
            return false
        }
    }

    func setVoiceGain(_ gain: Double) {
        VoiceGainStage.shared.setGain(gain)
    }

    func disconnect() async {
        await shutdown()
    }

    private func shutdown() async {
        guard let (task, tracks) = close() else { return }
        task?.cancel()
        detachOwnMeter()
        for (_, voice) in tracks { voice.track.remove(audioRenderer: voice.meter) }
        await room.disconnect()
    }

    /// Marks the room closed (once) and hands back what is to be let go. (Not `async`: an `NSLock` is only for plain code.)
    private func close() -> (Task<Void, Never>?, [String: (meter: LevelMeter, track: RemoteAudioTrack, identity: String)])? {
        lock.lock()
        defer { lock.unlock() }
        if closed { return nil }
        closed = true
        outboxIn.finish()
        sender?.cancel()
        sender = nil
        let task = levels
        levels = nil
        diags?.cancel()
        diags = nil
        let tracks = remote
        remote = [:]
        return (task, tracks)
    }

    private func keepOwn(_ meter: LevelMeter, _ track: LocalAudioTrack) {
        lock.lock()
        ownMeter = meter
        ownTrack = track
        lock.unlock()
    }

    /// The microphone's permission, asked once if it was not yet.
    static func microphoneAllowed() async -> Bool {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return true
        case .undetermined: return await AVAudioApplication.requestRecordPermission()
        default: return false
        }
    }

    private func detachOwnMeter() {
        lock.lock()
        let meter = ownMeter
        let track = ownTrack
        ownMeter = nil
        ownTrack = nil
        lock.unlock()
        if let meter, let track { track.remove(audioRenderer: meter) }
    }

    // MARK: levels

    private func startLevels() {
        let task = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.levelEvery)
                guard !Task.isCancelled, let self else { return }
                self.reportLevels()
            }
        }
        lock.lock()
        levels = task
        lock.unlock()
    }

    private func reportLevels() {
        lock.lock()
        let own = ownMeter
        let voices = remote.values.map { ($0.identity, $0.meter) }
        lock.unlock()
        var others: [String: Double] = [:]
        for (identity, meter) in voices { others[identity] = max(others[identity] ?? 0, meter.take()) }
        handlers.onLevels(own?.take() ?? 0, others)
    }

    // MARK: diagnostics

    private func startDiags() {
        guard handlers.onDiag != nil else { return }
        let task = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: TogetherVoiceDiag.every)
                guard !Task.isCancelled, let self else { return }
                if let report = self.readDiag() { self.handlers.onDiag?(report) }
            }
        }
        lock.lock()
        diags = task
        lock.unlock()
    }

    /// One report: the audio session as it stands, the voices' receivers and the microphone's sender as their
    /// stats last read (once a second); nil once the room is let go.
    private func readDiag() -> TogetherVoiceDiag? {
        lock.lock()
        let voices = closed ? [] : remote.map { ($0.key, $0.value.track) }
        let own = ownTrack
        let isClosed = closed
        let previous = lastCounters
        lock.unlock()
        guard !isClosed, room.connectionState == .connected else { return nil }

        var d = Self.sessionDiag(AVAudioSession.sharedInstance())
        (d.engOutRate, d.engInRate) = EngineFormatProbe.shared.rates
        let vp = AudioManager.shared.platformVoiceProcessingState
        d.vp = vp.voiceProcessingBypassed.isActive ? "bypassed" : vp.voiceProcessingEnabled.isActive ? "on" : "off"

        let nowMs = Date().timeIntervalSince1970 * 1000
        var counters: [String: TogetherInboundCounters] = [:]
        for (sid, track) in voices.sorted(by: { $0.0 < $1.0 }).prefix(TogetherVoiceDiag.maxVoices) {
            // the stream in use: a report may hold an old one too (`TogetherRtpStream.liveAudio`)
            guard let stats = track.statistics,
                  let i = TogetherRtpStream.liveAudio(stats.inboundRtpStream.map {
                      TogetherRtpStream(kind: $0.kind, counter: $0.jitterBufferEmittedCount.map(Double.init) ?? $0.packetsReceived.map(Double.init))
                  })
            else { continue }
            let rtp = stats.inboundRtpStream[i]
            let c = TogetherInboundCounters(jitterBufferDelay: rtp.jitterBufferDelay ?? 0,
                                            jitterBufferTargetDelay: rtp.jitterBufferTargetDelay ?? 0,
                                            jitterBufferEmittedCount: rtp.jitterBufferEmittedCount.map(Double.init) ?? 0,
                                            packetsLost: rtp.packetsLost.map(Double.init),
                                            concealedSamples: rtp.concealedSamples.map(Double.init),
                                            totalSamplesReceived: rtp.totalSamplesReceived.map(Double.init),
                                            estimatedPlayoutTimestamp: rtp.estimatedPlayoutTimestamp)
            d.voices.append(c.voice(since: previous[sid], nowMs: nowMs))
            counters[sid] = c
            if d.cand == nil { Self.pair(stats, into: &d) }
        }
        if let stats = own?.statistics {
            let sent = stats.outboundRtpStream
            d.outPackets = TogetherRtpStream.liveAudio(sent.map { TogetherRtpStream(kind: $0.kind, counter: $0.packetsSent.map(Double.init)) })
                .flatMap { sent[$0].packetsSent.map(Double.init) }
            d.outRttMs = TogetherVoiceDiag.ms(seconds: stats.remoteInboundRtpStream.first?.roundTripTime)
            if d.cand == nil { Self.pair(stats, into: &d) }
        }
        lock.lock()
        lastCounters = counters
        lock.unlock()
        return d
    }

    /// The audio session's route (port types), mode, rate, I/O buffer and latencies, and the echo-cancelled input.
    static func sessionDiag(_ session: AVAudioSession) -> TogetherVoiceDiag {
        var d = TogetherVoiceDiag()
        let route = session.currentRoute
        d.in = TogetherVoiceDiag.word(route.inputs.map(\.portType.rawValue).joined(separator: "."))
        d.out = TogetherVoiceDiag.word(route.outputs.map(\.portType.rawValue).joined(separator: "."))
        d.mode = TogetherVoiceDiag.word(session.mode.rawValue.replacingOccurrences(of: "AVAudioSessionMode", with: ""))
        d.rate = session.sampleRate > 0 ? session.sampleRate : nil
        d.ioMs = TogetherVoiceDiag.ms(seconds: session.ioBufferDuration)
        d.inLatMs = TogetherVoiceDiag.ms(seconds: session.inputLatency)
        d.outLatMs = TogetherVoiceDiag.ms(seconds: session.outputLatency)
        d.echoIn = session.prefersEchoCancelledInput
        d.echoOn = session.isEchoCancelledInputEnabled
        return d
    }

    /// The selected candidate pair of a track's stats: the local candidate's type and protocol, the round trip.
    static func pair(_ stats: TrackStatistics, into d: inout TogetherVoiceDiag) {
        let selected = stats.transportStats?.selectedCandidatePairId
        guard let pair = stats.iceCandidatePair.first(where: { $0.id == selected })
            ?? stats.iceCandidatePair.first(where: { $0.nominated == true && $0.state == .succeeded })
        else { return }
        d.rttMs = TogetherVoiceDiag.ms(seconds: pair.currentRoundTripTime)
        if let local = stats.localIceCandidate, local.id == pair.localCandidateId || pair.localCandidateId == nil {
            d.cand = TogetherVoiceDiag.word(local.candidateType?.rawValue)
            d.proto = TogetherVoiceDiag.word(local.protocol)
        }
    }

    /// Tells the session of a change of the link, once, and nothing after the room was let go.
    private func emit(_ next: TogetherRoomLink) {
        lock.lock()
        let change = !closed && link != next
        if change { link = next }
        lock.unlock()
        if change { handlers.onLink(next) }
    }

    private var isClosed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return closed
    }

    private func announce() {
        guard !isClosed else { return }
        let others = room.remoteParticipants.values.map {
            TogetherRoomPerson(identity: $0.identity?.stringValue ?? "", name: $0.name ?? "")
        }
        handlers.onParticipants(others)
    }

    // MARK: RoomDelegate

    func roomDidConnect(_ room: Room) {
        // the first join is the session's own news (`connect` returned); a later one is a reconnect
        emit(.connected)
        announce()
    }

    func roomIsReconnecting(_ room: Room) {
        emit(.reconnecting)
    }

    func roomDidReconnect(_ room: Room) {
        emit(.connected)
        announce()
    }

    func room(_ room: Room, didStartReconnectWithMode reconnectMode: ReconnectMode) {
        emit(.reconnecting)
    }

    func room(_ room: Room, didCompleteReconnectWithMode reconnectMode: ReconnectMode) {
        emit(.connected)
        announce()
    }

    func room(_ room: Room, didDisconnectWithError error: LiveKitError?) {
        emit(.disconnected)
    }

    func room(_ room: Room, participantDidConnect participant: RemoteParticipant) {
        announce()
    }

    func room(_ room: Room, participantDidDisconnect participant: RemoteParticipant) {
        announce()
    }

    func room(_ room: Room, participant: RemoteParticipant, didSubscribeTrack publication: RemoteTrackPublication) {
        guard let track = publication.track as? RemoteAudioTrack else { return }
        let meter = LevelMeter()
        track.add(audioRenderer: meter)
        let sid = publication.sid.stringValue
        lock.lock()
        remote[sid] = (meter, track, participant.identity?.stringValue ?? "")
        lock.unlock()
    }

    func room(_ room: Room, participant: RemoteParticipant, didUnsubscribeTrack publication: RemoteTrackPublication) {
        let sid = publication.sid.stringValue
        lock.lock()
        let voice = remote.removeValue(forKey: sid)
        lock.unlock()
        if let voice { voice.track.remove(audioRenderer: voice.meter) }
        lock.lock()
        lastCounters[sid] = nil
        lock.unlock()
    }

    func room(_ room: Room, participant: RemoteParticipant?, didReceiveData data: Data, forTopic topic: String, encryptionType: EncryptionType) {
        guard !isClosed, let message = TogetherProtocol.decode(data) else { return }
        let from = TogetherRoomPerson(identity: participant?.identity?.stringValue ?? "", name: participant?.name ?? "")
        handlers.onMessage(message, from)
    }
}
#endif
