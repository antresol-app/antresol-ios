import Foundation

/// The stream URLs of music and audiobooks (server path + query; the caller
/// puts them on the active address and adds `mk`).
///
/// - `accept`: what AVPlayer plays as is; anything else is transcoded.
/// - `maxBitRate=0`: a download wants the original even away from home
///   (without it a remote client gets «Музыка вне дома»).
/// - `t`: a transcode starts this many seconds into the track (a direct file
///   ignores it and seeks with Range instead).
public enum AudioURL {
    public static let accept = "aac,alac,mp3,flac"

    /// `/api/tracks/{id}/stream`.
    public static func track(id: Int64, download: Bool, startSec: Double? = nil) -> (path: String, query: [URLQueryItem]) {
        ("/api/tracks/\(id)/stream", query(download: download, startSec: startSec))
    }

    /// `/api/audio/{fileId}`: an audiobook part.
    public static func audiobookPart(fileId: Int64, download: Bool, startSec: Double? = nil) -> (path: String, query: [URLQueryItem]) {
        ("/api/audio/\(fileId)", query(download: download, startSec: startSec))
    }

    private static func query(download: Bool, startSec: Double?) -> [URLQueryItem] {
        var q = [URLQueryItem(name: "accept", value: accept)]
        if download { q.append(URLQueryItem(name: "maxBitRate", value: "0")) }
        if let startSec, startSec > 0 { q.append(URLQueryItem(name: "t", value: seconds(startSec))) }
        return q
    }

    /// Whole seconds as "95", otherwise up to milliseconds ("12.346").
    static func seconds(_ value: Double) -> String {
        let ms = (value * 1000).rounded()
        if ms.truncatingRemainder(dividingBy: 1000) == 0 { return String(Int64(ms / 1000)) }
        var s = String(format: "%.3f", ms / 1000)
        while s.hasSuffix("0") { s.removeLast() }
        return s
    }
}
