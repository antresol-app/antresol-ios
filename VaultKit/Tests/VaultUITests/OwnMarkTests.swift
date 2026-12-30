import Foundation
import SwiftUI
import Testing
import VaultCore
@testable import VaultUI

/// «Вернуться к своей отметке» on the iPhone and iPad: «Семья» watching on its own profile moved a member's place, and the
/// member goes back to its own mark. The page's action row names the Family's place («Продолжить с 12:00 · Семья») and has
/// a second button under it; on a series page it puts the series' mark back with one POST and plays the own episode from
/// its place; on the page of a title the library lacks it puts the addon's history back, then runs the way at once.
@MainActor
@Suite(.serialized, .mediaCenter) struct OwnMarkTests {
    private let defaults = UserDefaults(suiteName: UUID().uuidString)!
    private let support = FileManager.default.temporaryDirectory.appending(path: "vault-tests-\(UUID().uuidString)")

    private nonisolated static let info = #"""
    {"v":1,"ways":[
      {"id":"w1","label":"Смотреть здесь","icon":"globe","role":"watch","kinds":["movie","series"],"scope":"any","episodes":true}
     ]}
    """#

    private func signedIn(_ server: FakeServer, addons: Bool = false) async throws -> AppModel {
        let m = AppModel(defaults: defaults, tokens: MemoryTokenStore(), session: FakeServer.session(),
                         plainSession: FakeServer.session(), supportDirectory: support)
        m.pathWatch = { _ in {} }
        m.makePlayerEngine = { FakeEngine() }
        await m.connect(address: server.base)
        let admin = try #require(try APIClient.decoder.decode([ProfileSummary].self, from: FakeServer.capture("profiles")).first { $0.hasPassword })
        await m.signIn(admin, password: "fixture-admin", deviceName: "iPhone")
        #expect(m.phase == .main)
        if addons {
            server.route("GET /api/addons/web", body: Data(#"[{"id":"alpha","entry":"/e.js"}]"#.utf8))
            server.route("GET /api/addons/alpha/x/app", body: Data(Self.info.utf8))
        }
        return m
    }

    // MARK: fixtures

    /// A movie the Family watched on to 12:00 of 2:00:00.
    private func movie(progress: Double = 0.1) -> ItemDetail {
        ItemDetail(card: Card(id: 7, kind: "movie", title: "Fixture Two", year: 2021, progress: progress),
                   files: [MediaFile(id: 9, name: "Fixture Two (2021).mkv", size: 1, durationMs: 7_200_000)], tmdbId: 603)
    }

    private func episode(_ n: Int, watched: Bool = false, progress: Double = 0) -> Episode {
        Episode(card: Card(id: Int64(40 + n), kind: "episode", title: "Episode \(n)", progress: progress, seriesId: 500, watched: watched),
                seasonNo: 1, episodeNo: n, durationMs: 2_700_000, watched: watched)
    }

    /// The Family watched E3–E5 on its own profile: the member's series now has E1–E4 watched and E5 under way.
    private func series() -> ItemDetail {
        let eps = [episode(1, watched: true), episode(2, watched: true), episode(3, watched: true), episode(4, watched: true),
                   episode(5, progress: 0.4), episode(6)]
        return ItemDetail(card: Card(id: 500, kind: "series", title: "The Test Show", year: 2021),
                          seasons: [Season(id: 501, number: 1, title: "Сезон 1", episodes: eps)], next: eps[4], tmdbId: 1399)
    }

    private static let familyMovieMark = OwnMarkReturn(libraryItemId: 7, library: OwnMark(itemId: 7, positionMs: 43_000), family: "Семья")
    private static let familySeriesMark = OwnMarkReturn(
        libraryItemId: 500, library: OwnMark(itemId: 42, season: 1, episode: 2, positionMs: 43_000), seriesId: 500, family: "Семья"
    )

    // MARK: the two buttons

    /// The longest name a profile may have (64 bytes: 32 Cyrillic letters).
    private static let longestFamily = "Семья Константинопольских-Старых"

    @Test(arguments: [375.0, 390.0]) func withAnOwnMarkThereAreTwoButtons(width: Double) throws {
        let state = ActionBarState(item: movie(), offline: false, own: Self.familyMovieMark)
        // the pill keeps the Family in a form that fits beside «+» and «…»; the time is on the line under the row
        #expect(state.pillLabel == "Продолжить · Семья")
        #expect(state.shortPlayLabel == "Продолжить · Семья")
        #expect(state.playLabel == "Продолжить с 12:00 · Семья")
        #expect(state.remaining?.hasPrefix("12:00 · ") == true)
        #expect(state.ownLabel == "Вернуться к своей отметке 0:43")
        let view = ActionBar(state: state, inWatchlist: false)
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
        try SnapshotSupport.snapshot("own-mark-action-bar-\(Int(width))", view, width: width)
    }

    /// The longest Family name: the pill keeps «· Семья …» (the button style's two lines, cut at the end), and the row is
    /// no taller than with a short name.
    @Test func theLongestFamilyNameKeepsTheAttribution() throws {
        var mark = Self.familyMovieMark
        mark.family = Self.longestFamily
        #expect(Self.longestFamily.utf8.count <= 64)
        let state = ActionBarState(item: movie(), offline: false, own: mark)
        #expect(state.shortPlayLabel == "Продолжить · " + Self.longestFamily)
        let view = ActionBar(state: state, inWatchlist: false)
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
        let report = try SnapshotSupport.snapshot("own-mark-action-bar-long-375", view, width: 375)
        // one line of buttons, the second button, the line under them: no wrapped pill
        let plain = try SnapshotSupport.snapshot("own-mark-action-bar-375-check", ActionBar(
            state: ActionBarState(item: movie(), offline: false, own: Self.familyMovieMark), inWatchlist: false
        ).padding(.horizontal, 16).padding(.vertical, 4), width: 375)
        #expect(report.height == plain.height)
    }

    /// A series page with the longest Family name: «Продолжить С1, Э5 · …» does not fit, the short form does.
    @Test func aSeriesWithTheLongestFamilyName() throws {
        var mark = Self.familySeriesMark
        mark.family = Self.longestFamily
        let state = ActionBarState(item: series(), offline: false, own: mark)
        #expect(state.shortPlayLabel.hasSuffix(" · " + Self.longestFamily))
        try SnapshotSupport.snapshot("own-mark-series-long-375", ActionBar(state: state, inWatchlist: false)
            .padding(.horizontal, 16).padding(.vertical, 4), width: 375)
    }

    @Test func withoutAnOwnMarkThereIsOne() {
        let state = ActionBarState(item: movie(), offline: false)
        #expect(state.ownLabel == nil)
        #expect(state.pillLabel == "Продолжить")
        #expect(!state.playLabel.contains("Семья"))
    }

    @Test func theWordsInEnglish() {
        #expect(L10n.translate("Вернуться к своей отметке ", to: "en") == "Back to my mark ")
        #expect(L10n.translate("Продолжить с ", to: "en") == "Resume from ")
        #expect(L10n.ownPlace(OwnPlace(season: 1, episode: 2, positionMs: 0, played: true)) == "С1, Э2 просмотрено")
    }

    // MARK: a series page

    @Test func seriesRestoreRewindsToOwnEpisode() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("GET /api/progress/500", body: Data(#"""
        {"positionMs":0,"durationMs":0,"finished":false,"updatedAt":"2026-12-06T20:00:00Z",
         "own":{"itemId":42,"season":1,"episode":2,"positionMs":43000,"played":false},"viaFamily":{"id":9,"name":"Семья"}}
        """#.utf8))
        server.route("POST /api/progress/500/own", body: Data(#"{"positionMs":0,"durationMs":0,"finished":false}"#.utf8))
        var e2 = ItemDetail(card: Card(id: 42, kind: "episode", title: "Episode 2", seriesId: 500),
                            files: [MediaFile(id: 92, name: "e2.mkv", size: 1, durationMs: 2_700_000)])
        e2.card.subtitle = "С1 Э2"
        server.route("GET /api/items/42", body: try APIClient.encoder.encode(e2))
        server.route("GET /api/items/500", body: try APIClient.encoder.encode(series()))

        let own = OwnMarkModel()
        await own.load(item: series(), model: m)
        #expect(own.mark == Self.familySeriesMark)
        let state = ActionBarState(item: series(), offline: false, own: own.mark)
        #expect(state.pillLabel == "Продолжить С1, Э5 · Семья")
        #expect(state.ownLabel == "Вернуться к своей отметке С1, Э2 0:43")
        let view = ActionBar(state: state, inWatchlist: false)
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
        try SnapshotSupport.snapshot("own-mark-series", view, width: 390)

        let start = await own.back(item: series(), model: m)
        #expect(start == .item(id: 42, positionSec: 43))
        #expect(server.requests.filter { $0.method == "POST" && $0.path.hasPrefix("/api/progress/") }.map(\.path) == ["/api/progress/500/own"])
        // the player opens E2 at 0:43, asking nothing of the progress
        #expect(await eventually { m.video?.startSec == 43 })
        #expect(m.video?.item?.id == 42)
        #expect(own.mark == nil)
        m.video?.close()
    }

    /// Review Focus 5: the Family finished the movie; the member goes back to its 0:43 — it plays from there, and what
    /// the page reads afterwards (the server's progress and item) is not «watched», with no mark left.
    @Test func restoreThenPlaysFromOwn() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("GET /api/progress/7", body: Data(#"""
        {"positionMs":7200000,"durationMs":7200000,"finished":true,"updatedAt":"2026-12-06T20:00:00Z",
         "own":{"itemId":7,"positionMs":43000,"played":false},"viaFamily":{"id":9,"name":"Семья"}}
        """#.utf8))
        server.route("GET /api/items/7", body: try APIClient.encoder.encode(movie(progress: 1)))
        let page = try #require(await m.api?.item(id: 7))
        #expect(ActionBarState(item: page, offline: false).watched)
        let own = OwnMarkModel()
        await own.load(item: page, model: m)
        #expect(own.mark?.place == OwnPlace(season: nil, episode: nil, positionMs: 43_000, played: false))

        // the server after the restore: the member's own row is back, the Family's «watched» is gone
        server.route("POST /api/progress/7/own", body: Data(#"""
        {"positionMs":43000,"durationMs":7200000,"finished":false,"updatedAt":"2026-12-07T10:00:00Z","own":null,"viaFamily":null}
        """#.utf8))
        let started = await own.back(item: page, model: m)
        server.route("GET /api/progress/7", body: Data(#"""
        {"positionMs":43000,"durationMs":7200000,"finished":false,"updatedAt":"2026-12-07T10:00:00Z","own":null,"viaFamily":null}
        """#.utf8))
        server.route("GET /api/items/7", body: try APIClient.encoder.encode(movie(progress: 43.0 / 7200)))
        #expect(started == .item(id: 7, positionSec: 43))
        #expect(server.requests.contains { $0.method == "POST" && $0.path == "/api/progress/7/own" })
        // the player starts at 0:43
        #expect(await eventually { m.video?.startSec == 43 })
        // closing it reloads the page (progressVersion): through the endpoints, not watched, no mark
        let version = m.progressVersion
        m.video?.close()
        #expect(await eventually { m.progressVersion != version })
        let progress = try #require(await m.api?.progress(itemId: 7))
        #expect(!progress.finished && progress.positionMs == 43_000 && progress.own == nil)
        let reloaded = try #require(await m.api?.item(id: 7))
        #expect(!ActionBarState(item: reloaded, offline: false).watched)
        await own.load(item: reloaded, model: m)
        #expect(own.mark == nil)
    }

    /// Home's «Продолжить»: nothing is asked when Home loads; the card's mark is looked up when its action is chosen.
    @Test func continueCardsLookTheirMarkUpLazily() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("GET /api/progress/7", body: Data(#"""
        {"positionMs":720000,"durationMs":7200000,"own":{"itemId":7,"positionMs":43000},"viaFamily":{"id":9,"name":"Семья"}}
        """#.utf8))
        server.route("GET /api/progress/500", body: Data(#"{"positionMs":0,"durationMs":0}"#.utf8))
        let movieCard = Card(id: 7, kind: "movie", title: "Fixture Two", progress: 0.1)
        let episodeCard = Card(id: 45, kind: "episode", title: "Episode 5", progress: 0.4, seriesId: 500)
        let marks = HomeOwnMarks()
        let version = m.progressVersion
        // before any lookup: the plain action, and no request at all
        #expect(marks.label(for: movieCard, progressVersion: version, me: Self.member) == "Вернуться к своей отметке")
        #expect(marks.label(for: episodeCard, progressVersion: version, me: Self.member) == "Вернуться к своей отметке")
        #expect(!server.requests.contains { $0.path.hasPrefix("/api/progress/") })
        // a card without a mark: asked by its series, a toast, and the action leaves its menu
        #expect(await marks.back(episodeCard, model: m) == nil)
        #expect(server.requests.filter { $0.path == "/api/progress/500" }.count == 1)
        #expect(m.wayNotice?.text == L10n.noOwnMarkHere)
        #expect(marks.label(for: episodeCard, progressVersion: version, me: Self.member) == nil)
        // a card with one: one lookup, then back and play from 0:43
        server.route("POST /api/progress/7/own", body: Data(#"{"positionMs":43000,"durationMs":7200000,"finished":false}"#.utf8))
        server.route("GET /api/items/7", body: try APIClient.encoder.encode(movie(progress: 43.0 / 7200)))
        #expect(await marks.back(movieCard, model: m) == .item(id: 7, positionSec: 43))
        #expect(server.requests.filter { $0.path == "/api/progress/7" }.count == 1)
        #expect(server.requests.contains { $0.method == "POST" && $0.path == "/api/progress/7/own" })
        #expect(await eventually { m.video?.startSec == 43 })
        m.video?.close()
    }

    static func me(isKid: Bool = false, isFamily: Bool? = nil, families: [Int64]? = nil) -> Me {
        Me(user: User(id: 1, name: "Anna", avatar: "grad-1", hasPassword: false, isAdmin: false, isKid: isKid, maxRating: nil,
                      isFamily: isFamily, families: families), remote: false)
    }

    static let member = me(isFamily: false, families: [9])

    /// Home's action is a Family member's only: a member (a kid too) sees it; a Family profile, a profile outside every
    /// Family, a kid outside one and an older server's profile (no `families`) never do.
    @Test func continueActionIsForFamilyMembersOnly() {
        let marks = HomeOwnMarks()
        let card = Card(id: 7, kind: "movie", title: "Fixture Two", progress: 0.1)
        let plain = "Вернуться к своей отметке"
        #expect(marks.label(for: card, progressVersion: 0, me: Self.member) == plain)
        #expect(marks.label(for: card, progressVersion: 0, me: Self.me(isKid: true, isFamily: false, families: [9])) == plain)
        #expect(marks.label(for: card, progressVersion: 0, me: Self.me(isFamily: true)) == nil)
        #expect(marks.label(for: card, progressVersion: 0, me: Self.me(isFamily: true, families: [9])) == nil)
        #expect(marks.label(for: card, progressVersion: 0, me: Self.me(isFamily: false)) == nil)
        #expect(marks.label(for: card, progressVersion: 0, me: Self.me(isFamily: false, families: [])) == nil)
        #expect(marks.label(for: card, progressVersion: 0, me: Self.me(isKid: true, isFamily: false)) == nil)
        #expect(marks.label(for: card, progressVersion: 0, me: Self.me()) == nil)
        #expect(marks.label(for: card, progressVersion: 0, me: nil) == nil)
    }

    /// Home's restore refused (the mark went meanwhile, 404): the server's words in a toast; a second tap while one runs
    /// sends nothing.
    @Test func continueRestoreRefusalShowsAToastAndDoubleTapsAreOne() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("GET /api/progress/7", body: Data(#"""
        {"positionMs":720000,"durationMs":7200000,"own":{"itemId":7,"positionMs":43000},"viaFamily":{"id":9,"name":"Семья"}}
        """#.utf8))
        server.route("POST /api/progress/7/own", status: 404, body: Data(#"{"error":"Своей отметки нет"}"#.utf8))
        let card = Card(id: 7, kind: "movie", title: "Fixture Two", progress: 0.1)
        let marks = HomeOwnMarks()
        async let first = marks.back(card, model: m)
        async let second = marks.back(card, model: m)
        let results = await [first, second]
        #expect(results == [nil, nil])
        #expect(server.requests.filter { $0.method == "POST" && $0.path == "/api/progress/7/own" }.count == 1)
        #expect(m.wayNotice?.text == "Своей отметки нет")
        #expect(m.wayNotice?.isError == true)
        #expect(!marks.busy)
    }

    /// A chosen place wins over a newer one this device queued (the own mark, just put back).
    @Test func aChosenPlaceIsWhereItStarts() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let sync = try #require(m.progressSync())
        let userId = try #require(m.account?.userId)
        await sync.record(PendingProgress(itemId: 7, userId: userId, at: Date(), positionMs: 2_400_000, durationMs: 7_200_000))
        let c = try #require(m.makeVideoController())
        await c.start(item: movie(), fileIndex: 0, fromStart: false, at: 43)
        #expect(c.startSec == 43)
        #expect(!server.requests.contains { $0.path == "/api/progress/7" })
        c.close()
    }

    // MARK: online

    @Test func onlineRestoresThenRunsQuick() async throws {
        let server = FakeServer()
        let m = try await signedIn(server, addons: true)
        server.route("GET /api/addons/alpha/x/app/own", body: Data(#"""
        {"own":{"season":0,"episode":0,"positionMs":43000},"current":{"season":0,"episode":0,"positionMs":720000},"viaFamily":"Семья"}
        """#.utf8))
        server.route("POST /api/addons/alpha/x/app/own", status: 204, body: Data())
        server.route("POST /api/addons/alpha/x/app/run", body: Data(#"{"done":"Загрузка началась"}"#.utf8))
        let title = ItemDetail(title: TitleInfo(tmdbId: 9001, kind: "movie", title: "Far Away Film", year: 2020))
        let own = OwnMarkModel()
        await own.load(item: title, model: m)
        let state = ActionBarState(item: title, offline: false, own: own.mark, ownCurrent: own.current)
        #expect(state.wayLabel == "Продолжить с 12:00 · Семья")
        #expect(state.ownLabel == "Вернуться к своей отметке 0:43")
        #expect(await own.back(item: title, model: m) == .way(addon: "alpha"))
        #expect(await eventually { server.requests.contains { $0.path == "/api/addons/alpha/x/app/run" } })
        let calls = server.requests.filter { $0.method == "POST" && $0.path.hasPrefix("/api/addons/alpha/x/app/") }
        #expect(calls.map(\.path) == ["/api/addons/alpha/x/app/own", "/api/addons/alpha/x/app/run"])
        #expect(calls[0].json?["tmdbId"] as? Int == 9001)
        #expect(calls[1].json?["quick"] as? Bool == true)
    }

    /// A member with no mark sees no second button, and a refusal of the addon is shown, not played.
    @Test func noMarkNoButtonAndARefusalIsShown() async throws {
        let server = FakeServer()
        let m = try await signedIn(server, addons: true)
        server.route("GET /api/progress/7", body: Data(#"{"positionMs":720000,"durationMs":7200000,"finished":false}"#.utf8))
        let own = OwnMarkModel()
        await own.load(item: movie(), model: m)
        #expect(own.mark == nil)

        server.route("GET /api/addons/alpha/x/app/own", body: Data(#"{"own":{"positionMs":43000},"viaFamily":"Семья"}"#.utf8))
        server.error("POST /api/addons/alpha/x/app/own", status: 409, message: "Своего места здесь нет")
        let title = ItemDetail(title: TitleInfo(tmdbId: 9001, kind: "movie", title: "Far Away Film", year: 2020))
        await own.load(item: title, model: m)
        #expect(own.mark != nil)
        #expect(await own.back(item: title, model: m) == nil)
        #expect(own.problem == "Своего места здесь нет")
        #expect(!server.requests.contains { $0.path == "/api/addons/alpha/x/app/run" })
    }
}
