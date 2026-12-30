import Foundation
import Testing
@testable import VaultCore

@Suite struct ErrorLogTests {
    private let keyed = "https://tv.example.com/api/stream/7/index.m3u8?mk=SECRET-KEY&audio=2"

    /// The failing URL of a transport error (with the key) is not in the log line.
    @Test func transportErrorDropsTheFailingURL() {
        let url = URL(string: keyed)!
        let error = URLError(.badServerResponse, userInfo: [
            NSURLErrorFailingURLErrorKey: url,
            NSURLErrorFailingURLStringErrorKey: keyed,
            NSUnderlyingErrorKey: NSError(domain: "CoreMediaErrorDomain", code: -12938),
        ])
        let line = error.logDescription
        #expect(!line.contains("SECRET-KEY"))
        #expect(!line.contains("mk="))
        #expect(line.hasPrefix("NSURLErrorDomain#-1011 underlying CoreMediaErrorDomain#-12938"))
    }

    /// A message that quotes the URL is cut at the key.
    @Test func messageThatQuotesTheKeyIsRedacted() {
        let error = NSError(domain: "AVFoundationErrorDomain", code: -11800,
                            userInfo: [NSLocalizedDescriptionKey: "Cannot open \(keyed) now"])
        let line = error.logDescription
        #expect(!line.contains("SECRET-KEY"))
        #expect(line.contains("mk=<key>&audio=2"))
    }

    /// The app's own errors keep their meaning.
    @Test func apiErrorIsDescribed() {
        #expect(APIError.server(status: 503, message: "busy").logDescription == "server(status: 503, message: Optional(\"busy\"))")
        #expect(APIError.offline.logDescription == "offline")
    }
}
