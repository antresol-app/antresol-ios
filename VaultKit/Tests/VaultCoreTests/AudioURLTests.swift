import Foundation
import Testing
@testable import VaultCore

@Suite struct AudioURLTests {
    private func dict(_ q: [URLQueryItem]) -> [String: String] {
        Dictionary(uniqueKeysWithValues: q.map { ($0.name, $0.value ?? "") })
    }

    @Test func audioURLStreamVsDownload() {
        let stream = AudioURL.track(id: 10, download: false)
        #expect(stream.path == "/api/tracks/10/stream")
        #expect(dict(stream.query) == ["accept": "aac,alac,mp3,flac"])

        let download = AudioURL.track(id: 10, download: true)
        #expect(download.path == "/api/tracks/10/stream")
        #expect(dict(download.query) == ["accept": "aac,alac,mp3,flac", "maxBitRate": "0"])

        let from = AudioURL.track(id: 10, download: false, startSec: 95)
        #expect(dict(from.query) == ["accept": "aac,alac,mp3,flac", "t": "95"])
        #expect(dict(AudioURL.track(id: 10, download: false, startSec: 12.3456).query)["t"] == "12.346")

        let part = AudioURL.audiobookPart(fileId: 12, download: false, startSec: nil)
        #expect(part.path == "/api/audio/12")
        #expect(dict(part.query) == ["accept": "aac,alac,mp3,flac"])
        let partDownload = AudioURL.audiobookPart(fileId: 12, download: true, startSec: 4.5)
        #expect(dict(partDownload.query) == ["accept": "aac,alac,mp3,flac", "maxBitRate": "0", "t": "4.5"])
    }
}

@Suite struct AudioSourceTests {
    private func track(cue: Bool = false, lossless: Bool = false) throws -> TrackDTO {
        var t = try #require(try APIClient.decoder.decode(AlbumDetail.self, from: fixture("album")).tracks.first)
        t.cue = cue
        t.lossless = lossless
        return t
    }

    /// The captured headers of a transcoded Range probe.
    private func capturedHeaders() throws -> [String: String] {
        var headers: [String: String] = [:]
        for line in try fixtureText("track-transcoded-headers", ext: "txt").split(separator: "\n") {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[String(line[..<colon])] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        return headers
    }

    @Test func transcodedDetection() throws {
        #expect(AudioSource.kind(for: try track(cue: true), remote: false, probeHeaders: nil) == .transcoded)
        #expect(AudioSource.kind(for: try track(lossless: true), remote: true, probeHeaders: nil) == .transcoded)
        #expect(AudioSource.kind(for: try track(lossless: true), remote: false, probeHeaders: nil) == .direct)
        #expect(AudioSource.kind(for: try track(), remote: true, probeHeaders: nil) == .direct)
        let probed = try capturedHeaders()
        #expect(probed["X-Vault-Transcode"] == "1")
        #expect(AudioSource.kind(for: try track(), remote: false, probeHeaders: probed) == .transcoded)
        // header names are case-insensitive
        #expect(AudioSource.kind(for: try track(), remote: false, probeHeaders: ["x-vault-transcode": "1"]) == .transcoded)
        #expect(AudioSource.kind(for: try track(), remote: false, probeHeaders: ["Accept-Ranges": "bytes", "Content-Length": "2"]) == .direct)
        // only an undecided track is probed
        #expect(AudioSource.needsProbe(try track(), remote: false))
        #expect(!AudioSource.needsProbe(try track(cue: true), remote: false))
        #expect(!AudioSource.needsProbe(try track(lossless: true), remote: true))
    }

    @Test func probeReadsHeadersOfARangeRequest() async throws {
        let h = StubClient { req in
            #expect(req.header("Range") == "bytes=0-1")
            #expect(req.header("Authorization") == nil)
            return .respond(.data(Data("ab".utf8), status: 200, headers: ["X-Vault-Transcode": "1", "Accept-Ranges": "none"]))
        }
        let result = await AudioSource.probe(h.base.appending(path: "/api/tracks/10/stream"), session: Stub.session())
        #expect(result.status == 200)
        #expect(result.isDefinitive)
        #expect(AudioSource.isTranscode(result.headers))
        let failing = StubClient { _ in .fail(URLError(.notConnectedToInternet)) }
        let none = await AudioSource.probe(failing.base.appending(path: "/x"), session: Stub.session())
        #expect(none == .unreachable)
        #expect(!none.isDefinitive && none.isTransient)
    }

    @Test func probeResultStatuses() {
        // a busy server drops the transcode headers before its 503: not a verdict
        let busy = ProbeResult.answer(status: 503, headers: ["Retry-After": "2"])
        #expect(!busy.isDefinitive)
        #expect(busy.isTransient)
        #expect(busy.retryAfter == 2)
        #expect(busy.authError == nil)
        #expect(ProbeResult.answer(status: 206, headers: [:]).isDefinitive)
        #expect(!ProbeResult.answer(status: 404, headers: [:]).isTransient)
        #expect(ProbeResult.answer(status: 401, headers: [:]).authError == .unauthorized(nil))
        let away = ProbeResult.answer(status: 403, headers: ["X-Vault-Error": "remote-passwordless"])
        #expect(away.authError == .forbidden(nil, remotePasswordless: true))
        #expect(!away.isDefinitive)
    }
}
