#if os(iOS)
import AudioToolbox
import AVFoundation
import Foundation
import LiveKit

/// The gain of the other members' voices (the film/voices balance), with a peak limiter after it.
///
/// `RemoteAudioTrack.volume` goes to 10 in the SDK, but it multiplies 16-bit samples inside WebRTC's mixer and
/// saturates there, so a voice above full scale is cut hard before anything can catch it. So the gain is applied
/// in the voice engine's own graph, in floating point, by Apple's peak limiter (`AUPeakLimiter`: its `PreGain`
/// is the boost in dB, its limiting keeps the result under full scale): the engine's last stage is
/// `… → limiter → output`, put in when the engine is about to start (the graph is built by then), in the SDK's
/// chain of engine observers (`EngineFormatProbe.install`). The gain can be set at any time, before the engine
/// exists too, and applies at once.
final class VoiceGainStage: AudioEngineObserver, @unchecked Sendable {
    static let shared = VoiceGainStage()

    /// The unit's `PreGain` range (dB).
    static let preGainRange: ClosedRange<Float> = -40 ... 40

    private let lock = NSLock()
    private var nextObserver: (any AudioEngineObserver)?
    private var gainDb: Float = 0
    private var unit: AVAudioUnitEffect?

    var next: (any AudioEngineObserver)? {
        get { lock.withLock { nextObserver } }
        set { lock.withLock { nextObserver = newValue } }
    }

    /// A linear gain (1 = unchanged) as the limiter's `PreGain`.
    static func preGainDb(forLinear gain: Double) -> Float {
        guard gain.isFinite, gain > 0 else { return preGainRange.lowerBound }
        return min(preGainRange.upperBound, max(preGainRange.lowerBound, Float(20 * log10(gain))))
    }

    func setGain(_ gain: Double) {
        let db = Self.preGainDb(forLinear: gain)
        let unit = lock.withLock { () -> AVAudioUnitEffect? in
            gainDb = db
            return self.unit
        }
        if let unit { Self.apply(db, to: unit) }
    }

    private static func apply(_ db: Float, to unit: AVAudioUnitEffect) {
        AudioUnitSetParameter(unit.audioUnit, AudioUnitParameterID(kLimiterParam_PreGain), kAudioUnitScope_Global, 0, db, 0)
    }

    /// Puts the limiter between whatever feeds the output node and the output node, once per engine (again when
    /// something connected the output afresh).
    private func insert(into engine: AVAudioEngine) {
        let output = engine.outputNode
        guard let feed = engine.inputConnectionPoint(for: output, inputBus: 0), let source = feed.node else { return }
        let existing = lock.withLock { unit }
        if let existing, source === existing { return }
        let limiter: AVAudioUnitEffect
        if let existing, existing.engine === engine {
            limiter = existing
        } else {
            let description = AudioComponentDescription(componentType: kAudioUnitType_Effect,
                                                        componentSubType: kAudioUnitSubType_PeakLimiter,
                                                        componentManufacturer: kAudioUnitManufacturer_Apple,
                                                        componentFlags: 0, componentFlagsMask: 0)
            limiter = AVAudioUnitEffect(audioComponentDescription: description)
            engine.attach(limiter)
        }
        let format = source.outputFormat(forBus: feed.bus)
        engine.connect(source, to: limiter, fromBus: feed.bus, toBus: 0, format: format)
        engine.connect(limiter, to: output, fromBus: 0, toBus: 0, format: format)
        let db = lock.withLock { () -> Float in
            unit = limiter
            return gainDb
        }
        Self.apply(db, to: limiter)
    }

    func engineWillStart(_ engine: AVAudioEngine, isPlayoutEnabled: Bool, isRecordingEnabled: Bool) -> Int {
        if isPlayoutEnabled, !engine.isInManualRenderingMode { insert(into: engine) }
        return next?.engineWillStart(engine, isPlayoutEnabled: isPlayoutEnabled, isRecordingEnabled: isRecordingEnabled) ?? 0
    }

    func engineWillRelease(_ engine: AVAudioEngine) -> Int {
        // the engine goes with its graph: the next one gets its own limiter
        lock.withLock {
            unit = nil
        }
        return next?.engineWillRelease(engine) ?? 0
    }
}
#endif
