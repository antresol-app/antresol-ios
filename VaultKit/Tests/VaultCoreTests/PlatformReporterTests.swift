import Foundation
import Synchronization
import Testing
@testable import VaultCore

/// The platform of a token signed in before the app said it: sent once per profile and server, and only
/// marked as sent when the server took it.
@Suite struct PlatformReporterTests {
    /// A client on a unique stub host that answers every request with `status` (a closure for a changing answer).
    private struct Harness {
        let client: APIClient
        let stub: Stub

        init(_ handler: @escaping @Sendable (Stub.Seen) -> Stub.Outcome) {
            let host = Stub.host()
            let base = URL(string: "http://\(host):8420")!
            stub = Stub(handler)
            Stub.register(stub, host: host)
            client = APIClient(resolver: AddressResolver(addresses: [base], probe: { _ in nil }), token: "tok",
                               session: Stub.session(), plainSession: Stub.session())
        }

        var patches: [Stub.Seen] { stub.requests.filter { $0.method == "PATCH" && $0.path == "/api/me/device" } }
    }

    private func defaults() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: UUID().uuidString))
    }

    private static let taken = Stub.Outcome.respond(.data(Data(), status: 204))

    @Test func reportedOnceAndNotAgainAfterSuccess() async throws {
        let h = Harness { _ in Self.taken }
        let defaults = try defaults()
        let reporter = PlatformReporter(defaults: defaults)

        #expect(!reporter.isReported(serverId: "srv-1", userId: 7))
        #expect(await reporter.reportIfNeeded(client: h.client, platform: "ios", serverId: "srv-1", userId: 7))
        #expect(reporter.isReported(serverId: "srv-1", userId: 7))
        #expect(defaults.bool(forKey: "vault.device.platformSent.srv-1.7"))
        #expect(h.patches.count == 1)
        let body = try #require(h.patches.first?.body)
        #expect(try JSONSerialization.jsonObject(with: body) as? [String: String] == ["platform": "ios"])

        // the next start (a new reporter over the same defaults) and every later sign-in: no more calls
        let again = PlatformReporter(defaults: defaults)
        for _ in 0..<3 {
            #expect(await again.reportIfNeeded(client: h.client, platform: "ios", serverId: "srv-1", userId: 7) == false)
        }
        #expect(h.patches.count == 1, "sent once, not again after success")
    }

    @Test func theFlagBelongsToTheServerAndTheProfile() async throws {
        let h = Harness { _ in Self.taken }
        let reporter = PlatformReporter(defaults: try defaults())
        await reporter.reportIfNeeded(client: h.client, platform: "ipados", serverId: "srv-1", userId: 7)
        await reporter.reportIfNeeded(client: h.client, platform: "ipados", serverId: "srv-1", userId: 8)
        await reporter.reportIfNeeded(client: h.client, platform: "ipados", serverId: "srv-2", userId: 7)
        #expect(h.patches.count == 3, "another profile or server has its own token")
        #expect(reporter.isReported(serverId: "srv-1", userId: 8))
        #expect(reporter.isReported(serverId: "srv-2", userId: 7))
        #expect(!reporter.isReported(serverId: "srv-2", userId: 8))
    }

    /// An older server (404 or 405) goes on working and is asked again at the next start, so one that is
    /// updated later still learns it.
    @Test(arguments: [404, 405]) func anOlderServerIsSilentlyLeftAloneAndAskedAgainLater(status: Int) async throws {
        let answer = Mutex(status)
        let h = Harness { _ in
            let code = answer.withLock { $0 }
            return code == 204 ? Self.taken : .respond(.json(#"{"error":"not found"}"#, status: code))
        }
        let reporter = PlatformReporter(defaults: try defaults())

        #expect(await reporter.reportIfNeeded(client: h.client, platform: "ios", serverId: "srv", userId: 1) == false)
        #expect(!reporter.isReported(serverId: "srv", userId: 1), "\(status): no flag, nothing thrown")
        #expect(await reporter.reportIfNeeded(client: h.client, platform: "ios", serverId: "srv", userId: 1) == false)
        #expect(h.patches.count == 2, "\(status): asked again at the next start")

        answer.withLock { $0 = 204 }
        #expect(await reporter.reportIfNeeded(client: h.client, platform: "ios", serverId: "srv", userId: 1), "the server was updated meanwhile")
        #expect(reporter.isReported(serverId: "srv", userId: 1))
    }

    @Test(arguments: [401, 500, 503]) func aFailedRequestLeavesTheFlagUnsetWithoutThrowing(status: Int) async throws {
        let h = Harness { _ in .respond(.json(#"{"error":"later"}"#, status: status)) }
        let reporter = PlatformReporter(defaults: try defaults())
        #expect(await reporter.reportIfNeeded(client: h.client, platform: "ios", serverId: "srv", userId: 1) == false)
        #expect(!reporter.isReported(serverId: "srv", userId: 1), "\(status)")
    }

    @Test func noNetworkLeavesTheFlagUnset() async throws {
        let h = Harness { _ in .fail(URLError(.notConnectedToInternet)) }
        let reporter = PlatformReporter(defaults: try defaults())
        #expect(await reporter.reportIfNeeded(client: h.client, platform: "ios", serverId: "srv", userId: 1) == false)
        #expect(!reporter.isReported(serverId: "srv", userId: 1))
    }

    /// A launch and a sign-in can both ask at once: one request.
    @Test func callsAtTheSameTimeSendOneRequest() async throws {
        // the answer takes a while, without holding the loading thread other tests' requests share
        let h = Harness { _ in .after(0.3, .data(Data(), status: 204)) }
        let reporter = PlatformReporter(defaults: try defaults())
        async let first = reporter.reportIfNeeded(client: h.client, platform: "ios", serverId: "srv", userId: 1)
        try await Task.sleep(for: .milliseconds(100))
        async let second = reporter.reportIfNeeded(client: h.client, platform: "ios", serverId: "srv", userId: 1)
        let results = await [first, second]
        #expect(results == [true, false], "the second sees the first one on its way")
        #expect(h.patches.count == 1)
    }
}
