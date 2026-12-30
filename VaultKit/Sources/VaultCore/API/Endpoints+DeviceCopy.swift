import Foundation

/// A device copy: an MP4 the server makes from a video file for offline
/// playback (`internal/media/devicecopy_jobs.go` CopyStatus).
public struct CopyStatus: Codable, Sendable, Hashable {
    public enum State: String, Codable, Sendable {
        case queued, running, ready, failed
    }

    /// 16 hex digits.
    public var id: String
    public var state: State
    /// 0…1
    public var progress: Double
    /// Bytes, once ready.
    public var size: Int64
    public var fileId: Int64
    /// The server's (Russian) message of a failed copy.
    public var error: String?
    /// What the copy is made at («Авто» resolves to original at home).
    public var quality: QualityInfo?

    public init(id: String, state: State, progress: Double, size: Int64, fileId: Int64, error: String? = nil, quality: QualityInfo? = nil) {
        self.id = id
        self.state = state
        self.progress = progress
        self.size = size
        self.fileId = fileId
        self.error = error
        self.quality = quality
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        state = try c.decode(State.self, forKey: .state)
        progress = try c.decodeIfPresent(Double.self, forKey: .progress) ?? 0
        size = try c.decodeIfPresent(Int64.self, forKey: .size) ?? 0
        fileId = try c.decodeIfPresent(Int64.self, forKey: .fileId) ?? 0
        error = try c.text(.error)
        quality = try c.decodeIfPresent(QualityInfo.self, forKey: .quality)
    }
}

/// `POST /api/device-copies` body; a nil audio index (or source) is left
/// out. `audioSrc` names an external track (2000+) as `PlayRequest` does.
/// `caps`: what the app plays; with `hevc` among its codecs a re-encoded
/// copy may be HEVC (the server's hardware and settings permitting).
/// `audio`: the tracks the copy carries, in order (the first plays by
/// default); left out when empty (the server's choice). An older server
/// ignores it and makes the copy it always made.
struct DeviceCopyRequest: Encodable, Sendable {
    var fileId: Int64
    var quality: String
    var audioIndex: Int?
    var audioSrc: String?
    var audio: [CopyAudioRef]?
    var caps: ClientCaps? = PlayCaps.apple(av1: false)
}

extension APIClient {
    /// `POST /api/device-copies`: 202 queued/running, 200 ready. 429 when the
    /// profile has too many copies in the queue, 507 when the server disk is full.
    /// No audio index: the server's choice (the cleaned version of the default
    /// track for a profile that prefers it).
    public func requestDeviceCopy(fileId: Int64, quality: String, audioIndex: Int?, audioSrc: String? = nil,
                                  audio: [CopyAudioRef] = []) async throws -> CopyStatus {
        try await send("POST", "/api/device-copies",
                       body: DeviceCopyRequest(fileId: fileId, quality: quality, audioIndex: audioIndex, audioSrc: audioSrc,
                                               audio: audio.isEmpty ? nil : audio))
    }

    /// `GET /api/device-copies/options`: the audio tracks a copy of the file
    /// at `quality` may carry, with their sizes. nil from a server that has
    /// no such list (older than multi-track copies: 404, 405): the download
    /// then works as before, with no choice of tracks.
    public func deviceCopyOptions(fileId: Int64, quality: String) async throws -> CopyOptions? {
        do {
            return try await get("/api/device-copies/options",
                                 query: [URLQueryItem(name: "fileId", value: "\(fileId)"), URLQueryItem(name: "quality", value: quality)])
        } catch APIError.notFound {
            return nil
        } catch APIError.server(status: 405, _) {
            return nil
        } catch APIError.decoding {
            // an old server read "options" as a copy id and answered with something else
            return nil
        }
    }

    /// `GET /api/device-copies/{id}`.
    public func deviceCopy(id: String) async throws -> CopyStatus {
        try await get("/api/device-copies/\(Self.copySegment(id))")
    }

    /// The path the download engine fetches the finished MP4 from.
    public static func deviceCopyFilePath(id: String) -> String {
        "/api/device-copies/\(copySegment(id))/file"
    }

    /// A copy id as one path segment (ids are hex; this keeps a stray `/` out).
    static func copySegment(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? s
    }
}
