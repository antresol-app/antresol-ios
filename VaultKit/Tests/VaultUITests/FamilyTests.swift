import Foundation
import Testing
import VaultCore
@testable import VaultUI

/// «Семья»: the words of a place and of the jump (the tests run in Russian), and the page's
/// model: who is listed, and that taking a place writes only this profile's own progress.
@MainActor
@Suite struct FamilyTests {
    private func member(_ over: (inout FamilyMember) -> Void = { _ in }) -> FamilyMember {
        var m = FamilyMember(userId: 2, name: "Мама", itemId: 10)
        over(&m)
        return m
    }

    // MARK: words

    @Test func whereTheyAre() {
        #expect(FamilyText.place(.movie, member { $0.positionMs = 34 * 60_000; $0.durationMs = 110 * 60_000 }) == "34 мин из 1 ч 50 мин")
        // under half a minute: the clock
        #expect(FamilyText.place(.movie, member { $0.positionMs = 20_000; $0.durationMs = 110 * 60_000 }) == "0:20 из 1 ч 50 мин")
        #expect(FamilyText.place(.series, member { $0.season = 1; $0.episode = 2; $0.positionMs = 17 * 60_000 }) == "С1, Э2 · 17 мин")
        #expect(FamilyText.place(.series, member { $0.season = 1; $0.episode = 3; $0.next = true }) == "Далее: С1, Э3")
        #expect(FamilyText.place(.series, member { $0.season = 0; $0.episode = 1; $0.positionMs = 60_000 }) == "Спецвыпуск 1 · 1 мин")
        #expect(FamilyText.place(.book, member { $0.page = 120; $0.pages = 300 }) == "стр. 120 из 300")
        #expect(FamilyText.place(.book, member { $0.page = 120 }) == "стр. 120")
        #expect(FamilyText.place(.book, member { $0.locator = "epubcfi(/6/4)"; $0.fraction = 0.42 }) == "42\u{00A0}%")
        #expect(FamilyText.place(.comic, member { $0.volume = 3; $0.page = 12; $0.pages = 40 }) == "Том 3 · стр. 12 из 40")
        #expect(FamilyText.place(.comic, member { $0.volume = 4; $0.next = true }) == "Далее: Том 4")
        let chapters = [0, 60_000, 120_000].enumerated().map { BookChapter(idx: $0, title: "", fileId: 1, startMs: Int64($1), endMs: Int64($1) + 60_000) }
        #expect(FamilyText.place(.audiobook, member { $0.positionMs = 90_000; $0.fraction = 0.5 }, chapters: chapters) == "Глава 2 · 50\u{00A0}%")
        #expect(FamilyText.place(.audiobook, member { $0.positionMs = 90_000; $0.fraction = 0.5 }) == "50\u{00A0}%")
    }

    @Test func whenEverythingIsDone() {
        #expect(FamilyText.place(.movie, member { $0.finished = true }) == "Просмотрено")
        #expect(FamilyText.place(.series, member { $0.finished = true }) == "Всё просмотрено")
        #expect(FamilyText.place(.book, member { $0.finished = true }) == "Прочитано")
        #expect(FamilyText.place(.comic, member { $0.finished = true }) == "Прочитано")
        #expect(FamilyText.place(.audiobook, member { $0.finished = true }) == "Прослушано")
    }

    @Test func theJumpsLabel() {
        #expect(FamilyText.jumpLabel(.movie, member { $0.positionMs = 60_000 }) == "Продолжить с их места")
        #expect(FamilyText.jumpLabel(.audiobook, member { $0.positionMs = 60_000 }) == "Продолжить с их места")
        #expect(FamilyText.jumpLabel(.series, member { $0.season = 1; $0.episode = 2; $0.positionMs = 60_000 }) == "Продолжить с их места")
        // an episode nobody started: there is no place to continue from, it just starts
        #expect(FamilyText.jumpLabel(.series, member { $0.season = 1; $0.episode = 3; $0.next = true }) == "Смотреть С1, Э3")
        #expect(FamilyText.jumpLabel(.comic, member { $0.volume = 4; $0.next = true }) == "Читать: Том 4")
        #expect(FamilyText.jumpLabel(.comic, member { $0.volume = 4; $0.locator = "page:3"; $0.page = 3 }) == "Продолжить с их места")
        #expect(FamilyText.jumpLabel(.book, member { $0.locator = "epubcfi(/6/4)" }) == "Продолжить с их места")
        // nothing to continue: finished, or no place yet
        #expect(FamilyText.jumpLabel(.movie, member { $0.finished = true; $0.positionMs = 60_000 }) == "")
        #expect(FamilyText.jumpLabel(.movie, member()) == "")
        #expect(FamilyText.jumpLabel(.book, member()) == "")
    }

    @Test func theFoldedLineNamesTheFirstAndCountsTheRest() {
        let list = [member { $0.positionMs = 34 * 60_000; $0.durationMs = 110 * 60_000 },
                    member { $0.userId = 3; $0.name = "Папа"; $0.finished = true }]
        #expect(FamilyText.summary(.movie, list) == "Мама · 34 мин из 1 ч 50 мин")
        #expect(FamilyText.lineAria(.movie, list) == "Семья: Мама · 34 мин из 1 ч 50 мин, ещё 1")
        #expect(FamilyText.summary(.movie, []) == "")
        // a device's managed account names its person
        #expect(FamilyText.name(member { $0.name = "Гостиная"; $0.ownerName = "Папа" }) == "Гостиная · Папа")
        #expect(FamilyText.name(member()) == "Мама")
    }

    @Test func aPlaceWithNoPositionStartsFromTheBeginning() {
        #expect(FamilyText.startsFromBeginning(member { $0.next = true }))
        #expect(FamilyText.startsFromBeginning(member()))
        #expect(!FamilyText.startsFromBeginning(member { $0.positionMs = 1 }))
    }

    @Test func howLongAgo() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func ago(_ s: Double) -> String { L10n.familyAgo(now.addingTimeInterval(-s), now: now) }
        #expect(ago(10) == "только что")
        #expect(ago(5 * 60) == "5 мин назад")
        #expect(ago(2 * 3600 + 60) == "2 ч назад")
        #expect(ago(30 * 3600) == "вчера")
        #expect(!ago(5 * 86_400).isEmpty && !ago(5 * 86_400).contains("назад"))
    }

    @Test func englishWordsAreEnglish() {
        for (ru, en) in [("Семья", "Family"), ("Продолжить с их места", "Continue from Their Place"), ("только что", "just now")] {
            #expect(L10n.translate(ru, to: "en") == en)
        }
    }

    // MARK: the page's model

    private func signedIn(_ server: FakeServer) async throws -> AppModel {
        let m = AppModel(defaults: UserDefaults(suiteName: UUID().uuidString)!, tokens: MemoryTokenStore(), session: FakeServer.session(),
                         plainSession: FakeServer.session(),
                         supportDirectory: FileManager.default.temporaryDirectory.appending(path: "vault-tests-\(UUID().uuidString)"))
        m.pathWatch = { _ in {} }
        await m.connect(address: server.base)
        let admin = try #require(try APIClient.decoder.decode([ProfileSummary].self, from: FakeServer.capture("profiles")).first { $0.hasPassword })
        await m.signIn(admin, password: "fixture-admin", deviceName: "iPhone")
        #expect(m.phase == .main)
        return m
    }

    static let answer = #"""
    {"members":[{"userId":2,"name":"Alex","avatar":"grad-3","itemId":11,"positionMs":2040000,"durationMs":6600000,"fraction":0.3,"updatedAt":"2026-11-25T09:30:00Z"},
                {"userId":3,"name":"Sam","avatar":"grad-5","itemId":11,"finished":true,"fraction":1}]}
    """#

    @Test func theModelListsWhoIsThere() async throws {
        let server = FakeServer()
        server.route("GET /api/items/11/family", body: Data(Self.answer.utf8))
        let m = try await signedIn(server)
        let family = FamilyModel()
        await family.load(item: 11, model: m)
        #expect(family.members.map(\.name) == ["Alex", "Sam"])
        // another item: the old list is not shown while the new one is asked
        server.route("GET /api/items/12/family", body: Data(#"{"members":[]}"#.utf8))
        await family.load(item: 12, model: m)
        #expect(family.members.isEmpty)
        // a page the library lacks asks nothing
        let before = server.requests.count
        await family.load(item: 0, model: m)
        #expect(server.requests.count == before)
    }

    @Test func aFailedAskLeavesThePageAsItWas() async throws {
        let server = FakeServer()
        server.route("GET /api/items/11/family", body: Data(Self.answer.utf8))
        let m = try await signedIn(server)
        let family = FamilyModel()
        await family.load(item: 11, model: m)
        server.error("GET /api/items/11/family", status: 500, message: "boom")
        await family.load(item: 11, model: m)
        #expect(family.members.count == 2)
        // an older server has no such page: nobody is listed
        server.error("GET /api/items/13/family", status: 404, message: "Не найдено")
        await family.load(item: 13, model: m)
        #expect(family.members.isEmpty)
    }

    @Test func aKidIsNotEvenAsked() async throws {
        let server = FakeServer()
        server.routeKidSignIn()
        server.route("GET /api/me", body: Data(#"{"id":2,"name":"Ребёнок","avatar":"grad-2","hasPassword":false,"isAdmin":false,"isKid":true,"maxRating":null,"remote":false}"#.utf8))
        server.route("GET /api/items/11/family", body: Data(Self.answer.utf8))
        let m = AppModel(defaults: UserDefaults(suiteName: UUID().uuidString)!, tokens: MemoryTokenStore(), session: FakeServer.session(),
                         plainSession: FakeServer.session(),
                         supportDirectory: FileManager.default.temporaryDirectory.appending(path: "vault-tests-\(UUID().uuidString)"))
        m.pathWatch = { _ in {} }
        await m.connect(address: server.base)
        let kid = try #require(m.profiles.first { !$0.hasPassword })
        await m.signIn(kid, password: nil, deviceName: "iPhone")
        #expect(m.me?.isKid == true)
        let family = FamilyModel()
        await family.load(item: 11, model: m)
        #expect(family.members.isEmpty && !server.requests.contains { $0.path == "/api/items/11/family" })
    }

    @Test func takingAPlaceWritesOnlyThisProfilesProgressThenOpens() async throws {
        let server = FakeServer()
        server.route("GET /api/items/11/family", body: Data(Self.answer.utf8))
        server.route("POST /api/progress/11/adopt", body: Data(#"{"positionMs":2040000,"durationMs":6600000,"finished":false}"#.utf8))
        let m = try await signedIn(server)
        let family = FamilyModel()
        await family.load(item: 11, model: m)
        let alex = try #require(family.members.first)
        #expect(await family.take(alex, model: m))
        let adopt = try #require(server.requests.last { $0.path == "/api/progress/11/adopt" })
        #expect(adopt.method == "POST" && adopt.json?["userId"] as? Int == 2)
        // nothing was written to anyone's progress but through the adopt call
        #expect(!server.requests.contains { $0.method == "PUT" })
        #expect(family.busy == nil && family.problem == nil)
    }

    @Test func aNextEpisodeStartsWithoutTakingAnything() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let family = FamilyModel()
        let next = member { $0.itemId = 12; $0.season = 1; $0.episode = 3; $0.next = true }
        #expect(await family.take(next, model: m))
        #expect(!server.requests.contains { $0.path.hasSuffix("/adopt") })
        // nor does a finished profile's
        #expect(await family.take(member { $0.finished = true; $0.positionMs = 5 }, model: m))
        #expect(!server.requests.contains { $0.path.hasSuffix("/adopt") })
    }

    @Test func aRefusedTakeStaysOnTheListWithTheServersWords() async throws {
        let server = FakeServer()
        server.error("POST /api/progress/11/adopt", status: 404, message: "Не найдено")
        let m = try await signedIn(server)
        let family = FamilyModel()
        let alex = member { $0.userId = 2; $0.itemId = 11; $0.positionMs = 60_000 }
        #expect(await !family.take(alex, model: m))
        #expect(family.problem == "Не найдено" && family.busy == nil)
        family.clearProblem()
        #expect(family.problem == nil)
    }
}
