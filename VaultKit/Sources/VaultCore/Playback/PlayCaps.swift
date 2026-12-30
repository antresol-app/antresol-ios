import Foundation

/// What a client can play, sent with `POST /api/play/{fileId}`
/// (`media.ClientCaps`: the server decodes the names case-insensitively,
/// `hevcNeedsHvc1` by its json tag).
public struct ClientCaps: Codable, Sendable, Hashable {
    public var videoCodecs: [String]
    public var audioCodecs: [String]
    public var containers: [String]
    public var maxHeight: Int?
    public var maxBitrate: Int64?
    /// AVPlayer plays HEVC only with the `hvc1` sample entry; with this flag
    /// the server remuxes other HEVC files instead of serving them direct.
    public var hevcNeedsHvc1: Bool

    public init(videoCodecs: [String], audioCodecs: [String], containers: [String], maxHeight: Int? = nil,
                maxBitrate: Int64? = nil, hevcNeedsHvc1: Bool) {
        self.videoCodecs = videoCodecs
        self.audioCodecs = audioCodecs
        self.containers = containers
        self.maxHeight = maxHeight
        self.maxBitrate = maxBitrate
        self.hevcNeedsHvc1 = hevcNeedsHvc1
    }
}

/// The app's playback capabilities.
public enum PlayCaps {
    /// AVPlayer: MP4/MOV only (never Matroska or WebM), no Opus or FLAC in a
    /// video. `av1` when the device decodes AV1 in hardware (the caller asks
    /// VideoToolbox; VaultCore does not import it).
    public static func apple(av1: Bool) -> ClientCaps {
        ClientCaps(
            videoCodecs: av1 ? ["h264", "hevc", "av1"] : ["h264", "hevc"],
            audioCodecs: ["aac", "mp3", "ac3", "eac3", "alac"],
            containers: ["mp4", "mov"],
            hevcNeedsHvc1: true
        )
    }
}
