import Foundation
import Synchronization
import Testing
@testable import VaultCore

private func client(_ handler: @escaping @Sendable (Stub.Seen) -> Stub.Outcome) -> (APIClient, Stub, URL) {
    let host = Stub.host()
    let base = URL(string: "http://\(host):8420")!
    let stub = Stub(handler)
    Stub.register(stub, host: host)
    let resolver = AddressResolver(addresses: [base], probe: { _ in nil })
    return (APIClient(resolver: resolver, token: "tok", session: Stub.session(), plainSession: Stub.session()), stub, base)
}

private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
    try APIClient.decoder.decode(T.self, from: Data(json.utf8))
}

private let appJSON = #"""
{"v":1,"ways":[
  {"id":"w1","label":"Смотреть здесь","icon":"globe","role":"watch","kinds":["movie","series"],"scope":"any","episodes":true},
  {"id":"w2","label":"Взять","icon":"download","role":"keep","kinds":["movie","series"],"scope":"outside","episodes":false},
  {"id":"w3","label":"Только своё","icon":"list","role":"watch","kinds":["movie"],"scope":"inside"},
  {"id":"w4","label":"Странный","icon":"rocket","role":"watch","kinds":["movie"]}
 ],
 "search":{"label":"Найти и смотреть"}}
"""#

/// The apps' protocol: models, the call list, the discovery.
@Suite struct AddonWaysTests {
    // MARK: AppInfo

    @Test func appInfoDecodes() throws {
        let info = try decode(AppInfo.self, appJSON)
        #expect(info.ways.map(\.id) == ["w1", "w2", "w3", "w4"])
        #expect(info.ways[0] == AddonWay(id: "w1", label: "Смотреть здесь", icon: .globe, role: .watch, kinds: ["movie", "series"],
                                          scope: .any, episodes: true))
        #expect(info.ways[1].role == .keep && info.ways[1].scope == .outside && info.ways[1].icon == .download)
        // an icon the app does not draw is a play icon; a scope that is not named is any
        #expect(info.ways[3].icon == .play && info.ways[3].scope == .any && info.ways[3].episodes == false)
        #expect(info.search == AppInfo.Search(label: "Найти и смотреть"))
    }

    @Test func aBrokenWayIsDroppedNotTheList() throws {
        let json = #"""
        {"v":1,"ways":[
          {"id":"ok","label":"Да","role":"watch","kinds":["movie"]},
          {"id":"norole","label":"Без роли","kinds":["movie"]},
          {"id":"badrole","label":"Роль","role":"teleport","kinds":["movie"]},
          {"id":"badscope","label":"Область","role":"watch","kinds":["movie"],"scope":"nowhere"},
          {"id":"","label":"Без id","role":"watch","kinds":["movie"]},
          {"id":"nolabel","label":"  ","role":"watch","kinds":["movie"]},
          "junk", 7, null,
          {"id":"also","label":"Тоже","role":"keep","kinds":["series"]}
        ]}
        """#
        #expect(try decode(AppInfo.self, json).ways.map(\.id) == ["ok", "also"])
    }

    @Test func otherProtocolVersionIsNoAppAddon() throws {
        #expect(throws: (any Error).self) { try decode(AppInfo.self, #"{"v":2,"ways":[]}"#) }
        // no version named: the one this app speaks
        #expect(try decode(AppInfo.self, #"{"ways":[]}"#).v == 1)
    }

    @Test func searchWithoutWordsIsNoSearch() throws {
        #expect(try decode(AppInfo.self, #"{"v":1,"ways":[],"search":{"label":"  "}}"#).search == nil)
        #expect(try decode(AppInfo.self, #"{"v":1,"ways":[],"search":{}}"#).search == nil)
        #expect(try decode(AppInfo.self, #"{"v":1,"ways":[]}"#).search == nil)
    }

    // MARK: which ways show where

    @Test func scopeKindAndEpisodeRules() throws {
        let info = try decode(AppInfo.self, appJSON)
        let any = info.ways[0], outside = info.ways[1], inside = info.ways[2]
        #expect(any.applies(kind: "movie", inLibrary: true, episode: false) && any.applies(kind: "series", inLibrary: false, episode: false))
        #expect(!any.applies(kind: "music", inLibrary: true, episode: false))
        #expect(outside.applies(kind: "movie", inLibrary: false, episode: false) && !outside.applies(kind: "movie", inLibrary: true, episode: false))
        #expect(inside.applies(kind: "movie", inLibrary: true, episode: false) && !inside.applies(kind: "movie", inLibrary: false, episode: false))
        // a way that does not take an episode is not shown for one
        #expect(any.applies(kind: "series", inLibrary: true, episode: true))
        #expect(!outside.applies(kind: "series", inLibrary: false, episode: true))
    }

    @Test func catalogOrdersAddonsByIdAndKeepsEachOwnOrder() throws {
        let b = AddonApp(id: "beta", info: AppInfo(ways: [AddonWay(id: "b1", label: "B1"), AddonWay(id: "b2", label: "B2", role: .keep)],
                                                   search: .init(label: "Beta")))
        let a = AddonApp(id: "alpha", info: AppInfo(ways: [AddonWay(id: "a1", label: "A1", episodes: true)], search: nil))
        let catalog = AddonCatalog(apps: [b, a])
        #expect(catalog.ways(kind: "movie", inLibrary: true).map(\.id) == ["alpha/a1", "beta/b1", "beta/b2"])
        #expect(catalog.ways(kind: "movie", inLibrary: true, role: .keep).map(\.id) == ["beta/b2"])
        #expect(catalog.ways(kind: "series", inLibrary: false, episode: true).map(\.id) == ["alpha/a1"])
        #expect(catalog.searches == [AddonCatalog.Search(addon: "beta", label: "Beta")])
        #expect(catalog.entry(addon: "beta", way: "b2")?.way.label == "B2")
        #expect(catalog.entry(addon: "beta", way: "nope") == nil)
        #expect(AddonCatalog.empty.ways(kind: "movie", inLibrary: false).isEmpty)
    }

    // MARK: titles, steps, answers

    @Test func searchTitlesKeepOnlyMoviesAndSeries() throws {
        let json = #"""
        {"titles":[
          {"kind":"movie","tmdbId":603,"title":"Матрица","year":1999,"poster":"https://img.test/m.jpg","overview":"О","inLibrary":false},
          {"kind":"series","tmdbId":1396,"title":"Во все тяжкие","inLibrary":true,"libraryItemId":42},
          {"kind":"series","tmdbId":5,"title":"Библиотека без id","inLibrary":true},
          {"kind":"music","tmdbId":1,"title":"Альбом"},
          {"kind":"movie","tmdbId":0,"title":"Нет id"},
          {"kind":"movie","tmdbId":9,"title":" "}
        ]}
        """#
        let titles = try decode(WaySearchResult.self, json).titles
        #expect(titles.map(\.tmdbId) == [603, 1396, 5])
        #expect(titles[0].year == 1999 && titles[0].poster == "https://img.test/m.jpg" && titles[0].inLibrary == false)
        #expect(titles[1].inLibrary && titles[1].libraryItemId == 42)
        // "in the library" without an item to open is not in the library for the app
        #expect(titles[2].inLibrary == false && titles[2].libraryItemId == nil)
    }

    @Test func stepDecodes() throws {
        let json = #"""
        {"title":"Источник","note":"Подсказка","empty":"Ничего",
         "rows":[
          {"ref":"r1","label":"1080p","detail":"12 ГБ","badges":["4K","HDR"],"current":true,"final":false},
          {"ref":"r2","label":"720p"},
          {"label":"без ref"}
        ]}
        """#
        let step = try decode(WayStep.self, json)
        #expect(step.title == "Источник" && step.note == "Подсказка" && step.empty == "Ничего")
        #expect(step.rows == [WayRow(ref: "r1", label: "1080p", detail: "12 ГБ", badges: ["4K", "HDR"], current: true, final: false),
                              WayRow(ref: "r2", label: "720p")])
        let empty = try decode(WayStep.self, #"{"rows":[],"empty":"Пусто"}"#)
        #expect(empty.rows.isEmpty && empty.empty == "Пусто" && empty.title == nil)
    }

    @Test func runResultIsOneOfFour() throws {
        #expect(try decode(WayRunResult.self, #"{"input":"abc"}"#) == .input("abc"))
        #expect(try decode(WayRunResult.self, #"{"done":"Загрузка началась"}"#) == .done("Загрузка началась"))
        #expect(try decode(WayRunResult.self, #"{"pick":true}"#) == .pick)
        guard case .play(let p) = try decode(WayRunResult.self, #"{"play":{"mode":"x","kind":"hls","url":"/api/addons/a/x/media/s/i.m3u8","startSec":30,"session":"s1","progress":{"path":"x/app/progress","every":10}}}"#) else {
            Issue.record("not a play")
            return
        }
        #expect(p.kind == "hls" && p.startSec == 30 && p.session == "s1" && p.progress == WayPlay.Report(path: "x/app/progress", every: 10))
        #expect(throws: (any Error).self) { try decode(WayRunResult.self, #"{}"#) }
        #expect(throws: (any Error).self) { try decode(WayRunResult.self, #"{"pick":false}"#) }
    }

    @Test func playAnswerBecomesAPlayResponse() throws {
        let json = #"""
        {"play":{"mode":"stream","kind":"mp4","url":"/api/addons/a/x/media/s1/v","startSec":272,"durationMs":0,
                 "audio":[],"audioIndex":-1,
                 "subtitles":[{"index":0,"lang":"ru","label":"Русские","url":"/api/addons/a/x/media/s1/subs/0.vtt","external":true,"codec":"webvtt"}],
                 "quality":{"options":["720p"],"current":"720p"},"session":"s1"}}
        """#
        guard case .play(let p) = try decode(WayRunResult.self, json) else {
            Issue.record("not a play")
            return
        }
        let r = p.playResponse()
        // the stream seeks within itself and starts at its beginning: the position asked for is `WayPlay.startSec`
        #expect(r.mode == .direct && r.isHLS == false && r.startSec == 0 && p.startSec == 272)
        #expect(r.url == "/api/addons/a/x/media/s1/v" && r.durationMs == nil)
        #expect(r.subtitles == [SubTrack(index: 0, codec: "webvtt", lang: "ru", title: "Русские", external: true,
                                         url: "/api/addons/a/x/media/s1/subs/0.vtt")])
        #expect(r.hlsSessionId == nil)
    }

    // The addon's qualities are a choice only with two or more of them and the ref that plays the stream again
    // (the answer of an addon that gave none cannot be re-run in another quality); the ref and the options are
    // read as they come.
    @Test func playAnswerCarriesItsQualitiesAndTheRefThatPlaysItAgain() throws {
        func play(_ extra: String) throws -> WayPlay {
            let json = #"{"play":{"kind":"hls","url":"/u","startSec":0,"session":"s1""# + extra + #"}}"#
            guard case .play(let p) = try decode(WayRunResult.self, json) else { throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "not a play")) }
            return p
        }
        let full = try play(#","ref":"R1","quality":{"options":["1080p","720p",""],"current":"720p"}"#)
        #expect(full.ref == "R1" && full.quality == StreamQuality(options: ["1080p", "720p"], current: "720p"))
        #expect(full.playResponse().streamQuality == StreamQuality(options: ["1080p", "720p"], current: "720p"))
        // no ref: the options are known but no choice
        let noRef = try play(#","quality":{"options":["1080p","720p"],"current":"720p"}"#)
        #expect(noRef.ref == nil && noRef.quality?.options.count == 2 && noRef.playResponse().streamQuality == nil)
        // one option: nothing to choose
        let one = try play(#","ref":"R1","quality":{"options":["720p"],"current":"720p"}"#)
        #expect(one.playResponse().streamQuality == nil)
        // an older addon, or one with a quality it words in another shape
        #expect(try play("").quality == nil && (try play(#","ref":"","quality":"x""#)).ref == nil)
        #expect(try play(#","ref":"","quality":"x""#).playResponse().streamQuality == nil)
    }

    // A way may carry a few words for the menus that list ways (`hint`); none is none.
    @Test func aWayMayCarryAHint() throws {
        let ways = try decode(AppInfo.self, #"{"v":1,"ways":[{"id":"a","label":"A","role":"watch","hint":"Сразу"},{"id":"b","label":"B","role":"watch","hint":""},{"id":"c","label":"C","role":"watch"}]}"#).ways
        #expect(ways.map(\.hint) == ["Сразу", nil, nil])
    }

    @Test func stateIsClampedAndIdleByDefault() throws {
        let json = #"{"ways":{"w2":{"active":true,"fraction":1.4,"text":"Скачано 40%","cancel":true},"w3":{"active":false},"w4":{}}}"#
        let states = try decode(WayStateAnswer.self, json).ways
        #expect(states["w2"] == WayState(active: true, fraction: 1, text: "Скачано 40%", cancel: true))
        #expect(states["w3"] == .idle && states["w4"] == .idle)
        #expect(try decode(WayStateAnswer.self, "{}").ways.isEmpty)
    }

    // MARK: bodies

    @Test func callBodiesCarryOnlyWhatIsSet() throws {
        func json(_ e: some Encodable) throws -> [String: Any] {
            try #require(JSONSerialization.jsonObject(with: APIClient.encoder.encode(e)) as? [String: Any])
        }
        let step = try json(WayCall(way: "w1", target: WayTarget(kind: "series", tmdbId: 7, season: 2, episode: 3), ref: "r"))
        #expect(step["way"] as? String == "w1" && step["kind"] as? String == "series" && step["tmdbId"] as? Int == 7)
        #expect(step["season"] as? Int == 2 && step["episode"] as? Int == 3 && step["ref"] as? String == "r")
        let first = try json(WayCall(way: "w1", target: WayTarget(kind: "movie", tmdbId: 5)))
        #expect(Set(first.keys) == ["way", "kind", "tmdbId"])
        let quick = try json(WayRunCall(call: WayCall(way: "w1", target: WayTarget(kind: "movie", tmdbId: 5)), quick: true))
        #expect(Set(quick.keys) == ["way", "kind", "tmdbId", "quick"] && quick["quick"] as? Bool == true)
        let refresh = try json(WayRunCall(call: WayCall(way: "w1", target: WayTarget(kind: "movie", tmdbId: 5), ref: "r"),
                                          startSec: 12.5, maxHeight: 1080, refresh: true))
        #expect(refresh["refresh"] as? Bool == true && refresh["startSec"] as? Double == 12.5 && refresh["maxHeight"] as? Int == 1080)
        #expect(refresh["quality"] == nil)
        // another of the stream's own qualities, from the ref its answer gave
        let again = try json(WayRunCall(call: WayCall(way: "w1", target: WayTarget(kind: "movie", tmdbId: 5), ref: "R1"),
                                        startSec: 90, refresh: true, quality: "720p"))
        #expect(again["quality"] as? String == "720p" && again["ref"] as? String == "R1" && again["startSec"] as? Double == 90)
        let progress = try json(WayProgress(session: "s", way: "w1", target: WayTarget(kind: "series", tmdbId: 7, season: 1, episode: 2),
                                            positionMs: 5000, durationMs: 90000, finished: true))
        #expect(progress["session"] as? String == "s" && progress["positionMs"] as? Int == 5000 && progress["finished"] as? Bool == true)
    }

    // MARK: the calls

    @Test func discoveryAsksEachAddonAndKeepsTheOnesThatAnswer() async throws {
        let (api, stub, _) = client { req in
            switch req.path {
            case "/api/addons/web":
                return .respond(.json(#"[{"id":"zeta","entry":"/e.js"},{"id":"alpha","entry":"/e.js","style":"/s.css"},{"id":"mute","entry":"/e.js"},{"id":"bad id","entry":"/e.js"},{"id":"old","entry":"/e.js"},{"id":"..","entry":"/e.js"}]"#))
            case "/api/addons/alpha/x/app":
                return .respond(.json(#"{"v":1,"ways":[{"id":"a","label":"A","role":"watch","kinds":["movie"]}]}"#))
            case "/api/addons/zeta/x/app":
                return .respond(.json(#"{"v":1,"ways":[],"search":{"label":"Z"}}"#))
            case "/api/addons/mute/x/app":
                return .respond(.json(#"{"error":"нет"}"#, status: 404))
            case "/api/addons/old/x/app":
                return .respond(.json(#"{"v":9,"ways":[{"id":"a","label":"A","role":"watch","kinds":["movie"]}]}"#))
            default:
                return .respond(.json("{}", status: 500))
            }
        }
        let apps = try #require(await api.discoverAddons())
        #expect(apps.map(\.id) == ["alpha", "zeta"])
        // an addon id that is not a plain path segment is never asked
        #expect(!stub.requests.contains { $0.path.contains("bad") || $0.path.contains("..") })
        #expect(stub.requests.allSatisfy { $0.header("Authorization") == "Bearer tok" })
    }

    @Test func noAddonsOrAFailedListMeansNoWaysAndNoNoise() async {
        let (empty, stub, _) = client { _ in .respond(.json("[]")) }
        #expect(await empty.discoverAddons() == [])
        #expect(stub.requests.map(\.path) == ["/api/addons/web"])
        let (refused, _, _) = client { _ in .respond(.json(#"{"error":"x"}"#, status: 403)) }
        #expect(await refused.discoverAddons() == [])
        // a server that does not answer says nothing about its addons: the answer is not cached as «none»
        let (down, _, _) = client { _ in .fail(URLError(.notConnectedToInternet)) }
        #expect(await down.discoverAddons() == nil)
    }

    @Test func searchStepAndRunRequests() async throws {
        let (api, stub, _) = client { req in
            switch req.path {
            case "/api/addons/alpha/x/app/search":
                return .respond(.json(#"{"titles":[{"kind":"movie","tmdbId":1,"title":"T"}]}"#))
            case "/api/addons/alpha/x/app/step":
                return .respond(.json(#"{"title":"Шаг","rows":[{"ref":"r","label":"Л","final":true}]}"#))
            default:
                return .respond(.json(#"{"input":"in1"}"#))
            }
        }
        let titles = try await api.waySearch(addon: "alpha", query: "матрица & ко").titles
        #expect(titles.map(\.title) == ["T"])
        let search = try #require(stub.requests.first)
        #expect(search.method == "GET" && URLComponents(url: search.url, resolvingAgainstBaseURL: false)?.queryItems == [URLQueryItem(name: "q", value: "матрица & ко")])
        let step = try await api.wayStep(addon: "alpha", WayCall(way: "w", target: WayTarget(kind: "movie", tmdbId: 1)))
        #expect(step.rows.map(\.ref) == ["r"])
        let result = try await api.wayRun(addon: "alpha", WayRunCall(call: WayCall(way: "w", target: WayTarget(kind: "movie", tmdbId: 1), ref: "r")))
        #expect(result == .input("in1"))
        let run = try #require(stub.requests.last)
        #expect(run.method == "POST" && run.path == "/api/addons/alpha/x/app/run" && run.header("Content-Type") == "application/json")
        let runBody = try #require(run.body)
        let body = try #require(JSONSerialization.jsonObject(with: runBody) as? [String: Any])
        #expect(body["ref"] as? String == "r" && body["quick"] == nil)
    }

    @Test func aRefusedOrMissingWayIsAnError() async {
        let (api, _, _) = client { req in
            req.path.hasSuffix("/step") ? .respond(.json(#"{"error":"Источник недоступен"}"#, status: 502))
                                        : .respond(.json(#"{"error":"Нет такого"}"#, status: 404))
        }
        await #expect(throws: APIError.server(status: 502, message: "Источник недоступен")) {
            try await api.wayStep(addon: "alpha", WayCall(way: "w", target: WayTarget(kind: "movie", tmdbId: 1)))
        }
        await #expect(throws: APIError.notFound("Нет такого")) {
            try await api.wayRun(addon: "alpha", WayRunCall(call: WayCall(way: "w", target: WayTarget(kind: "movie", tmdbId: 1))))
        }
        await #expect(throws: APIError.notFound(nil)) { try await api.appInfo(addon: "a/b") }
    }

    // What the server does that the first draft of the protocol did not say (its «Отклонения»).

    @Test func aLongRefGoesBackExactlyAsItCame() async throws {
        let ref = String(repeating: "aZ09-_", count: 340)
        let row = try decode(WayStep.self, #"{"rows":[{"ref":"\#(ref)","label":"Л","final":true}],"empty":"Ничего"}"#).rows[0]
        #expect(row.ref == ref && ref.count == 2040)
        let (api, stub, _) = client { _ in .respond(.json(#"{"done":"Готово"}"#)) }
        _ = try await api.wayRun(addon: "alpha", WayRunCall(call: WayCall(way: "w", target: WayTarget(kind: "movie", tmdbId: 1), ref: row.ref)))
        let body = try #require(stub.requests.first?.body)
        #expect((try JSONSerialization.jsonObject(with: body) as? [String: Any])?["ref"] as? String == ref)
    }

    @Test func aStepWithRowsMayStillCarryItsEmptyWords() throws {
        let step = try decode(WayStep.self, #"{"title":"Источник","rows":[{"ref":"a","label":"Один"}],"empty":"Нечего показать"}"#)
        #expect(step.rows.count == 1 && step.empty == "Нечего показать")
    }

    @Test func aPlainTextNotFoundIsNoAddonForApps() async {
        let (api, _, _) = client { _ in .respond(Stub.Response(status: 404, headers: ["Content-Type": "text/plain"], body: Data("404 page not found\n".utf8))) }
        await #expect(throws: APIError.notFound(nil)) { try await api.appInfo(addon: "alpha") }
        await #expect(throws: APIError.self) { try await api.waySearch(addon: "alpha", query: "q") }
    }

    @Test func aRunTheSourceCannotServeKeepsItsWordsAndIsNotAGoneWay() async {
        let (api, _, _) = client { _ in .respond(.json(#"{"error":"Файла в источнике уже нет"}"#, status: 422)) }
        await #expect(throws: APIError.server(status: 422, message: "Файла в источнике уже нет")) {
            try await api.wayRun(addon: "alpha", WayRunCall(call: WayCall(way: "w", target: WayTarget(kind: "movie", tmdbId: 1), ref: "r")))
        }
    }

    @Test func stateOfADoneTransferIsNotActive() throws {
        let states = try decode(WayStateAnswer.self, #"{"ways":{"w2":{"active":false,"fraction":1,"text":"Скачано"}}}"#).ways
        #expect(states["w2"]?.active == false && states["w2"]?.fraction == 1)
        let paused = try decode(WayStateAnswer.self, #"{"ways":{"w2":{"active":true,"cancel":true,"text":"Приостановлено"}}}"#).ways["w2"]
        #expect(paused?.active == true && paused?.fraction == nil && paused?.cancel == true && paused?.text == "Приостановлено")
    }

    @Test func progressStopStateAndCancelPaths() async throws {
        let (api, stub, _) = client { req in
            if req.path.hasSuffix("/state") { return .respond(.json(#"{"ways":{"w2":{"active":true,"fraction":0.4,"cancel":true}}}"#)) }
            if req.path.hasSuffix("/cancel") { return .respond(.json(#"{"done":"Отменено"}"#)) }
            return .respond(Stub.Response(status: 204))
        }
        let target = WayTarget(kind: "series", tmdbId: 7, season: 2, episode: 3)
        try await api.wayReport(addon: "alpha", path: "x/app/progress",
                                WayProgress(session: "s1", way: "w", target: target, positionMs: 1000, durationMs: 9000))
        try await api.wayStop(addon: "alpha", session: "s1")
        let states = try await api.wayStates(addon: "alpha", target: target)
        #expect(states["w2"]?.fraction == 0.4 && states["w2"]?.cancel == true)
        #expect(try await api.wayCancel(addon: "alpha", WayCall(way: "w2", target: WayTarget(kind: "series", tmdbId: 7, season: 2))) == "Отменено")
        let seen = stub.requests
        #expect(seen[0].method == "PUT" && seen[0].path == "/api/addons/alpha/x/app/progress")
        #expect(seen[1].method == "DELETE" && seen[1].path == "/api/addons/alpha/x/app/play/s1")
        let query = URLComponents(url: seen[2].url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(seen[2].path == "/api/addons/alpha/x/app/state")
        #expect(Set(query) == [URLQueryItem(name: "kind", value: "series"), URLQueryItem(name: "tmdbId", value: "7"), URLQueryItem(name: "season", value: "2")])
        #expect(seen[3].method == "POST" && seen[3].path == "/api/addons/alpha/x/app/cancel")
    }

    @Test func aProgressPathOutsideTheAddonFallsBackToTheProtocolsOwn() {
        #expect(APIClient.wayProgressPath(addon: "alpha", path: "x/app/progress") == "/api/addons/alpha/x/app/progress")
        #expect(APIClient.wayProgressPath(addon: "alpha", path: nil) == "/api/addons/alpha/x/app/progress")
        for bad in ["/api/admin/x", "x/../../admin", "x/app/p?x=1", "x/a%2Fb", "http://evil.test/x", "x\\a", "x/a;b"] {
            #expect(APIClient.wayProgressPath(addon: "alpha", path: bad) == "/api/addons/alpha/x/app/progress", "\(bad)")
        }
        #expect(APIClient.wayProgressPath(addon: "a/b", path: nil) == nil)
        #expect(APIClient.wayProgressPath(addon: "x/app/progress", path: nil) == nil)
    }

    @Test func titleCardOfATitleOutsideTheLibrary() async throws {
        let json = #"""
        {"tmdbId":1396,"extId":"","kind":"series","title":"Во все тяжкие","subtitle":"","year":2008,"poster":"https://img.test/p.jpg",
         "overview":"О","inLibrary":false,"libraryItemId":null,"originalTitle":"Breaking Bad","backdrop":"https://img.test/b.jpg",
         "genres":["Драма"],"runtime":47,"rating":"16+","imdbId":"tt0903747","cast":[{"name":"Брайан","character":"Уолтер"}],
         "seasons":[{"number":1,"episodes":7},{"number":2,"episodes":13}]}
        """#
        let (api, stub, _) = client { _ in .respond(.json(json)) }
        let t = try await api.title(kind: "series", tmdbId: 1396)
        #expect(stub.requests.first?.path == "/api/title/series/1396")
        #expect(t.title == "Во все тяжкие" && t.originalTitle == "Breaking Bad" && t.year == 2008 && t.inLibrary == false)
        #expect(t.cast == [CastMember(name: "Брайан", character: "Уолтер")] && t.seasons.map(\.episodes) == [7, 13])
        #expect(t.target == WayTarget(kind: "series", tmdbId: 1396))
        await #expect(throws: APIError.notFound(nil)) { try await api.title(kind: "music", tmdbId: 1) }
        await #expect(throws: APIError.notFound(nil)) { try await api.title(kind: "movie", tmdbId: 0) }
        let seasons = EpisodeGuide.seasons(counts: t.seasons)
        #expect(seasons.map(\.number) == [1, 2] && seasons[1].episodes.count == 13 && seasons[0].episodes.allSatisfy { $0.state == .missing && !$0.playable })
    }

    // MARK: the core's input player

    @Test func inputPlayerAsksAgainWhilePending() async throws {
        let calls = Mutex(0)
        let (api, stub, _) = client { req in
            if req.method == "GET" { return .respond(.json(#"{"id":"in1","addonId":"alpha","name":"Фильм","itemId":0,"slow":false,"startSec":12.5,"meta":{"x":1}}"#)) }
            let n = calls.withLock { $0 += 1; return $0 }
            return n < 3 ? .respond(.json(#"{"pending":true}"#, status: 202))
                         : .respond(.json(#"{"mode":"direct","url":"/api/play/input/in1/direct","audio":[],"audioIndex":-1,"subtitles":[],"startSec":12,"durationMs":5400000}"#))
        }
        let info = try await api.inputInfo(id: "in1")
        #expect(info == InputInfo(id: "in1", name: "Фильм", itemId: nil, startSec: 12.5))
        let slept = Mutex<[TimeInterval]>([])
        let r = try await api.playInput(id: "in1", PlayRequest(caps: PlayCaps.apple(av1: false), startSec: 12)) { s in slept.withLock { $0.append(s) } }
        #expect(r.mode == .direct && r.url == "/api/play/input/in1/direct" && r.durationMs == 5_400_000)
        #expect(slept.withLock { $0 } == [1.5, 1.5])
        #expect(stub.requests.filter { $0.method == "POST" }.allSatisfy { $0.path == "/api/play/input/in1" })
    }

    @Test func inputPlayerGivesUpAfterTheBudget() async {
        let (api, stub, _) = client { _ in .respond(.json(#"{"pending":true}"#, status: 202)) }
        let slept = Mutex(0.0)
        await #expect(throws: APIError.self) {
            try await api.playInput(id: "in1", PlayRequest(caps: PlayCaps.apple(av1: false), startSec: 0)) { s in slept.withLock { $0 += s } }
        }
        #expect(slept.withLock { $0 } == 90)
        #expect(stub.requests.count == 61)
    }

    @Test func inputProgressBodyAndSafeIds() async throws {
        let (api, stub, _) = client { _ in .respond(Stub.Response(status: 204)) }
        try await api.inputProgress(id: "in1", positionMs: 5000, durationMs: 9000, keepalive: true)
        let seen = try #require(stub.requests.first)
        #expect(seen.method == "PUT" && seen.path == "/api/play/input/in1/progress")
        let seenBody = try #require(seen.body)
        let body = try #require(JSONSerialization.jsonObject(with: seenBody) as? [String: Any])
        #expect(body["positionMs"] as? Int == 5000 && body["durationMs"] as? Int == 9000 && body["keepalive"] as? Bool == true)
        // without a length the position would read as the end: nothing is sent
        try await api.inputProgress(id: "in1", positionMs: 5000, durationMs: 0, keepalive: true)
        #expect(stub.requests.count == 1)
        // an id that is not a plain segment is never sent
        try await api.inputProgress(id: "../x", positionMs: 1, durationMs: 2, keepalive: false)
        #expect(stub.requests.count == 1)
        await #expect(throws: APIError.notFound(nil)) { try await api.inputInfo(id: "a/b") }
    }
}
