import Foundation
import Testing
import VaultCore
@testable import VaultUI

/// «Календарь»: the week it shows, and whether «Настройки» offers it.
@MainActor
@Suite(.serialized) struct CalendarTests {
    private let monday = [CalendarDay(date: "2026-11-23", items: [])]
    private let next = [CalendarDay(date: "2026-11-30", items: [])]
    private struct Down: Error {}

    /// The week over New Year names both years, so its months are short.
    @Test func weekOverNewYearHasShortMonths() throws {
        let calendar = Calendar.current
        func day(_ y: Int, _ m: Int, _ d: Int) throws -> Date { try #require(calendar.date(from: DateComponents(year: y, month: m, day: d))) }
        let ordinary = CalendarView.rangeTitle((from: try day(2026, 11, 23), to: try day(2026, 11, 29)))
        #expect(ordinary.contains("ноября"), "\(ordinary)")
        let newYear = CalendarView.rangeTitle((from: try day(2026, 12, 28), to: try day(2027, 1, 3)))
        #expect(!newYear.contains("декабря") && !newYear.contains("января"), "\(newYear)")
    }

    @Test func aSlowWeekNeverShowsTheOneBefore() async throws {
        let week = CalendarWeek()
        await week.load("2026-11-23", fetch: { monday }, failed: { _ in "failed" })
        #expect(week.days == monday)
        // the next week's answer takes its time: the days of the week left go before it comes
        await week.load("2026-11-30", patience: .milliseconds(1), fetch: {
            for _ in 0..<200 where week.days != nil { try await Task.sleep(for: .milliseconds(10)) }
            #expect(week.days == nil)
            return next
        }, failed: { _ in "failed" })
        #expect(week.days == next)
        #expect(week.error == nil)
    }

    @Test func aFailedWeekShowsItsErrorAndTheNextOneClearsIt() async throws {
        let week = CalendarWeek()
        await week.load("2026-11-23", fetch: { monday }, failed: { _ in "failed" })
        await week.load("2026-11-30", fetch: { throw Down() }, failed: { _ in "failed" })
        #expect(week.error == "failed")
        #expect(week.days == nil)
        await week.load("2026-11-23", fetch: {
            #expect(week.error == nil)
            return monday
        }, failed: { _ in "failed" })
        #expect(week.days == monday)
    }

    /// The row of «Настройки» starts from the last answer; only a 404 or a sign-out takes it away.
    @Test func theSettingsRowIsRemembered() async throws {
        let server = FakeServer()
        let m = try await AudioPlayerTests().signedIn(server)
        let account = try #require(m.account)
        func remembered() -> Bool { CalendarAvailability.remembered(account, m.defaults) }
        func check() async -> Bool { await CalendarAvailability.check(m.api, for: account, m.defaults) }
        let path = "GET /api/tracking/calendar"
        #expect(!remembered())
        server.route(path, body: Data(#"{"days":[]}"#.utf8))
        #expect(await check())
        #expect(remembered())
        server.error(path, status: 502, message: "down")
        #expect(await check())
        server.error(path, status: 404, message: "no such page")
        #expect(await !check())
        #expect(!remembered())

        server.route(path, body: Data(#"{"days":[]}"#.utf8))
        #expect(await check())
        server.error("GET /api/me", status: 401, message: "expired")
        m.checkSession()
        await m.sessionCheck?.value
        #expect(m.phase == .profiles)
        #expect(!remembered())
    }
}
