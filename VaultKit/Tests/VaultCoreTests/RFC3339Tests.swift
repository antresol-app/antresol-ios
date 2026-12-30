import Foundation
import Testing
@testable import VaultCore

@Suite struct RFC3339Tests {
    private let instant = Date(timeIntervalSince1970: 1_792_956_600) // 2026-10-25T19:30:00Z

    @Test func rfc3339EncodesMillis() {
        let s = RFC3339.string(from: instant.addingTimeInterval(0.123))
        #expect(s == "2026-10-25T19:30:00.123Z")
        #expect(s.range(of: #"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z$"#, options: .regularExpression) != nil)
        #expect(RFC3339.string(from: instant) == "2026-10-25T19:30:00.000Z")
        // never rounds up into the next second
        #expect(RFC3339.string(from: instant.addingTimeInterval(0.9999)) == "2026-10-25T19:30:00.999Z")
    }

    @Test func rfc3339DecodesGoForms() throws {
        func ms(_ s: String) throws -> Int64 {
            let d = try #require(RFC3339.date(from: s), "\(s)")
            return Int64((d.timeIntervalSince1970 * 1000).rounded())
        }
        let base = Int64(instant.timeIntervalSince1970) * 1000
        #expect(try ms("2026-10-25T19:30:00Z") == base)
        #expect(try ms("2026-10-25T19:30:00.5Z") == base + 500)
        #expect(try ms("2026-10-25T19:30:00.123456789Z") == base + 123)
        #expect(try ms("2026-10-25T22:30:00+03:00") == base)
        #expect(try ms("2026-10-25T19:30:00+03:00") == base - 3 * 3_600_000)
        #expect(try ms("2026-10-25T16:00:00.25-03:30") == base + 250)
        let nanos = try #require(RFC3339.date(from: "2026-10-25T19:30:00.123456789Z"))
        #expect(abs(nanos.timeIntervalSince(instant) - 0.123456789) < 0.000001)
    }

    @Test func rfc3339RejectsGarbage() {
        for s in ["", "2026-10-25", "2026-10-25T19:30:00", "2026-10-25T19:30:00.Z", "2026-10-25T19:30:00.1234567890Z", "2026-13-25T19:30:00Z", "x2026-10-25T19:30:00Z"] {
            #expect(RFC3339.date(from: s) == nil, "\(s)")
        }
    }

    @Test func codersUseRFC3339() throws {
        struct T: Codable, Equatable { var at: Date }
        let data = try APIClient.encoder.encode(T(at: instant))
        #expect(String(decoding: data, as: UTF8.self) == #"{"at":"2026-10-25T19:30:00.000Z"}"#)
        let back = try APIClient.decoder.decode(T.self, from: Data(#"{"at":"2026-10-25T22:30:00+03:00","extra":1}"#.utf8))
        #expect(back == T(at: instant))
    }
}
