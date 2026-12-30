import Foundation

extension APIClient {
    /// `GET /api/tracking/calendar?from&to` (YYYY-MM-DD, at most 42 days):
    /// what comes out of the titles the profile follows, by day.
    public func trackingCalendar(from: Date, to: Date) async throws -> [CalendarDay] {
        let body: CalendarBody = try await get("/api/tracking/calendar", query: [URLQueryItem(name: "from", value: CalendarDay.ymd(from)),
                                                                                  URLQueryItem(name: "to", value: CalendarDay.ymd(to))])
        return body.days
    }
}
