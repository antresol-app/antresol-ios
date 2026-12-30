import Foundation
import Testing
import VaultCore
@testable import VaultUI

/// «ТВ» external channels (an admin's M3U source): the player plays the
/// provider's stream itself with its headers, tries the fallbacks in order,
/// says once that the channel does not open, takes its voices from the
/// stream and keeps the pick per channel on the device.
@MainActor
@Suite(.serialized, .mediaCenter) struct LiveExternalTests {
    private let defaults = UserDefaults(suiteName: UUID().uuidString)!

    init() {
        // the profile's languages decide here (the device's system language comes first in the app)
        LiveTrackChoice.deviceLanguages = []
    }
    private let support = FileManager.default.temporaryDirectory.appending(path: "vault-tests-\(UUID().uuidString)")

    /// The captured own channels plus synthetic external ones (example.test hosts).
    private static func list() throws -> Data {
        var raw = try #require(try JSONSerialization.jsonObject(with: FakeServer.capture("channels")) as? [String: Any])
        var all = try #require(raw["channels"] as? [[String: Any]])
        let f = ISO8601DateFormatter()
        let now: [String: Any] = ["id": "x1-1", "itemId": 0, "kind": "external", "title": "Новости дня", "overview": "Описание.",
                                  "genres": ["Новости"], "start": f.string(from: Date().addingTimeInterval(-600)),
                                  "end": f.string(from: Date().addingTimeInterval(1200))]
        all.append(["id": 50, "number": 200, "name": "Внешний 1", "category": "Новости", "favorite": false, "external": true,
                    "logoUrl": "http://logo.example.test/1.png", "now": now,
                    "stream": ["url": "http://p1.example.test/live/a.m3u8", "userAgent": "Agent/1.0",
                               "unsupported": [],
                               "fallbacks": [
                                   ["url": "/api/channels/live/ext/50/1", "unsupported": []],
                                   ["url": "http://p3.example.test/c.m3u8", "unsupported": ["macos", "ios", "ipados", "tvos"]],
                                   ["url": "https://p4.example.test/d.m3u8", "referrer": "https://site.example.test/", "unsupported": ["web"]],
                               ]] as [String: Any]])
        all.append(["id": 51, "number": 201, "name": "Внешний 2", "category": "Новости", "external": true,
                    "stream": ["url": "http://p5.example.test/e.m3u8", "fallbacks": [], "unsupported": []]])
        all.append(["id": 52, "number": 202, "name": "Только веб", "category": "Новости", "external": true,
                    "stream": ["url": "http://p6.example.test/f.m3u8", "fallbacks": [], "unsupported": ["macos", "ios", "ipados", "tvos"]]])
        // the audio of these streams is one the device cannot decode: the server says so and
        // gives its relay (53: the primary, with the headers its playlist asked for, then a
        // direct fallback; 54: no relay to take, as on a server that has none)
        all.append(["id": 53, "number": 203, "name": "Внешний 3", "category": "Новости", "external": true,
                    "stream": ["url": "http://p7.example.test/live/g.m3u8", "userAgent": "Agent/2.0", "referrer": "https://site.example.test/",
                               "relay": "/api/channels/live/ext/53/0/relay", "remuxAudio": true, "unsupported": ["web"],
                               "fallbacks": [
                                   ["url": "http://p8.example.test/h.m3u8", "relay": "/api/channels/live/ext/53/1/relay", "unsupported": []],
                                   ["url": "http://p9.example.test/i.m3u8", "userAgent": "Agent/3.0",
                                    "relay": "/api/channels/live/ext/53/2/relay", "remuxAudio": true, "unsupported": ["web"]],
                               ]] as [String: Any]])
        all.append(["id": 54, "number": 204, "name": "Внешний 4", "category": "Новости", "external": true,
                    "stream": ["url": "http://p10.example.test/j.m3u8", "remuxAudio": true, "fallbacks": [], "unsupported": []]])
        // the server names the codec it converts: AC-3 this device decodes itself, so the provider's
        // address plays as it is (55: the primary), MP2 and a codec the server did not name go through
        // the relay (the fallbacks)
        all.append(["id": 55, "number": 205, "name": "Внешний 5", "category": "Новости", "external": true,
                    "stream": ["url": "http://p11.example.test/live/k.m3u8", "userAgent": "Agent/4.0",
                               "relay": "/api/channels/live/ext/55/0/relay", "remuxAudio": true, "audioCodec": "ac3", "unsupported": ["web"],
                               "fallbacks": [
                                   ["url": "http://p12.example.test/l.m3u8", "relay": "/api/channels/live/ext/55/1/relay",
                                    "remuxAudio": true, "audioCodec": "mp2", "unsupported": ["web"]],
                                   ["url": "http://p13.example.test/m.m3u8", "relay": "/api/channels/live/ext/55/2/relay",
                                    "remuxAudio": true, "unsupported": ["web"]],
                               ]] as [String: Any]])
        raw["channels"] = all
        return try JSONSerialization.data(withJSONObject: raw)
    }

    private func channels() throws -> [Channel] {
        try APIClient.decoder.decode(ChannelList.self, from: Self.list()).channels
    }

    private func signedIn(_ server: FakeServer, engine: FakeEngine) async throws -> AppModel {
        let m = AppModel(defaults: defaults, tokens: MemoryTokenStore(), session: FakeServer.session(),
                         plainSession: FakeServer.session(), supportDirectory: support)
        await m.connect(address: server.base)
        let profiles = try APIClient.decoder.decode([ProfileSummary].self, from: FakeServer.capture("profiles"))
        let admin = try #require(profiles.first { $0.hasPassword })
        await m.signIn(admin, password: "fixture-admin", deviceName: "iPhone")
        m.makePlayerEngine = { engine }
        server.route("POST /api/auth/media-key", body: Data(#"{"key":"mk-test","expiresAt":"2099-01-01T00:00:00Z"}"#.utf8))
        server.route("GET /api/channels", body: try Self.list())
        server.route("PUT /api/channels/last", status: 204, body: Data())
        for id in 1...6 {
            server.route("GET /api/channels/live/\(id)/index.m3u8", headers: ["Content-Type": "application/vnd.apple.mpegurl"],
                         body: Data("#EXTM3U\n".utf8))
        }
        return m
    }

    private func until(_ what: () -> Bool) async {
        await eventually { what() }
    }

    private func failLoad(_ engine: FakeEngine) {
        engine.status = .failed
        engine.onChange?(.status)
    }

    @Test func decodesExternalChannels() throws {
        let all = try channels()
        let x = try #require(all.first { $0.id == 50 })
        #expect(x.external && x.number == 200)
        let stream = try #require(x.stream)
        #expect(stream.primary.url == "http://p1.example.test/live/a.m3u8")
        #expect(stream.primary.headers == ["User-Agent": "Agent/1.0"])
        #expect(stream.fallbacks.count == 3 && stream.fallbacks[0].isServerPath && !stream.primary.isServerPath)
        #expect(stream.fallbacks[2].headers == ["Referer": "https://site.example.test/"])
        // own channels: no stream; programmes of an external guide have no item
        #expect(all.first { $0.id == 6 }?.external == false && all.first { $0.id == 6 }?.stream == nil)
        let p = try #require(x.now)
        #expect(p.itemId == 0 && p.poster == nil)
        // one numbered list: external rows sort in by number, zap walks into them
        let sorted = Channels.sorted(all)
        #expect(sorted.map(\.number) == sorted.map(\.number).sorted())
        #expect(Channels.neighbour(of: 6, step: 1, in: all)?.id == 50)
    }

    @Test func fallbackOrderSkipsWhatThisPlatformCannotPlay() throws {
        let all = try channels()
        let stream = try #require(all.first { $0.id == 50 }?.stream)
        let tags = ChannelStream.platformTags("ios")
        #expect(stream.playable(on: tags).map(\.url) == ["http://p1.example.test/live/a.m3u8", "/api/channels/live/ext/50/1",
                                                         "https://p4.example.test/d.m3u8"])
        #expect(stream.playable(on: ChannelStream.platformTags("web")).count == 3)
    }

    // A server that says nothing about the audio (an older one) changes nothing: every
    // source plays as given. One that does says it, with the relay it offers.
    @Test func theServersWordOnTheAudioIsDecodedAndAnOlderServerHasNone() throws {
        let all = try channels()
        let old = try #require(all.first { $0.id == 50 }?.stream)
        #expect(old.sources.allSatisfy { !$0.remuxAudio && $0.relay == nil })
        let tags = ChannelStream.platformTags("ios")
        #expect(old.playable(on: tags) == old.sources.filter { !$0.isUnsupported(on: tags) })
        let mended = try #require(all.first { $0.id == 53 }?.stream)
        #expect(mended.primary.remuxAudio && mended.primary.relay == "/api/channels/live/ext/53/0/relay")
        #expect(!mended.fallbacks[0].remuxAudio && mended.fallbacks[0].relay == "/api/channels/live/ext/53/1/relay")
    }

    // The sources the player tries: a stream whose audio the device cannot decode plays
    // through the server's relay (a server path, no header of its own: the relay sends the
    // source's), the rest, with a relay on offer too, as the provider gives them; a stream
    // flagged with no relay to take, as before.
    @Test func aStreamWithAnAudioTheDeviceCannotDecodePlaysThroughTheRelay() throws {
        let all = try channels()
        let tags = ChannelStream.platformTags("ios")
        let mended = try #require(all.first { $0.id == 53 }?.stream).playable(on: tags)
        #expect(mended.map(\.url) == ["/api/channels/live/ext/53/0/relay", "http://p8.example.test/h.m3u8", "/api/channels/live/ext/53/2/relay"])
        #expect(mended.map(\.isServerPath) == [true, false, true])
        #expect(mended[0].headers.isEmpty && mended[2].headers.isEmpty)
        #expect(mended[0].relay == nil && mended[1].relay == "/api/channels/live/ext/53/1/relay" && mended[2].relay == nil)
        // nothing the server can take the audio through: the provider's address, as given
        let flagged = try #require(all.first { $0.id == 54 }?.stream)
        #expect(flagged.playable(on: tags).map(\.url) == ["http://p10.example.test/j.m3u8"])
        // a source this platform cannot play is not turned into one that plays
        let blocked = StreamSource(url: "http://p.example.test/a.m3u8", unsupported: ["ios"], relay: "/api/channels/live/ext/9/0/relay", remuxAudio: true)
        #expect(ChannelStream(primary: blocked).playable(on: tags).isEmpty)
        // a relay is a path on the server, never another address
        for relay in ["http://elsewhere.example.test/relay", "//elsewhere.example.test/relay", "relay"] {
            let odd = StreamSource(url: "http://p.example.test/a.m3u8", relay: relay, remuxAudio: true)
            #expect(odd.playing == odd)
        }
        // a stream already turned into its relay stays as it is
        #expect(mended[0].playing == mended[0])
    }

    // The server says which codec it converts; the device decodes AAC, MP3, AC-3 and E-AC-3
    // itself and plays those as they are, and takes the relay for MP2, DTS, any other codec, and
    // a flagged stream whose codec the server did not name (an older server).
    @Test func aCodecTheDeviceDecodesPlaysAsItIsAndTheRestThroughTheRelay() throws {
        let all = try channels()
        let tags = ChannelStream.platformTags("ios")
        let stream = try #require(all.first { $0.id == 55 }?.stream)
        #expect(stream.primary.audioCodec == "ac3" && stream.fallbacks[0].audioCodec == "mp2" && stream.fallbacks[1].audioCodec == nil)
        #expect(try #require(all.first { $0.id == 53 }?.stream).primary.audioCodec == nil)
        let sources = stream.playable(on: tags)
        #expect(sources.map(\.url) == ["http://p11.example.test/live/k.m3u8", "/api/channels/live/ext/55/1/relay", "/api/channels/live/ext/55/2/relay"])
        #expect(sources[0].headers == ["User-Agent": "Agent/4.0"] && sources[1].headers.isEmpty)
        func playing(_ codec: String?) -> StreamSource {
            StreamSource(url: "http://p.example.test/a.m3u8", relay: "/api/channels/live/ext/9/0/relay", remuxAudio: true, audioCodec: codec).playing
        }
        for codec in ["aac", "mp3", "ac3", "eac3", "AC3", "EAC3"] { #expect(!playing(codec).isServerPath, "\(codec)") }
        for codec in ["mp2", "dts", "aac_latm", "truehd", "unknown", nil] { #expect(playing(codec).isServerPath, "\(codec ?? "nil")") }
        // a codec of any name does not turn a stream the server did not flag into a relayed one
        let plain = StreamSource(url: "http://p.example.test/a.m3u8", relay: "/api/channels/live/ext/9/0/relay", audioCodec: "mp2")
        #expect(plain.playing == plain)
    }

    // The player opens an AC-3 channel at the provider's address with its own headers and no
    // media key, as it did before the server's flag existed.
    @Test func anAC3ChannelIsOpenedAtTheProvider() async throws {
        let server = FakeServer(), engine = FakeEngine()
        let m = try await signedIn(server, engine: engine)
        let all = try channels()
        m.perform(.watchChannel(try #require(all.first { $0.id == 55 }), among: all))
        let live = try #require(m.live)
        await until { engine.loaded.count == 1 }
        #expect(engine.loaded[0].absoluteString == "http://p11.example.test/live/k.m3u8")
        #expect(engine.loadedHeaders[0] == ["User-Agent": "Agent/4.0"])
        failLoad(engine)
        await until { engine.loaded.count == 2 }
        #expect(engine.loaded[1].path() == "/api/channels/live/ext/55/1/relay" && engine.loaded[1].query()?.contains("mk=mk-test") == true)
        #expect(!server.requests.contains { $0.path.contains("/ext/55/0") })
        live.close()
    }

    // The player opens the relay with the media key and none of the provider's headers,
    // and a relay that does not open gives way to the next source like any other.
    @Test func theRelayIsOpenedWithTheMediaKeyAndNoProviderHeaders() async throws {
        let server = FakeServer(), engine = FakeEngine()
        let m = try await signedIn(server, engine: engine)
        let all = try channels()
        m.perform(.watchChannel(try #require(all.first { $0.id == 53 }), among: all))
        let live = try #require(m.live)
        await until { engine.loaded.count == 1 }
        let relay = engine.loaded[0]
        #expect(relay.path() == "/api/channels/live/ext/53/0/relay" && relay.host() == URL(string: server.base)?.host())
        #expect(relay.query()?.contains("mk=mk-test") == true)
        #expect(engine.loadedHeaders[0].isEmpty)
        #expect(live.externalSources.count == 3 && live.externalAttempt == 0)
        failLoad(engine)
        await until { engine.loaded.count == 2 }
        #expect(engine.loaded[1].absoluteString == "http://p8.example.test/h.m3u8")
        #expect(engine.loadedHeaders[1].isEmpty)
        failLoad(engine)
        await until { engine.loaded.count == 3 }
        #expect(engine.loaded[2].path() == "/api/channels/live/ext/53/2/relay" && engine.loaded[2].query()?.contains("mk=mk-test") == true)
        #expect(engine.loadedHeaders[2].isEmpty)
        // the provider's own address is never opened for a stream the relay converts
        #expect(!engine.loaded.contains { $0.host()?.hasPrefix("p7") == true || $0.host()?.hasPrefix("p9") == true })
        #expect(!server.requests.contains { $0.path.contains("/api/channels/live/53") && !$0.path.contains("/ext/") })
        live.close()
    }

    // The primary plays directly with its User-Agent; it fails → Antresol's
    // redirect with the media key → (p3 is marked unplayable here) → p4 with
    // its Referer; that fails → «Канал сейчас не открывается», once.
    @Test func fallbacksInOrderThenOneMessage() async throws {
        let server = FakeServer(), engine = FakeEngine()
        let m = try await signedIn(server, engine: engine)
        let all = try channels()
        m.perform(.watchChannel(try #require(all.first { $0.id == 50 }), among: all))
        let live = try #require(m.live)
        await until { engine.loaded.count == 1 }
        #expect(engine.loaded[0].absoluteString == "http://p1.example.test/live/a.m3u8")
        #expect(engine.loadedHeaders[0] == ["User-Agent": "Agent/1.0"])
        #expect(live.phase == .starting && live.externalAttempt == 0 && live.externalSources.count == 3)
        // the own live endpoint is never asked for an external channel
        #expect(!server.requests.contains { $0.path.contains("/api/channels/live/50") && !$0.path.contains("/ext/") })
        failLoad(engine)
        await until { engine.loaded.count == 2 }
        let redirect = engine.loaded[1]
        #expect(redirect.path() == "/api/channels/live/ext/50/1" && redirect.host() == URL(string: server.base)?.host())
        #expect(redirect.query()?.contains("mk=mk-test") == true)
        #expect(engine.loadedHeaders[1].isEmpty)
        failLoad(engine)
        await until { engine.loaded.count == 3 }
        #expect(engine.loaded[2].absoluteString == "https://p4.example.test/d.m3u8")
        #expect(engine.loadedHeaders[2] == ["Referer": "https://site.example.test/"])
        #expect(!engine.loaded[2].absoluteString.contains("mk="))
        failLoad(engine)
        await until { live.phase != .starting }
        #expect(live.phase == .failed(L10n.tvExtFailed))
        // no retry loop
        try? await Task.sleep(for: .milliseconds(300))
        #expect(engine.loaded.count == 3)
        // channel up still works from the failure
        live.zap(1)
        #expect(live.channel.id == 51)
        await until { engine.loaded.count == 4 }
        #expect(engine.loaded[3].absoluteString == "http://p5.example.test/e.m3u8")
        // «Повторить» is the viewer's: from the primary again
        live.retry()
        await until { engine.loaded.count == 5 }
        #expect(engine.loaded[4].absoluteString == "http://p5.example.test/e.m3u8")
        live.close()
    }

    // A source that never starts gives way after the timeout; a channel
    // with nothing playable here says so without trying.
    @Test func aSourceThatDoesNotStartGivesWay() async throws {
        let server = FakeServer(), engine = FakeEngine()
        let m = try await signedIn(server, engine: engine)
        let all = try channels()
        let x = try #require(all.first { $0.id == 51 })
        let live = try #require(m.makeLiveController(channel: x, among: all))
        live.externalStartTimeout = 0.1
        live.autoplay = true
        live.start()
        await until { live.phase != .starting }
        #expect(live.phase == .failed(L10n.tvExtFailed) && engine.loaded.count == 1)
        live.zap(1)
        #expect(live.channel.id == 52)
        await until { live.phase != .starting }
        #expect(live.phase == .failed(L10n.tvExtUnsupported) && engine.loaded.count == 1)
        live.close()
    }

    // Voices and subtitles come from the stream; the default follows the
    // profile's languages; a pick is kept per channel on the device.
    @Test func streamTracksAndTheirMemory() async throws {
        let server = FakeServer(), engine = FakeEngine()
        let m = try await signedIn(server, engine: engine)
        server.route("GET /api/me/playback-prefs", body: Data(#"{"audioLangs":["fr"],"subMode":"off","subLangs":[]}"#.utf8))
        engine.audibleNames = ["English", "Français", "English"]
        engine.audibleLangs = ["en", "fr", "en"]
        engine.legibleNames = ["English", "Español"]
        engine.legibleLangs = ["en", "es"]
        let all = try channels()
        let x = try #require(all.first { $0.id == 51 })
        func open() async throws -> LivePlayerController {
            m.perform(.watchChannel(x, among: all))
            let live = try #require(m.live)
            await until { !engine.loaded.isEmpty }
            engine.becomeReady()
            engine.rate = 1
            engine.onChange?(.time)
            await until { live.prefs.audioLangs == ["fr"] && live.streamTracks != nil }
            engine.onChange?(.time)
            return live
        }
        var live = try await open()
        let tracks = try #require(live.streamTracks)
        #expect(tracks.audio.map(\.name) == ["English", "Français", "English 2"])
        #expect(tracks.subtitles.map(\.name) == ["English", "Español"])
        // the profile's language
        await until { engine.selectedIndex == 1 }
        #expect(live.selectedAudio()?.name == "Français" && live.selectedSubtitle() == nil)
        live.chooseAudio(tracks.audio[2])
        live.chooseSubtitle(tracks.subtitles[1])
        await until { engine.selectedIndex == 2 && engine.selectedLegible == 1 }
        #expect(engine.selectedIndex == 2 && engine.selectedLegible == 1)
        live.close()
        // the next time: the channel's own pick
        engine.selectedIndex = nil
        engine.selectedLegible = nil
        engine.loaded = []
        engine.loadedHeaders = []
        live = try await open()
        await until { engine.selectedIndex == 2 }
        #expect(live.selectedAudio()?.name == "English 2" && live.selectedSubtitle()?.name == "Español")
        #expect(engine.selectedLegible == 1)
        live.close()
        // another external channel is its own: the profile's default
        #expect(ExternalTrackMemory(defaults: defaults).choice(for: 50) == LiveTrackChoice())
        #expect(ExternalTrackMemory(defaults: defaults).choice(for: 51).audio?.name == "English 2")
    }

    // TV is TV: watching an external channel writes nothing but the last
    // channel (and a star); the voice pick stays on the device.
    @Test func externalViewingWritesNothingButTheLastChannel() async throws {
        let server = FakeServer(), engine = FakeEngine()
        let m = try await signedIn(server, engine: engine)
        server.route("PUT /api/channels/50/favorite", status: 204, body: Data())
        server.route("GET /api/me/playback-prefs", body: Data(#"{"audioLangs":["ru"],"subMode":"off","subLangs":[]}"#.utf8))
        engine.audibleNames = ["Русский", "English"]
        engine.audibleLangs = ["ru", "en"]
        let before = server.requests.count
        let all = try channels()
        m.perform(.watchChannel(try #require(all.first { $0.id == 50 }), among: all))
        let live = try #require(m.live)
        await until { !engine.loaded.isEmpty }
        engine.becomeReady()
        engine.rate = 1
        engine.onChange?(.time)
        await until { live.streamTracks != nil }
        if let en = live.streamTracks?.audio.last { live.chooseAudio(en) }
        live.toggleFavorite()
        live.zap(1)
        try? await Task.sleep(for: .milliseconds(300))
        live.close()
        try? await Task.sleep(for: .milliseconds(200))
        let seen = server.requests.dropFirst(before).map { "\($0.method) \($0.path)" }
        let writes = seen.filter { !$0.hasPrefix("GET ") }
        let allowed = ["PUT /api/channels/last", "PUT /api/channels/50/favorite", "POST /api/auth/media-key"]
        #expect(writes.allSatisfy { allowed.contains($0) }, "writes: \(writes)")
        let reads = seen.filter { $0.hasPrefix("GET ") }
        #expect(reads.allSatisfy { $0.hasPrefix("GET /api/channels") || $0 == "GET /api/me/playback-prefs" }, "reads: \(reads)")
    }

    // Pause on live: a short pause plays on behind the edge with «В эфир»;
    // «В эфир» seeks to the edge; a pause the stream no longer holds comes
    // back at the edge. A stream with a duration (a VOD loop) has no edge.
    @Test func pauseBehindLiveAndBack() async throws {
        let server = FakeServer(), engine = FakeEngine()
        let m = try await signedIn(server, engine: engine)
        let all = try channels()
        m.perform(.watchChannel(try #require(all.first { $0.id == 51 }), among: all))
        let live = try #require(m.live)
        await until { !engine.loaded.isEmpty }
        engine.seekableTimeRanges = [10...110]
        engine.currentTime = 107
        engine.becomeReady()
        engine.rate = 1
        engine.onChange?(.time)
        #expect(live.phase == .playing && live.liveLag == 3 && !live.isBehindLive)
        live.togglePlay()
        #expect(!live.wantsPlay && engine.log.last == "pause")
        // the edge moves on while paused
        engine.seekableTimeRanges = [25...125]
        await until { live.isBehindLive }
        #expect(live.isBehindLive && live.liveLag == 18)
        // a short pause: on from where it stopped, still behind
        live.togglePlay()
        #expect(live.wantsPlay && engine.seeks.isEmpty && engine.log.last == "play")
        live.goLive()
        await until { !engine.seeks.isEmpty }
        #expect(engine.seeks == [125] && !live.isBehindLive)
        // paused past what the stream holds: back at the edge
        live.togglePlay()
        engine.currentTime = 20
        engine.seekableTimeRanges = [40...140]
        live.togglePlay()
        await until { engine.seeks.count == 2 }
        #expect(engine.seeks.last == 140)
        // a stream with a duration has no live edge
        engine.itemDuration = 600
        #expect(live.liveLag == nil)
        live.close()
    }
}
