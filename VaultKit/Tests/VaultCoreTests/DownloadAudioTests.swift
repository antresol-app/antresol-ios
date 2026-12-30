import Foundation
import Testing
@testable import VaultCore

/// A client on a unique stub host (as APIClientTests' own).
private struct AudioHarness {
    let client: APIClient
    let stub: Stub

    init(_ handler: @escaping @Sendable (Stub.Seen) -> Stub.Outcome) {
        let host = Stub.host()
        stub = Stub(handler)
        Stub.register(stub, host: host)
        let resolver = AddressResolver(addresses: [URL(string: "http://\(host):8420")!], probe: { _ in nil })
        client = APIClient(resolver: resolver, token: "tok", session: Stub.session(), plainSession: Stub.session())
    }
}

/// Which voice-overs a downloaded video carries: the rules of the modes, a
/// series' own choice matched across its episodes, the request, an older
/// server without the list of tracks.
@Suite struct DownloadAudioTests {
    /// An episode's tracks: the original, a dub, the profile's usual studio, its cleaned version.
    static func episode(shift: Int = 0) -> [CopyAudioOption] {
        [CopyAudioOption(index: 1 + shift, codec: "ac3", channels: 6, lang: "eng", title: "Original", bytes: 50, original: true),
         CopyAudioOption(index: 2 + shift, codec: "ac3", channels: 6, lang: "rus", title: "Дубляж", bytes: 40),
         CopyAudioOption(index: 3 + shift, codec: "aac", channels: 2, lang: "rus", title: "Студия", bytes: 30, preferred: true),
         CopyAudioOption(index: 2000, src: "c\(shift)", external: true, kind: "cleaned", lang: "rus", title: "Студия — очищенная", bytes: 20)]
    }

    @Test func usualIsThePreferredAndTheOriginalPreferredFirst() {
        let t = DownloadAudio.tracks(for: .usual, in: Self.episode())
        #expect(t.map(\.title) == ["Студия", "Original"])
        // asking falls back to the same pair (a download nobody is asked about)
        #expect(DownloadAudio.tracks(for: .ask, in: Self.episode()).map(\.title) == ["Студия", "Original"])
    }

    @Test func usualDeduplicatesATrackThatIsBoth() {
        var o = Self.episode()
        o[0].preferred = true
        o[2].preferred = false
        #expect(DownloadAudio.tracks(for: .usual, in: o).map(\.title) == ["Original"])
    }

    @Test func usualWithoutPreferredTakesTheOriginalElseTheFirst() {
        var o = Self.episode()
        o[2].preferred = false
        #expect(DownloadAudio.tracks(for: .usual, in: o).map(\.title) == ["Original"])
        o[0].original = false
        #expect(DownloadAudio.tracks(for: .usual, in: o).map(\.title) == ["Original"]) // the first, the server's own
        // no original known: the preferred alone
        var p = Self.episode()
        p[0].original = false
        #expect(DownloadAudio.tracks(for: .usual, in: p).map(\.title) == ["Студия"])
    }

    @Test func allIsEveryTrackPreferredFirst() {
        #expect(DownloadAudio.tracks(for: .all, in: Self.episode()).map(\.title) == ["Студия", "Original", "Дубляж", "Студия — очищенная"])
    }

    /// The choice made on one episode finds the same voices in another, whose tracks have other indexes.
    @Test func picksMatchAcrossEpisodesByLanguageAndName() {
        let picks = [AudioPick(lang: "rus", title: "Дубляж"), AudioPick(lang: "eng", title: "original")]
        let other = DownloadAudio.tracks(for: picks, mode: .usual, in: Self.episode(shift: 10))
        #expect(other.map(\.index) == [11, 12]) // file order (no preferred among them)
        #expect(other.map(\.ref) == [CopyAudioRef(index: 11), CopyAudioRef(index: 12)])
        // the usual one picked goes first
        let withUsual = DownloadAudio.tracks(for: [AudioPick(lang: "eng", title: "Original"), AudioPick(lang: "rus", title: "Студия")],
                                             mode: .all, in: Self.episode(shift: 5))
        #expect(withUsual.map(\.title) == ["Студия", "Original"])
        // an external track is named by its src
        let cleaned = DownloadAudio.tracks(for: [AudioPick(lang: "rus", title: "Студия — очищенная")], mode: .usual, in: Self.episode(shift: 3))
        #expect(cleaned.map(\.ref) == [CopyAudioRef(src: "c3")])
    }

    @Test func picksWithNoMatchFallBackToTheMode() {
        let picks = [AudioPick(lang: "rus", title: "Другая студия")]
        #expect(DownloadAudio.tracks(for: picks, mode: .usual, in: Self.episode()).map(\.title) == ["Студия", "Original"])
        #expect(DownloadAudio.tracks(for: picks, mode: .all, in: Self.episode()).count == 4)
        #expect(DownloadAudio.tracks(for: [], mode: .usual, in: Self.episode()).map(\.title) == ["Студия", "Original"])
    }

    @Test func modeAndTitleChoicesLiveInDefaults() {
        let d = UserDefaults(suiteName: UUID().uuidString)!
        #expect(DownloadAudio.mode(d) == .usual)
        DownloadAudio.setMode(.ask, d)
        #expect(DownloadAudio.mode(d) == .ask)
        let scope = DownloadAudio.scope(of: DownloadKey(kind: .episode, id: 7), group: EpisodeGroup(seriesId: 4, seriesTitle: "S", season: 1, episode: 2))
        #expect(scope == DownloadAudio.seriesScope(4))
        #expect(DownloadAudio.scope(of: DownloadKey(kind: .movie, id: 9), group: nil) == "movie-9")
        #expect(DownloadAudio.titleChoice(scope, d) == nil)
        DownloadAudio.setTitleChoice([AudioPick(lang: "rus", title: "Дубляж")], for: scope, d)
        #expect(DownloadAudio.titleChoice(scope, d) == [AudioPick(lang: "rus", title: "Дубляж")])
        DownloadAudio.setTitleChoice(nil, for: scope, d)
        #expect(DownloadAudio.titleChoice(scope, d) == nil)
    }

    /// `audio` is an ordered list of `{"index"}` / `{"src"}`; empty: left out (an older server's request).
    @Test func requestEncodesTheAudioList() throws {
        let body = DeviceCopyRequest(fileId: 5, quality: "720", audio: [CopyAudioRef(index: 3), CopyAudioRef(src: "a6eb"), CopyAudioRef(index: 1)])
        let json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(body)) as? [String: Any])
        let audio = try #require(json["audio"] as? [[String: Any]])
        #expect(audio.count == 3)
        #expect(audio[0]["index"] as? Int == 3 && audio[0]["src"] == nil)
        #expect(audio[1]["src"] as? String == "a6eb" && audio[1]["index"] == nil)
        #expect(audio[2]["index"] as? Int == 1)
        #expect(json["audioIndex"] == nil)
        let plain = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(DeviceCopyRequest(fileId: 5, quality: "auto"))) as? [String: Any])
        #expect(plain["audio"] == nil)
    }

    @Test func clientSendsTheAudioListAndReadsOptions() async throws {
        let options = #"""
        {"fileId":7,"durationMs":7200000,"quality":{"selected":"auto","applied":"1080","remote":true},
         "video":{"copy":false,"height":1080,"bytes":7200000000},
         "audio":[{"index":1,"codec":"ac3","channels":6,"lang":"eng","title":"Original","copy":true,"bytes":576000000,"preferred":false,"original":true},
                  {"index":2000,"src":"a6ebe379","external":true,"kind":"cleaned","codec":"ac3","channels":6,"lang":"rus","title":"Студия","copy":true,"bytes":403200000,"preferred":true,"original":false}]}
        """#
        let h = AudioHarness { req in
            req.path == "/api/device-copies/options"
                ? .respond(.json(options))
                : .respond(.json(#"{"id":"c1","state":"queued","progress":0,"size":0,"fileId":7}"#, status: 202))
        }
        let o = try #require(try await h.client.deviceCopyOptions(fileId: 7, quality: "auto"))
        #expect(o.video.bytes == 7_200_000_000 && o.quality?.applied == "1080")
        #expect(o.audio.map(\.ref) == [CopyAudioRef(index: 1), CopyAudioRef(src: "a6ebe379")])
        #expect(o.audio[1].isCleaned && o.audio[1].preferred && o.audio[0].original)
        #expect(o.bytes(with: o.audio) == 7_200_000_000 + 576_000_000 + 403_200_000)
        let q = try #require(h.stub.requests.first?.url.query)
        #expect(q.contains("fileId=7") && q.contains("quality=auto"))
        _ = try await h.client.requestDeviceCopy(fileId: 7, quality: "auto", audioIndex: nil, audio: o.audio.map(\.ref))
        let body = try #require(h.stub.requests.last?.body.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any])
        #expect((body["audio"] as? [[String: Any]])?.count == 2)
    }

    /// An older server has no list: 404 (it reads "options" as a copy id) is "no choice", not an error.
    @Test func serverWithoutOptionsAnswersNil() async throws {
        let h = AudioHarness { _ in .respond(.json(#"{"error":"Не найдено"}"#, status: 404)) }
        #expect(try await h.client.deviceCopyOptions(fileId: 7, quality: "auto") == nil)
        let g = AudioHarness { _ in .respond(.json(#"{"error":"Method Not Allowed"}"#, status: 405)) }
        #expect(try await g.client.deviceCopyOptions(fileId: 7, quality: "auto") == nil)
    }
}

/// The engine asks for the tracks the rules pick, keeps them for a re-prepare and for the player's names.
@Suite struct DownloadEngineAudioTests {
    typealias Harness = DownloadEngineTests.Harness

    static func options(shift: Int = 0) -> CopyOptions {
        CopyOptions(video: CopyOptions.Video(bytes: 1000), audio: DownloadAudioTests.episode(shift: shift))
    }

    private func save(_ h: Harness, _ movie: ItemDetail, audio: [AudioPick]? = nil, group: EpisodeGroup? = nil) async throws {
        let key = DownloadKey(kind: group == nil ? .movie : .episode, id: movie.id)
        await h.engine.save(DownloadRequest(key: key, title: "Fixture One", subtitle: "", poster: nil, quality: "auto", group: group, audio: audio),
                            detail: .video(movie, copies: [:]), detailJSON: try fixture("item-movie"), account: h.account)
    }

    private static func ready(_ id: Int64, _ n: Int) -> [CopyStatus] {
        [CopyStatus(id: n == 1 ? "aaaaaaaaaaaaaaaa" : "bbbbbbbbbbbbbbbb", state: .ready, progress: 1, size: 1000, fileId: id)]
    }

    @Test func usualModeAsksForThePreferredAndTheOriginal() async throws {
        let movie: ItemDetail = try APIClient.decoder.decode(ItemDetail.self, from: try fixture("item-movie"))
        let fileId = try #require(movie.files.first?.id)
        let preparer = FakePreparer(options: { _ in Self.options() }, Self.ready)
        let h = try await Harness(preparer: preparer)
        try await save(h, movie)
        #expect(await eventually { h.transport.started.contains { $0.path == "/api/device-copies/aaaaaaaaaaaaaaaa/file" } })
        #expect(preparer.audio[fileId] == [CopyAudioRef(index: 3), CopyAudioRef(index: 1)])
        let entry = try #require(await h.entry(DownloadKey(kind: .movie, id: movie.id)))
        #expect(entry.audioTracks?.map(\.title) == ["Студия", "Original"])
        #expect(entry.fileAudio == [FileAudio(fileId: fileId, audio: [CopyAudioRef(index: 3), CopyAudioRef(index: 1)])])
    }

    @Test func allModeAndAReprepareAskForTheSameTracks() async throws {
        let movie: ItemDetail = try APIClient.decoder.decode(ItemDetail.self, from: try fixture("item-movie"))
        let fileId = try #require(movie.files.first?.id)
        let preparer = FakePreparer(options: { _ in Self.options() }, Self.ready)
        let h = try await Harness(preparer: preparer)
        DownloadAudio.setMode(.all, h.defaults)
        try await save(h, movie)
        let all = [CopyAudioRef(index: 3), CopyAudioRef(index: 1), CopyAudioRef(index: 2), CopyAudioRef(src: "c0")]
        #expect(await eventually { h.transport.started.contains { $0.path == "/api/device-copies/aaaaaaaaaaaaaaaa/file" } })
        #expect(preparer.audio[fileId] == all)
        // the copy is gone: asked for again with the same tracks, even after the setting changed
        DownloadAudio.setMode(.usual, h.defaults)
        let video = try #require(h.transport.started.first { $0.path.hasPrefix("/api/device-copies/") })
        try h.transport.finish(video, status: 404, type: "application/json", root: h.root)
        #expect(await eventually { h.transport.started.contains { $0.path == "/api/device-copies/bbbbbbbbbbbbbbbb/file" } })
        #expect(preparer.prepared == [fileId, fileId])
        #expect(preparer.audio[fileId] == all)
    }

    /// A series' own choice (made on one episode) applies to another episode, matched by language and name.
    @Test func seriesChoiceAppliesToAnotherEpisode() async throws {
        let movie: ItemDetail = try APIClient.decoder.decode(ItemDetail.self, from: try fixture("item-movie"))
        let fileId = try #require(movie.files.first?.id)
        let preparer = FakePreparer(options: { _ in Self.options(shift: 20) }, Self.ready)
        let h = try await Harness(preparer: preparer)
        DownloadAudio.setTitleChoice([AudioPick(lang: "rus", title: "Дубляж"), AudioPick(lang: "rus", title: "Студия — очищенная")],
                                     for: DownloadAudio.seriesScope(4), h.defaults)
        try await save(h, movie, group: EpisodeGroup(seriesId: 4, seriesTitle: "Show", season: 1, episode: 3))
        #expect(await eventually { preparer.audio[fileId] != nil })
        #expect(preparer.audio[fileId] == [CopyAudioRef(index: 22), CopyAudioRef(src: "c20")])
    }

    /// Picks made by hand («Спрашивать каждый раз») win over the series' choice, and stay on the entry.
    @Test func handPicksWinAndStayOnTheEntry() async throws {
        let movie: ItemDetail = try APIClient.decoder.decode(ItemDetail.self, from: try fixture("item-movie"))
        let fileId = try #require(movie.files.first?.id)
        let preparer = FakePreparer(options: { _ in Self.options() }, Self.ready)
        let h = try await Harness(preparer: preparer)
        DownloadAudio.setTitleChoice([AudioPick(lang: "rus", title: "Дубляж")], for: "movie-\(movie.id)", h.defaults)
        let picks = [AudioPick(lang: "eng", title: "Original")]
        try await save(h, movie, audio: picks)
        #expect(await eventually { preparer.audio[fileId] != nil })
        // one track that is not the usual one: named
        #expect(preparer.audio[fileId] == [CopyAudioRef(index: 1)])
        #expect(await h.entry(DownloadKey(kind: .movie, id: movie.id))?.audioPicks == picks)
    }

    /// An older server (no list of tracks), and a file with one track: the request names none, as before.
    @Test func noListOrOneTrackAsksForNone() async throws {
        let movie: ItemDetail = try APIClient.decoder.decode(ItemDetail.self, from: try fixture("item-movie"))
        let fileId = try #require(movie.files.first?.id)
        let old = FakePreparer(Self.ready)
        let h = try await Harness(preparer: old)
        try await save(h, movie)
        #expect(await eventually { h.transport.started.contains { $0.path == "/api/device-copies/aaaaaaaaaaaaaaaa/file" } })
        #expect(old.audio[fileId] == [])
        #expect(await h.entry(DownloadKey(kind: .movie, id: movie.id))?.fileAudio == nil)
        let one = FakePreparer(options: { _ in CopyOptions(audio: [DownloadAudioTests.episode()[2]]) }, Self.ready)
        let g = try await Harness(preparer: one)
        try await save(g, movie)
        #expect(await eventually { one.audio[fileId] != nil })
        #expect(one.audio[fileId] == [])
        // the usual track alone (no original known) is the copy the server always made
        var noOriginal = DownloadAudioTests.episode()
        noOriginal[0].original = false
        let tracks = noOriginal
        let usual = FakePreparer(options: { _ in CopyOptions(audio: tracks) }, Self.ready)
        let u = try await Harness(preparer: usual)
        try await save(u, movie)
        #expect(await eventually { usual.audio[fileId] != nil })
        #expect(usual.audio[fileId] == [])
        #expect(await u.entry(DownloadKey(kind: .movie, id: movie.id))?.audioTracks?.map(\.title) == ["Студия"])
    }

    /// The list of tracks cannot be read (a 5xx, no connection): the save fails as the copy's own request would,
    /// and no copy is asked for with the server's choice (other voice-overs than the ones picked).
    @Test func unreadableListFailsTheSaveInsteadOfTheServersChoice() async throws {
        let movie: ItemDetail = try APIClient.decoder.decode(ItemDetail.self, from: try fixture("item-movie"))
        let preparer = FakePreparer(options: { _ in Self.options() }, optionsError: APIError.server(status: 503, message: "busy"), Self.ready)
        let h = try await Harness(preparer: preparer)
        try await save(h, movie, audio: [AudioPick(lang: "eng", title: "Original")])
        let key = DownloadKey(kind: .movie, id: movie.id)
        #expect(await eventually { await h.entry(key)?.state == .failed })
        #expect(preparer.prepared.isEmpty)
        #expect(h.transport.started.isEmpty)
    }
}
