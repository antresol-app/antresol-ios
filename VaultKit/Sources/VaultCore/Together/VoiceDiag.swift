import Foundation

// The voice's diagnostics (`POST /api/me/together/{id}/diag`; the server logs one line per report): every few
// seconds in the room the device tells what its audio and the room's connection look like (the audio route and its
// latencies, the jitter buffer, the playout, the loss, the round trip), so a delay heard in a real test can be
// placed afterwards. Nothing in it names anybody. The voice SDK fills it (VaultVoice); the arithmetic is here, tested.

/// One incoming voice over the report's window: the means of the jitter buffer's delay and target (ms), the
/// estimated mouth-to-ear (the sender's clock: now minus estimatedPlayoutTimestamp), and the running counts.
public struct TogetherVoiceDiagIn: Codable, Sendable, Equatable {
    public var jbMs: Double?
    public var jbTargetMs: Double?
    public var playoutMs: Double?
    public var e2eMs: Double?
    public var lost: Double?
    public var concealed: Double?
    public var samples: Double?
    public var emitted: Double?

    public init(jbMs: Double? = nil, jbTargetMs: Double? = nil, playoutMs: Double? = nil, e2eMs: Double? = nil,
                lost: Double? = nil, concealed: Double? = nil, samples: Double? = nil, emitted: Double? = nil) {
        self.jbMs = jbMs
        self.jbTargetMs = jbTargetMs
        self.playoutMs = playoutMs
        self.e2eMs = e2eMs
        self.lost = lost
        self.concealed = concealed
        self.samples = samples
        self.emitted = emitted
    }
}

/// A report, as the server takes it (internal/api/together_diag.go in the core). `in`/`out`: the audio route's port
/// types; `mode`: the audio session's mode; `echoIn`: `prefersEchoCancelledInput`; `echoOn`:
/// `isEchoCancelledInputEnabled` (off on a headset route); `erl`/`erle`: the echo canceller's return loss and its
/// enhancement (dB, the microphone's media source); `vp`: the platform voice
/// processing (on, off, bypassed); `cand`/`proto`/`rttMs`: the selected candidate pair; `outPackets`/`outRttMs`:
/// the microphone's sender.
public struct TogetherVoiceDiag: Codable, Sendable, Equatable {
    public var platform = "ios"
    public var `in`: String?
    public var out: String?
    public var mode: String?
    public var vp: String?
    public var cand: String?
    public var proto: String?
    public var echoIn: Bool?
    public var echoOn: Bool?
    public var erl: Double?
    public var erle: Double?
    public var rate: Double?
    /// The sample rates the voice engine's output and input were connected at (a graph left at an old route's rate
    /// differs from `rate`).
    public var engOutRate: Double?
    public var engInRate: Double?
    public var ioMs: Double?
    public var inLatMs: Double?
    public var outLatMs: Double?
    public var rttMs: Double?
    public var outPackets: Double?
    public var outRttMs: Double?
    public var voices: [TogetherVoiceDiagIn] = []

    public init() {}

    /// How often a report goes.
    public static let every: Duration = .seconds(5)
    /// The most incoming voices a report describes (the server's limit: four profiles, three others).
    public static let maxVoices = 3

    /// A word the server takes (a port type, a mode, a candidate type): up to 40 of [A-Za-z0-9._-]; nil otherwise.
    public static func word(_ s: String?) -> String? {
        guard let s, !s.isEmpty, s.count <= 40,
              s.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) && $0.isASCII || "._-".unicodeScalars.contains($0) })
        else { return nil }
        return s
    }

    /// Seconds as milliseconds rounded to 0.1; nil for none, a negative or a non-finite value.
    public static func ms(seconds: Double?) -> Double? {
        guard let s = seconds, s.isFinite, s >= 0 else { return nil }
        return (s * 10_000).rounded() / 10
    }
}

/// The running counters of one incoming voice's receiver (WebRTC `inbound-rtp`), as the stats give them.
public struct TogetherInboundCounters: Sendable, Equatable {
    /// Seconds summed over the emitted samples.
    public var jitterBufferDelay: Double
    public var jitterBufferTargetDelay: Double
    public var jitterBufferEmittedCount: Double
    public var packetsLost: Double?
    public var concealedSamples: Double?
    public var totalSamplesReceived: Double?
    /// NTP milliseconds (since 1900) of the sender's clock for what plays now.
    public var estimatedPlayoutTimestamp: Double?

    public init(jitterBufferDelay: Double, jitterBufferTargetDelay: Double, jitterBufferEmittedCount: Double,
                packetsLost: Double? = nil, concealedSamples: Double? = nil, totalSamplesReceived: Double? = nil,
                estimatedPlayoutTimestamp: Double? = nil) {
        self.jitterBufferDelay = jitterBufferDelay
        self.jitterBufferTargetDelay = jitterBufferTargetDelay
        self.jitterBufferEmittedCount = jitterBufferEmittedCount
        self.packetsLost = packetsLost
        self.concealedSamples = concealedSamples
        self.totalSamplesReceived = totalSamplesReceived
        self.estimatedPlayoutTimestamp = estimatedPlayoutTimestamp
    }

    /// Milliseconds between 1900 (the NTP epoch) and 1970.
    static let ntpUnixMs = 2_208_988_800_000.0

    /// The window since `previous` (nil: the whole call so far) as a report's voice; `nowMs` is this device's Unix
    /// clock in milliseconds.
    public func voice(since previous: TogetherInboundCounters?, nowMs: Double) -> TogetherVoiceDiagIn {
        let dEmitted = jitterBufferEmittedCount - (previous?.jitterBufferEmittedCount ?? 0)
        func mean(_ now: Double, _ before: Double?) -> Double? {
            guard dEmitted > 0 else { return nil }
            return TogetherVoiceDiag.ms(seconds: (now - (before ?? 0)) / dEmitted)
        }
        var e2e: Double?
        if let est = estimatedPlayoutTimestamp, est > 0, est.isFinite {
            // the NTP epoch per the spec; one in Unix time is taken as it is
            let d = nowMs + (est > Self.ntpUnixMs ? Self.ntpUnixMs : 0) - est
            if abs(d) <= 600_000 { e2e = d.rounded() }
        }
        return TogetherVoiceDiagIn(jbMs: mean(jitterBufferDelay, previous?.jitterBufferDelay),
                                   jbTargetMs: mean(jitterBufferTargetDelay, previous?.jitterBufferTargetDelay),
                                   e2eMs: e2e, lost: packetsLost, concealed: concealedSamples,
                                   samples: totalSamplesReceived, emitted: jitterBufferEmittedCount)
    }
}

/// The RTP streams of one track's stats report, as far as the diagnostics need them: the `kind` and the counter
/// that says the stream is alive (packets sent by a sender, samples emitted by a receiver). A report can hold more
/// than one stream of a kind (a sender or a receiver that was set up again keeps its old entry, with counters that
/// stopped), and the order of its entries is not defined, so the first one is not the one in use.
public struct TogetherRtpStream: Sendable, Equatable, Codable {
    public var kind: String?
    public var counter: Double?

    public init(kind: String?, counter: Double?) {
        self.kind = kind
        self.counter = counter
    }

    /// The audio stream a report is about: of the audio ones (and those whose kind the stats left out, when there is
    /// no audio one) the one that has counted most; the first of equals; nil for none.
    public static func liveAudio(_ streams: [TogetherRtpStream]) -> Int? {
        let audio = streams.indices.filter { streams[$0].kind == "audio" }
        let pool = audio.isEmpty ? Array(streams.indices.filter { streams[$0].kind == nil }) : audio
        return pool.max { (streams[$0].counter ?? -1) < (streams[$1].counter ?? -1) }
            .flatMap { best in pool.first { (streams[$0].counter ?? -1) == (streams[best].counter ?? -1) } }
    }
}
