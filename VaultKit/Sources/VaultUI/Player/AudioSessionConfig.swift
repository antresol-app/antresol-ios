import AVFoundation
import os
import VaultCore

/// What the audio session is set to, as plain values (tested on every
/// platform; iOS maps it to `AVAudioSession`).
public struct AudioSessionPlan: Equatable, Sendable {
    public enum Mode: Sendable { case normal, spokenAudio, moviePlayback, voiceChat }
    public let mode: Mode
    /// The long-form route policy: AirPlay treats it as music and offers
    /// the HomePod and speakers.
    public let longForm: Bool
    /// The microphone is in use (`.playAndRecord`): «Смотреть вместе» with the voice.
    public let recording: Bool

    /// Bluetooth headphones (AirPods that support it) record at full bandwidth, with their own microphone, while the
    /// film plays over A2DP (iOS 26 `.bluetoothHighQualityRecording`): not the call profile (`allowBluetoothHFP`),
    /// so the film keeps its media quality. The system ignores it on a route that cannot, and it is only valid in the
    /// media mode (`.default`), so only a plan in that mode asks for it.
    public let bluetoothHighQualityRecording: Bool

    /// The category options a plan sets (`.mixWithOthers` is never one: the film and the voice take the session).
    nonisolated public enum Option: Sendable, Hashable { case allowBluetoothA2DP, defaultToSpeaker, bluetoothHighQualityRecording }
    nonisolated public var options: Set<Option> {
        guard recording else { return [] }
        return bluetoothHighQualityRecording ? [.allowBluetoothA2DP, .defaultToSpeaker, .bluetoothHighQualityRecording]
            : [.allowBluetoothA2DP, .defaultToSpeaker]
    }

    /// The same plan without the Bluetooth microphone: where the system refused the category with it, the phone's own
    /// microphone as before.
    nonisolated public var withoutBluetoothMicrophone: AudioSessionPlan {
        AudioSessionPlan(mode: mode, longForm: longForm, recording: recording)
    }

    nonisolated public init(mode: Mode, longForm: Bool, recording: Bool = false, bluetoothHighQualityRecording: Bool = false) {
        self.mode = mode
        self.longForm = longForm
        self.recording = recording
        // (a switch: the enum's `==` is main-actor isolated here)
        switch mode {
        case .normal: self.bluetoothHighQualityRecording = recording && bluetoothHighQualityRecording
        default: self.bluetoothHighQualityRecording = false
        }
    }
}

/// The system audio setup: iOS plays in the background (PiP, lock screen)
/// and over the silent switch; the Mac needs nothing.
public enum AudioSessionConfig {
    /// Music (`.normal`) or an audiobook (`.spokenAudio`), long-form.
    nonisolated public static func plan(spoken: Bool) -> AudioSessionPlan {
        AudioSessionPlan(mode: spoken ? .spokenAudio : .normal, longForm: true)
    }

    /// Video: `.moviePlayback` with the default route policy.
    public static let videoPlan = AudioSessionPlan(mode: .moviePlayback, longForm: false)

    /// Video with the voice of «Смотреть вместе»: `.playAndRecord` in the media mode (`.default`). The film keeps
    /// its media-quality output (the call modes turn the loudspeaker's gain down and, with Bluetooth headphones,
    /// move everything to the phone-call profile) and goes out of the loudspeaker (`defaultToSpeaker`: without
    /// it `.default` would take the earpiece) or over A2DP to headphones, with the phone's own microphone;
    /// nothing mixes with other apps, and the long-form route policy (playback only) is off. The echo the others
    /// would hear is taken out by the system's echo-cancelled input (iOS 18.2+, `setPrefersEchoCancelledInput`,
    /// valid in this very category and mode), which hears what the app plays, the film too.
    public static let voicePlan = AudioSessionPlan(mode: .normal, longForm: false, recording: true, bluetoothHighQualityRecording: true)

    /// The voice's plan by what the session can do: the media mode when the system cancels echo from the input, or
    /// when the film cannot reach the microphone at all (headphones, a wired or AirPlay output); `.voiceChat` (the
    /// call profile, whose voice-processing I/O cancels it) only where the film comes out of the phone's own speaker
    /// or earpiece and nothing else would take it out of the microphone.
    nonisolated public static func plan(voiceEchoCancelled: Bool, outputIsBuiltIn: Bool) -> AudioSessionPlan {
        AudioSessionPlan(mode: voiceEchoCancelled || !outputIsBuiltIn ? .normal : .voiceChat, longForm: false, recording: true,
                         bluetoothHighQualityRecording: true)
    }

    /// How many voices are on (a session that entered the voice and has not left yet). While any is, a video that
    /// starts (the next episode) keeps the voice plan; a session that is leaving as another starts does not take
    /// the other's voice with it.
    private static var voiceUsers = 0
    public static var voiceActive: Bool { voiceUsers > 0 }

    /// A video's (a trailer's, a live stream's) session is on: set by `activateForVideo`, cleared by `deactivate`.
    /// A voice that ends after its player closed deactivates the session only when no other video has taken it.
    private static var videoSessionOn = false

    /// What the end of a voice does to the audio session.
    public enum LeaveStep: Equatable, Sendable {
        /// Nothing: another voice is on, or another video has the session.
        case none
        /// The player stays open: the video's own plan again.
        case resumeVideo
        /// The player closed while the voice was still up, so its own deactivation found the session busy (the voice
        /// room's engine held the input): it goes off now, and the apps that were paused for it may resume.
        case deactivate
    }

    nonisolated static func leaveStep(videoPlays: Bool, voicesLeft: Int, videoSessionOn: Bool) -> LeaveStep {
        guard voicesLeft == 0 else { return .none }
        if videoPlays { return .resumeVideo }
        return videoSessionOn ? .none : .deactivate
    }

    #if os(iOS)
    nonisolated static func sessionMode(_ mode: AudioSessionPlan.Mode) -> AVAudioSession.Mode {
        switch mode {
        case .normal: .default
        case .spokenAudio: .spokenAudio
        case .moviePlayback: .moviePlayback
        case .voiceChat: .voiceChat
        }
    }

    nonisolated static func sessionCategory(_ plan: AudioSessionPlan) -> AVAudioSession.Category {
        plan.recording ? .playAndRecord : .playback
    }

    nonisolated static func sessionOptions(_ plan: AudioSessionPlan) -> AVAudioSession.CategoryOptions {
        var out: AVAudioSession.CategoryOptions = []
        if plan.options.contains(.allowBluetoothA2DP) { out.insert(.allowBluetoothA2DP) }
        if plan.options.contains(.defaultToSpeaker) { out.insert(.defaultToSpeaker) }
        if plan.options.contains(.bluetoothHighQualityRecording) { out.insert(.bluetoothHighQualityRecording) }
        return out
    }

    /// Sets the plan's category; a plan with the Bluetooth microphone that the system refuses is set again without it
    /// (the phone's own microphone, as before).
    nonisolated static func setCategory(_ session: AVAudioSession, _ plan: AudioSessionPlan, policy: AVAudioSession.RouteSharingPolicy) throws {
        do {
            try session.setCategory(sessionCategory(plan), mode: sessionMode(plan.mode), policy: policy, options: sessionOptions(plan))
        } catch where plan.bluetoothHighQualityRecording {
            Logger(subsystem: AppIdentifiers.logSubsystem, category: "player")
                .info("audio session without the Bluetooth microphone: \(String(describing: error), privacy: .public)")
            let plain = plan.withoutBluetoothMicrophone
            try session.setCategory(sessionCategory(plain), mode: sessionMode(plain.mode), policy: policy, options: sessionOptions(plain))
        }
    }

    /// What the voice's input is, for the logs: the input port and whether it records at full Bluetooth bandwidth.
    nonisolated private static func logVoiceRoute(_ session: AVAudioSession) {
        let input = session.currentRoute.inputs.first
        let enabled = input?.bluetoothMicrophoneExtension?.highQualityRecording.isEnabled ?? false
        Logger(subsystem: AppIdentifiers.logSubsystem, category: "player")
            .info("voice input \(input?.portType.rawValue ?? "none", privacy: .public), Bluetooth high-quality recording \(enabled, privacy: .public)")
    }
    #endif

    public static func activateForVideo() {
        videoSessionOn = true
        #if os(iOS)
        do {
            let session = AVAudioSession.sharedInstance()
            // the policy is explicit: setCategory without one keeps the
            // long-form policy music left behind, and video would not be
            // offered the Apple TV
            var plan = voiceActive ? voicePlan : videoPlan
            // the voice is over: the system's echo-cancelled input is not asked for any more (it was, in playAndRecord)
            if !voiceActive, session.prefersEchoCancelledInput { try? session.setPrefersEchoCancelledInput(false) }
            try setCategory(session, plan, policy: plan.longForm ? .longFormAudio : .default)
            if voiceActive {
                // whether the system can cancel echo is asked of the category and mode just set
                let cancels = session.isEchoCancelledInputAvailable && (try? session.setPrefersEchoCancelledInput(true)) != nil
                let builtIn = session.currentRoute.outputs.contains { $0.portType == .builtInSpeaker || $0.portType == .builtInReceiver }
                plan = Self.plan(voiceEchoCancelled: cancels, outputIsBuiltIn: builtIn)
                if plan.mode != Self.voicePlan.mode {
                    try setCategory(session, plan, policy: .default)
                }
            }
            try session.setActive(true)
            if voiceActive { logVoiceRoute(session) }
        } catch {
            Logger(subsystem: AppIdentifiers.logSubsystem, category: "player")
                .error("audio session: \(String(describing: error), privacy: .public)")
        }
        #endif
    }

    /// «Смотреть вместе»: the voice plan until `deactivateTogether`. The microphone's permission is asked before
    /// (`requestMicrophone`), not here.
    public static func activateForTogether() {
        voiceUsers += 1
        activateForVideo()
    }

    /// The session is over (or the microphone was refused): the video's own plan again when it still plays
    /// (`videoPlays`) and no other session has the voice. A player that closed in the session found the audio
    /// session busy (the voice room still held the input) when it deactivated it: this runs after the room let go,
    /// so the session goes off now, with the others told (unless another video has taken it meanwhile).
    public static func deactivateTogether(videoPlays: Bool) {
        guard voiceUsers > 0 else { return }
        voiceUsers -= 1
        switch leaveStep(videoPlays: videoPlays, voicesLeft: voiceUsers, videoSessionOn: videoSessionOn) {
        case .none: break
        case .resumeVideo: activateForVideo()
        case .deactivate: deactivate()
        }
    }

    /// Whether the microphone may be used: granted, or granted just now when the question was never asked
    /// (the system's alert shows once). False when the person refused it earlier (Settings is where it comes back).
    public static func requestMicrophone() async -> Bool {
        #if os(iOS)
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return true
        case .undetermined: return await AVAudioApplication.requestRecordPermission()
        default: return false
        }
        #else
        return false
        #endif
    }

    /// Music (`.default`) or an audiobook (`.spokenAudio`): plays in the
    /// background, on the lock screen and over the silent switch, on the
    /// long-form route (no options: long-form forbids mixing, ducking,
    /// Bluetooth and speaker overrides). If the system refuses long-form,
    /// the plain category still plays.
    nonisolated public static func activateForAudio(spoken: Bool) {
        #if os(iOS)
        let log = Logger(subsystem: AppIdentifiers.logSubsystem, category: "audio")
        let plan = plan(spoken: spoken)
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: sessionMode(plan.mode), policy: plan.longForm ? .longFormAudio : .default, options: [])
        } catch {
            log.error("audio session long-form: \(String(describing: error), privacy: .public)")
            do {
                try session.setCategory(.playback, mode: sessionMode(plan.mode))
            } catch {
                log.error("audio session: \(String(describing: error), privacy: .public)")
            }
        }
        do {
            try session.setActive(true)
        } catch {
            log.error("audio session: \(String(describing: error), privacy: .public)")
        }
        #endif
    }

    /// The video closed: music an app paused for it may resume.
    public static func deactivate() {
        videoSessionOn = false
        #if os(iOS)
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            Logger(subsystem: AppIdentifiers.logSubsystem, category: "player")
                .info("audio session off: \(String(describing: error), privacy: .public)")
        }
        #endif
    }

    /// The AirPlay receiver's name («Гостиная»), or "AirPlay" when unknown.
    public static func externalRouteName() -> String {
        #if os(iOS)
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        if let name = (outputs.first { $0.portType == .airPlay } ?? outputs.first)?.portName, !name.isEmpty {
            return name
        }
        #endif
        return "AirPlay"
    }
}
