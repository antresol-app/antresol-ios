import Foundation
import Testing
@testable import VaultCore

/// A client on a unique stub host (Bearer "tok").
private func client(_ handler: @escaping @Sendable (Stub.Seen) -> Stub.Outcome) -> (APIClient, Stub) {
    let host = Stub.host()
    let stub = Stub(handler)
    Stub.register(stub, host: host)
    let resolver = AddressResolver(addresses: [URL(string: "http://\(host):8420")!], probe: { _ in nil })
    return (APIClient(resolver: resolver, token: "tok", session: Stub.session(), plainSession: Stub.session()), stub)
}

/// «Семья»: the other profiles' places in an item and «Продолжить с их места»,
/// the server's `/api/items/{id}/family` and `/api/progress/{id}/adopt`.
@Suite struct FamilyTests {
    static let answer = #"""
    {"members":[
      {"userId":2,"name":"Alex","avatar":"grad-3","isKid":false,"itemId":11,"positionMs":2040000,"durationMs":6600000,"fraction":0.31,
       "finished":false,"updatedAt":"2026-11-25T09:30:00Z","season":1,"episode":2,"title":"Two","done":1,"total":8},
      {"userId":3,"name":"Sam","ownerName":"Living room","avatar":"grad-5","photo":"/api/profiles/3/photo?v=1","isKid":true,"itemId":12,
       "positionMs":0,"durationMs":0,"fraction":0,"finished":false,"updatedAt":"2026-11-24T20:00:00Z","season":1,"episode":3,"next":true,"done":2,"total":8},
      {"userId":4,"name":"Kim","avatar":"","itemId":8,"finished":true,"fraction":1,"done":8,"total":8},
      {"userId":5,"name":"no item"},
      {"name":"no profile","itemId":3}
    ]}
    """#

    @Test func decodesMembersAndDropsBrokenOnes() throws {
        struct Answer: Decodable { var members: Lossy<FamilyMember> }
        let list = try APIClient.decoder.decode(Answer.self, from: Data(Self.answer.utf8)).members.values
        #expect(list.map(\.name) == ["Alex", "Sam", "Kim"])
        let alex = list[0]
        #expect(alex.userId == 2 && alex.itemId == 11 && alex.positionMs == 2_040_000 && alex.season == 1 && alex.episode == 2)
        #expect(alex.updatedAt == RFC3339.date(from: "2026-11-25T09:30:00Z"))
        #expect(alex.photo == nil && alex.ownerName == nil && !alex.next && !alex.finished)
        let sam = list[1]
        #expect(sam.ownerName == "Living room" && sam.photo == "/api/profiles/3/photo?v=1" && sam.isKid && sam.next)
        // an empty avatar is the web's last gradient; a missing place reads as not started
        #expect(list[2].avatar == "grad-8" && list[2].finished && list[2].positionMs == 0)
    }

    /// The server writes its times with milliseconds and a zone (`2006-01-02T15:04:05.000Z07:00`).
    @Test func readsTheServersTimeFormat() throws {
        let json = #"{"userId":2,"name":"Alex","itemId":1,"updatedAt":"2026-11-25T09:30:00.123+01:00"}"#
        let m = try APIClient.decoder.decode(FamilyMember.self, from: Data(json.utf8))
        #expect(m.updatedAt == RFC3339.date(from: "2026-11-25T08:30:00.123Z"))
        // a time that is not one reads as «unknown», not as a broken entry
        let odd = try APIClient.decoder.decode(FamilyMember.self, from: Data(#"{"userId":2,"name":"Alex","itemId":1,"updatedAt":"yesterday"}"#.utf8))
        #expect(odd.updatedAt == nil)
    }

    @Test func ringIsTheShareOfASeriesElseOfTheItem() {
        let id: Int64 = 1
        #expect(FamilyMember(userId: 1, name: "A", itemId: id, fraction: 0.3, done: 2, total: 4).ring == 0.5)
        #expect(FamilyMember(userId: 1, name: "A", itemId: id, fraction: 0.3).ring == 0.3)
        #expect(FamilyMember(userId: 1, name: "A", itemId: id, fraction: 1.7).ring == 1)
        #expect(FamilyMember(userId: 1, name: "A", itemId: id, fraction: 0.2, finished: true, done: 1, total: 4).ring == 1)
    }

    @Test func onlyAnUnfinishedPlaceIsTaken() {
        let id: Int64 = 1
        #expect(FamilyMember(userId: 1, name: "A", itemId: id, positionMs: 60_000).adopts)
        #expect(FamilyMember(userId: 1, name: "A", itemId: id, locator: "page:12").adopts)
        // a finished one, a next episode or one without a place: nothing to take
        #expect(!FamilyMember(userId: 1, name: "A", itemId: id, positionMs: 60_000, finished: true).adopts)
        #expect(!FamilyMember(userId: 1, name: "A", itemId: id, next: true).adopts)
        #expect(!FamilyMember(userId: 1, name: "A", itemId: id).adopts)
        #expect(FamilyMember(userId: 1, name: "A", itemId: id, positionMs: 1).hasPlace(in: id))
        #expect(!FamilyMember(userId: 1, name: "A", itemId: id, positionMs: 1).hasPlace(in: 2))
        #expect(!FamilyMember(userId: 1, name: "A", itemId: id, positionMs: 1, finished: true).hasPlace(in: id))
    }

    @Test func familyEndpoint() async throws {
        let body = Self.answer
        let (api, stub) = client { _ in .respond(.json(body)) }
        let list = try await api.family(itemId: 7)
        #expect(list.count == 3)
        let seen = try #require(stub.requests.first)
        #expect(seen.method == "GET" && seen.path == "/api/items/7/family" && seen.header("Authorization") == "Bearer tok")
    }

    @Test func aServerWithoutItListsNobody() async throws {
        let (api, _) = client { _ in .respond(.json(#"{"error":"Не найдено"}"#, status: 404)) }
        #expect(try await api.family(itemId: 7).isEmpty)
        // a kid's answer, and one without the key
        let (kid, _) = client { _ in .respond(.json(#"{"members":[]}"#)) }
        #expect(try await kid.family(itemId: 7).isEmpty)
        let (bare, _) = client { _ in .respond(.json("{}")) }
        #expect(try await bare.family(itemId: 7).isEmpty)
    }

    @Test func otherErrorsAreNotHidden() async {
        let (api, _) = client { _ in .respond(.json(#"{"error":"boom"}"#, status: 500)) }
        await #expect(throws: (any Error).self) { _ = try await api.family(itemId: 7) }
    }

    @Test func adoptWritesOnlyTheCallersProgress() async throws {
        let (api, stub) = client { _ in .respond(.json(#"{"positionMs":2040000,"durationMs":6600000,"finished":false}"#)) }
        try await api.adoptProgress(itemId: 42, from: 7)
        let seen = try #require(stub.requests.first)
        // one POST to the item's adopt: the other profile's id in the body, nothing sent to its own progress
        #expect(stub.requests.count == 1 && seen.method == "POST" && seen.path == "/api/progress/42/adopt")
        let body = try #require(seen.body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        #expect(body.count == 1 && (body["userId"] as? Int) == 7)
    }

    @Test func adoptRefusedStaysAnError() async {
        let (api, _) = client { _ in .respond(.json(#"{"error":"Не найдено"}"#, status: 404)) }
        await #expect(throws: (any Error).self) { try await api.adoptProgress(itemId: 42, from: 7) }
    }

    // MARK: the hold of a jump that is only looked at

    @Test func aHeldJumpSavesTheProfilesOwnPlace() {
        let hold = FamilyHold(pos: 600, from: 2040)
        // at the target and the first seconds after it: still the place before the jump
        #expect(hold.position(at: 2039).pos == 600 && !hold.position(at: 2039).release)
        #expect(hold.position(at: 2044.9).pos == 600 && !hold.position(at: 2044.9).release)
        // played on for five seconds: the real position, the hold is over
        let played = hold.position(at: 2045)
        #expect(played.pos == 2045 && played.release)
        // went somewhere else (a seek before or far after the target)
        #expect(hold.position(at: 100).release && hold.position(at: 100).pos == 100)
    }

    @Test func theReporterSavesTheHeldPlaceUntilThePlayerGoesOn() throws {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var r = ProgressReporter(durationSec: 7200)
        r.hold = FamilyHold(pos: 600, from: 2040)
        // paused at the jump target: this profile's 10:00 is saved, not theirs
        #expect(r.pause(positionSec: 2041, now: t0)?.positionMs == 600_000)
        #expect(r.hold != nil)
        // it played on: the real position, and the hold is gone
        #expect(r.pause(positionSec: 2100, now: t0.addingTimeInterval(60))?.positionMs == 2_100_000)
        #expect(r.hold == nil)
    }

    @Test func theEndIsNeverHeld() throws {
        var r = ProgressReporter(durationSec: 7200)
        r.hold = FamilyHold(pos: 600, from: 7199)
        let event = r.finished(now: Date())
        let e = try #require(event)
        #expect(e.positionMs == 7_200_000 && e.isFinal)
    }
}
