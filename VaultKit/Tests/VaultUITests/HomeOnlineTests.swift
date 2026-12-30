import Foundation
import SwiftUI
import Testing
import VaultCore
@testable import VaultUI

/// Titles watched outside the library on the iPhone and iPad (Family & TV): Главная asks for the addons' and the Family's
/// cards (`/api/home?addons=1&family=1`), a tap on one in «Продолжить» runs the addon's way at once (`quick`, a member's
/// place taken first), «Подробнее» and the other shelves open the title's page by its TMDB id, and that page lists where
/// the others stopped («Anna: 34:00 — продолжить отсюда»). Against the fake server with one addon ("alpha").
@MainActor
@Suite(.serialized, .mediaCenter) struct HomeOnlineTests {
    private let defaults = UserDefaults(suiteName: UUID().uuidString)!
    private let support = FileManager.default.temporaryDirectory.appending(path: "vault-tests-\(UUID().uuidString)")

    private nonisolated static let info = #"""
    {"v":1,"ways":[
      {"id":"w1","label":"Смотреть здесь","icon":"globe","role":"watch","kinds":["movie","series"],"scope":"any","episodes":true}
     ]}
    """#

    /// The addon's own place in a film off the library, Anna's in a show (the Family's «Продолжить»), a library film;
    /// «Вышло новое» with a followed title no addon sent.
    private nonisolated static let home = #"""
    {"hero":[{"id":7,"kind":"movie","title":"Film","onServer":true}],
     "shelves":[
      {"id":"continue","title":"Продолжить","cards":[
        {"id":0,"kind":"movie","title":"Far Away Film","subtitle":"0:10:00","tmdbKind":"movie","tmdbId":9001,"resumeSec":600,
         "addonId":"alpha","key":"addon:alpha:movie-9001","onServer":false},
        {"id":0,"kind":"series","title":"Far Away Show","subtitle":"Anna · 0:43","tmdbKind":"series","tmdbId":9002,"season":1,"episode":2,
         "addonId":"alpha","key":"addon:alpha:series-9002","onServer":false,
         "viewer":{"userId":2,"name":"Anna","avatar":"grad-2","positionMs":43000}},
        {"id":7,"kind":"movie","title":"Film","progress":0.4,"onServer":true}]},
      {"id":"tracked-new","title":"Вышло новое","cards":[
        {"id":0,"kind":"series","title":"Other Far Show","tmdbKind":"series","tmdbId":9003,"season":2,"episode":1,"onServer":false}]}
     ]}
    """#

    private func signedIn(_ server: FakeServer, addons: Bool = true) async throws -> AppModel {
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
        server.route("GET /api/home", body: Data(Self.home.utf8))
        return m
    }

    private func runs(_ server: FakeServer) -> [[String: Any]] {
        server.requests.filter { $0.path == "/api/addons/alpha/x/app/run" }.compactMap(\.json)
    }

    private func card(_ m: AppModel, _ title: String) throws -> Card {
        try #require(m.home?.shelves.first { $0.id == "continue" }?.cards.first { $0.title == title })
    }

    // MARK: Главная

    @Test func homeAsksForTheAddonsAndTheFamilyAndListsTheOnlineCards() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.loadHome()
        let asked = try #require(server.requests.last { $0.path == "/api/home" })
        #expect(asked.value("addons") == "1" && asked.value("family") == "1")
        let cont = try #require(m.home?.shelves.first { $0.id == "continue" })
        #expect(cont.cards.map(\.title) == ["Far Away Film", "Far Away Show", "Film"])
        // a tap starts the online cards and resumes the library's; the own-mark lookups go by the library's alone
        #expect(cont.cards.map(ShelfView.startsOnTap) == [true, true, true])
        #expect(cont.cards.map(ShelfView.resumes) == [false, false, true])
        // «Подробнее», the zoom and every other shelf open a title off the library by its TMDB id, never `/api/items/0`
        #expect(Route.of(cont.cards[0]) == .title(kind: "movie", tmdbId: 9001))
        #expect(Route.of(cont.cards[1]) == .title(kind: "series", tmdbId: 9002))
        #expect(Route.of(cont.cards[2]) == .item(7))
        let followed = try #require(m.home?.shelves.first { $0.id == "tracked-new" }?.cards.first)
        #expect(Route.of(followed) == .title(kind: "series", tmdbId: 9003) && followed.onlineStart == nil)
        #expect(m.home?.hero.map(\.id) == [7])
    }

    @Test func aTapOnTheAddonsOwnPlaceRunsItsWayAtOnceForTheTitle() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.loadHome()
        server.route("POST /api/addons/alpha/x/app/run", body: Data(#"{"done":"ok"}"#.utf8))
        var opened = false
        m.playOnline(try card(m, "Far Away Film")) { opened = true }
        #expect(await eventually { !runs(server).isEmpty })
        let run = try #require(runs(server).first)
        #expect(run["quick"] as? Bool == true && run["kind"] as? String == "movie" && run["tmdbId"] as? Int == 9001)
        // the title, not an episode; nobody's place was taken
        #expect(run["season"] == nil && run["way"] as? String == "w1")
        #expect(!server.requests.contains { $0.path.hasSuffix("/adopt") })
        #expect(!opened)
    }

    @Test func aTapOnAMembersPlaceTakesItBeforeTheWayPlaysOn() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.loadHome()
        server.route("POST /api/title/series/9002/adopt", status: 204, body: Data())
        server.route("POST /api/addons/alpha/x/app/run", body: Data(#"{"done":"ok"}"#.utf8))
        m.playOnline(try card(m, "Far Away Show")) {}
        #expect(await eventually { !runs(server).isEmpty })
        let order = server.requests.map(\.path).filter { $0 == "/api/title/series/9002/adopt" || $0 == "/api/addons/alpha/x/app/run" }
        #expect(order == ["/api/title/series/9002/adopt", "/api/addons/alpha/x/app/run"])
        let adopt = try #require(server.requests.first { $0.path == "/api/title/series/9002/adopt" }?.json)
        #expect(adopt["userId"] as? Int == 2 && adopt["addonId"] as? String == "alpha")
        let run = try #require(runs(server).first)
        #expect(run["quick"] as? Bool == true && run["tmdbId"] as? Int == 9002 && run["season"] == nil)
    }

    /// A member's place the addon refuses to take: nothing plays, the addon's words show, and the title's page opens.
    @Test func anAddonsRefusalIsShownInItsWordsAndThePageOpens() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.loadHome()
        server.error("POST /api/title/series/9002/adopt", status: 409, message: "Серия недоступна")
        var opened = 0
        m.playOnline(try card(m, "Far Away Show")) { opened += 1 }
        #expect(await eventually { opened == 1 })
        #expect(m.wayNotice?.text == "Серия недоступна" && m.wayNotice?.isError == true)
        #expect(runs(server).isEmpty && m.wayBusy == nil && !m.onlineStarting)
    }

    /// The addon (or the server) answers the quick run with an error: its words show, and the title's page opens.
    @Test(arguments: [409, 500, 404]) func aRunThatFailsOpensTheTitlesPage(status: Int) async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.loadHome()
        server.error("POST /api/addons/alpha/x/app/run", status: status, message: "Источник недоступен")
        var opened = 0
        m.playOnline(try card(m, "Far Away Film")) { opened += 1 }
        #expect(await eventually { opened == 1 })
        #expect(runs(server).count == 1 && runs(server).first?["quick"] as? Bool == true)
        #expect(m.wayNotice?.text == "Источник недоступен" && m.wayNotice?.isError == true)
        #expect(m.wayBusy == nil && !m.onlineStarting && m.wayPicker == nil)
        // the page opened once; the next tap starts again
        try await Task.sleep(for: .milliseconds(100))
        #expect(opened == 1)
    }

    /// A member's place is taken, and then the run fails: the page opens (the place stays taken).
    @Test func aRunThatFailsAfterTheMembersPlaceWasTakenOpensTheTitlesPage() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.loadHome()
        server.route("POST /api/title/series/9002/adopt", status: 204, body: Data())
        server.error("POST /api/addons/alpha/x/app/run", status: 500, message: "Источник недоступен")
        var opened = 0
        m.playOnline(try card(m, "Far Away Show")) { opened += 1 }
        #expect(await eventually { opened == 1 })
        #expect(server.requests.contains { $0.path == "/api/title/series/9002/adopt" } && runs(server).count == 1)
        #expect(m.wayNotice?.text == "Источник недоступен" && m.wayBusy == nil && !m.onlineStarting)
    }

    /// No remembered choice: the quick run answers `pick`, and the way's step sheet opens (not a failure: no page).
    @Test func anAddonThatNeedsAChoiceOpensTheChoice() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.loadHome()
        server.route("POST /api/addons/alpha/x/app/run", body: Data(#"{"pick":true}"#.utf8))
        var opened = false
        m.playOnline(try card(m, "Far Away Film")) { opened = true }
        #expect(await eventually { m.wayPicker != nil })
        #expect(runs(server).first?["quick"] as? Bool == true)
        try await Task.sleep(for: .milliseconds(100))
        #expect(!opened && m.wayNotice == nil && m.wayBusy == nil)
        m.closeWayPicker()
    }

    /// An error the whole app answers goes through `consume`, and the page does not open: the session is gone (401).
    @Test func aRunThatFindsTheSessionGoneDoesNotOpenThePage() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.loadHome()
        server.error("POST /api/addons/alpha/x/app/run", status: 401, message: "Нужно войти")
        server.error("GET /api/me", status: 401, message: "Нужно войти")
        var opened = false
        m.playOnline(try card(m, "Far Away Film")) { opened = true }
        #expect(await eventually { !runs(server).isEmpty && !m.onlineStarting && m.wayBusy == nil })
        await m.sessionCheck?.value
        #expect(m.phase == .profiles)
        #expect(!opened)
    }

    /// … and the profile is blocked from here (403 remote-passwordless), on the run and on taking a member's place.
    @Test(arguments: ["run", "adopt"]) func aStartThatFindsTheProfileBlockedDoesNotOpenThePage(failing: String) async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.loadHome()
        let msg = "Для входа не из дома у профиля должен быть пароль."
        let blocked = ["X-Vault-Error": "remote-passwordless"]
        if failing == "run" {
            server.error("POST /api/addons/alpha/x/app/run", status: 403, message: msg, headers: blocked)
        } else {
            server.error("POST /api/title/series/9002/adopt", status: 403, message: msg, headers: blocked)
        }
        var opened = false
        m.playOnline(try card(m, failing == "run" ? "Far Away Film" : "Far Away Show")) { opened = true }
        #expect(await eventually { m.phase == .blocked(msg) })
        #expect(await eventually { m.wayBusy == nil && !m.onlineStarting })
        try await Task.sleep(for: .milliseconds(100))
        #expect(!opened)
    }

    /// The server is out of reach: the app goes offline (`consume`), and no page opens.
    @Test(arguments: ["Far Away Film", "Far Away Show"]) func aStartThatFindsTheServerOutOfReachDoesNotOpenThePage(title: String) async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.loadHome()
        // the ways are known; then the network goes
        await m.ensureWays()
        server.offline.withLock { $0 = true }
        var opened = false
        m.playOnline(try card(m, title)) { opened = true }
        #expect(await eventually { m.isOffline })
        #expect(await eventually { m.wayBusy == nil && !m.onlineStarting })
        try await Task.sleep(for: .milliseconds(100))
        #expect(!opened)
    }

    /// Without addons (a kid's profile is never asked for them, a server without any) nothing runs: the page opens.
    @Test func withoutAWayForItTheTitlesPageOpens() async throws {
        let server = FakeServer()
        let m = try await signedIn(server, addons: false)
        await m.loadHome()
        var opened = false
        m.playOnline(try card(m, "Far Away Film")) { opened = true }
        #expect(await eventually { opened })
        #expect(runs(server).isEmpty)
    }

    /// A second tap while the first start is on its way (the ways looked up, the run asked for) does nothing.
    @Test func aSecondTapWaitsForTheFirstStart() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.loadHome()
        server.respond { seen in
            guard seen.path == "/api/addons/alpha/x/app/run" else { return nil }
            return ((200, [:], Data(#"{"done":"ok"}"#.utf8)), 0.3)
        }
        let film = try card(m, "Far Away Film"), show = try card(m, "Far Away Show")
        m.playOnline(film) {}
        m.playOnline(film) {}
        m.playOnline(show) {}
        #expect(m.onlineStarting)
        #expect(await eventually { !m.onlineStarting && m.wayBusy == nil && m.wayNotice != nil })
        #expect(server.requests.filter { $0.path == "/api/addons/alpha/x/app/run" }.count == 1)
        #expect(!server.requests.contains { $0.path.hasSuffix("/adopt") })
        // resolved: the next tap starts again
        m.playOnline(film) {}
        #expect(await eventually { server.requests.filter { $0.path == "/api/addons/alpha/x/app/run" }.count == 2 })
    }

    /// A followed title no addon sent opens its page even while another card's start is on its way.
    @Test func aCardNoAddonCanStartOpensItsPageWhileAWayRuns() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        m.onlineStarting = true
        defer { m.onlineStarting = false }
        var opened = false
        m.playOnline(Card(id: 0, kind: "series", title: "Followed Show")) { opened = true }
        #expect(opened)
    }

    /// Without a way for the card, two quick taps open its page once.
    @Test func twoTapsWithoutAWayOpenThePageOnce() async throws {
        let server = FakeServer()
        let m = try await signedIn(server, addons: false)
        await m.loadHome()
        var opened = 0
        m.playOnline(try card(m, "Far Away Film")) { opened += 1 }
        m.playOnline(try card(m, "Far Away Film")) { opened += 1 }
        #expect(await eventually { !m.onlineStarting })
        #expect(opened == 1)
    }

    /// A reload after a library event or a closed player asks for the library's Home alone, and keeps the online cards.
    @Test func aBackgroundReloadKeepsTheOnlineCardsWithoutAskingTheAddons() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.loadHome()
        await m.loadHome(quiet: true, online: false)
        let asked = try #require(server.requests.last { $0.path == "/api/home" })
        #expect(asked.query.isEmpty)
        #expect(m.home?.shelves.first { $0.id == "continue" }?.cards.map(\.title) == ["Far Away Film", "Far Away Show", "Film"])
        #expect(m.home?.shelves.first { $0.id == "tracked-new" }?.cards.map(\.title) == ["Other Far Show"])
        // Главная's own refresh asks again
        await m.loadHome(quiet: true)
        #expect(server.requests.last { $0.path == "/api/home" }?.value("addons") == "1")
    }

    /// One title from two addons is two tiles on one shelf: each is its own zoom source, and a tap notes the one tapped.
    @Test func twoCardsOfOneTitleAreTwoZoomSources() {
        let zoom = ZoomTransition(namespace: Namespace().wrappedValue, tab: .home)
        let a = Card(id: 0, kind: "series", title: "S", tmdbKind: "series", tmdbId: 9002, addonId: "alpha", key: "addon:alpha:series-9002")
        let b = Card(id: 0, kind: "series", title: "S", tmdbKind: "series", tmdbId: 9002, addonId: "beta", key: "addon:beta:series-9002")
        #expect(Route.of(a) == Route.of(b))
        #expect(zoom.source(Route.of(a), context: "continue", tile: a.shelfKey) != zoom.source(Route.of(b), context: "continue", tile: b.shelfKey))
        ZoomNote(zoom: zoom, context: "continue")(b) { _ in }
        #expect(zoom.openedSource(Route.of(b)) == zoom.source(Route.of(b), context: "continue", tile: b.shelfKey))
    }

    @Test(arguments: [375.0, 820.0]) func snapshotOfContinueWithOnlineCards(width: Double) async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.loadHome()
        let shelf = try #require(m.home?.shelves.first { $0.id == "continue" })
        // the shelf's title and its wide tiles side by side (ImageRenderer draws no scroll view's content)
        let tile = width < 600 ? 300.0 : 360.0
        let view = VStack(alignment: .leading, spacing: Tokens.Spacing.s3) {
            SectionHeader(shelf.title)
            HStack(alignment: .top, spacing: Tokens.Spacing.s4) {
                ForEach(shelf.cards, id: \.shelfKey) { CardView(card: $0, variant: ShelfView.variant(for: shelf)).frame(width: tile) }
            }
        }
        .padding(Tokens.Spacing.gutter)
        .frame(width: width, alignment: .leading)
        .clipped()
        try SnapshotSupport.snapshot("task6-ios-home-\(Int(width))", view, width: width)
    }

    // MARK: the page of a title off the library

    private nonisolated static let family = #"""
    {"members":[
      {"userId":2,"name":"Anna","avatar":"grad-3","itemId":0,"addonId":"alpha","positionMs":2040000,"durationMs":6600000,"fraction":0.31},
      {"userId":3,"name":"Boris","avatar":"grad-4","itemId":0,"addonId":"alpha","positionMs":5400000,"durationMs":5400000,"finished":true}
    ]}
    """#

    @Test func theFamilysPlacesInATitleOffTheLibrary() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("GET /api/title/movie/9001/family", body: Data(Self.family.utf8))
        let family = FamilyModel()
        await family.load(title: "movie", tmdbId: 9001, model: m)
        #expect(family.members.map(\.name) == ["Anna", "Boris"])
        // only Anna has a place to continue from (Boris finished)
        let rows = TitleFamilyLines.rows(family.members)
        #expect(rows.map(\.name) == ["Anna"])
        #expect(FamilyText.stoppedAt(.movie, rows[0]) == "Anna: 34:00 — продолжить отсюда")
        let series = FamilyMember(userId: 3, name: "Boris", itemId: 0, positionMs: 3_723_000, season: 1, episode: 2, addonId: "alpha")
        #expect(FamilyText.stoppedAt(.series, series) == "Boris: С1, Э2 · 1:02:03 — продолжить отсюда")

        // the line continues from there: the place is taken, then the way runs at once
        server.route("POST /api/title/movie/9001/adopt", status: 204, body: Data())
        server.route("POST /api/addons/alpha/x/app/run", body: Data(#"{"done":"ok"}"#.utf8))
        await m.ensureWays()
        let entry = try #require(m.watchWay(of: "alpha", for: WayTarget(kind: "movie", tmdbId: 9001)))
        #expect(await family.takeTitle(rows[0], kind: "movie", tmdbId: 9001, model: m))
        m.startWay(entry, subject: WaySubject(target: WayTarget(kind: "movie", tmdbId: 9001), title: "Far Away Film", inLibrary: false), choose: false)
        #expect(await eventually { !runs(server).isEmpty })
        let adopt = try #require(server.requests.first { $0.path == "/api/title/movie/9001/adopt" }?.json)
        #expect(adopt["userId"] as? Int == 2 && adopt["addonId"] as? String == "alpha")
        #expect(runs(server).first?["quick"] as? Bool == true)
    }

    @Test func anOlderCoreListsNobodyAndTheRefusalIsShown() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        // no route: the older core answers 404
        let family = FamilyModel()
        await family.load(title: "series", tmdbId: 9002, model: m)
        #expect(family.members.isEmpty)
        server.route("GET /api/title/series/9002/family", body: Data(Self.family.utf8))
        await family.load(title: "series", tmdbId: 9002, model: m)
        server.error("POST /api/title/series/9002/adopt", status: 409, message: "Серия недоступна")
        #expect(!(await family.takeTitle(family.members[0], kind: "series", tmdbId: 9002, model: m)))
        #expect(family.problem == "Серия недоступна" && family.busy == nil)
    }

    @Test(arguments: [375.0, 820.0]) func snapshotOfTheTitlePagesFamily(width: Double) async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("GET /api/title/movie/9001/family", body: Data(Self.family.utf8))
        let family = FamilyModel()
        await family.load(title: "movie", tmdbId: 9001, model: m)
        let view = VStack(alignment: .leading, spacing: Tokens.Spacing.s5) {
            Text("Far Away Film").font(Tokens.Typography.screenTitle).foregroundStyle(Tokens.Colors.label)
            ActionButton(L10n.watch, systemImage: "globe", role: .primary, fill: true) {}
            TitleFamilyLines(kind: .movie, family: family) { _ in }
        }
        .padding(Tokens.Spacing.gutter)
        try SnapshotSupport.snapshot("task6-ios-title-family-\(Int(width))", view, width: width)
    }
}
