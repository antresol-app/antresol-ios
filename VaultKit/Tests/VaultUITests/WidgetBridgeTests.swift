import Foundation
import Testing
import VaultCore
@testable import VaultUI

@MainActor @Suite struct WidgetBridgeTests {
    final class Recorder: WidgetBridge {
        var shown: [WidgetSession?] = []
        var refreshes = 0
        func show(_ session: WidgetSession?) { shown.append(session) }
        func refresh() { refreshes += 1 }
    }

    private func signedIn(_ widgets: Recorder, server: FakeServer = FakeServer()) async throws -> AppModel {
        let defaults = UserDefaults(suiteName: "widgets-\(UUID().uuidString)")!
        let m = AppModel(defaults: defaults, tokens: MemoryTokenStore(), session: FakeServer.session(), plainSession: FakeServer.session(),
                         supportDirectory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        m.widgets = widgets
        await m.connect(address: server.base)
        let profiles = try APIClient.decoder.decode([ProfileSummary].self, from: FakeServer.capture("profiles"))
        let admin = try #require(profiles.first { $0.hasPassword })
        await m.signIn(admin, password: "fixture-admin", deviceName: "iPhone")
        #expect(m.phase == .main)
        return m
    }

    @Test func signInAndOutReachTheWidgets() async throws {
        let w = Recorder()
        let m = try await signedIn(w)
        await eventually { w.shown.last.flatMap({ $0 }) != nil }
        let session = try #require(w.shown.last.flatMap { $0 })
        #expect(session.account == m.account && !session.token.isEmpty)
        await m.sceneWentBackground()
        #expect(w.refreshes == 1)
        m.account = nil
        #expect(w.shown.last == .some(nil))
    }

    @Test func aTapOpensItsPageForItsOwnProfileOnly() async throws {
        let m = try await signedIn(Recorder())
        let user = try #require(m.account?.storageKey)
        m.open(widget: WidgetLink(.page(kind: "book", id: 5), user: "other/1").url)
        #expect(m.paths[m.tab, default: []].isEmpty)
        m.open(widget: WidgetLink(.page(kind: "book", id: 5), user: user).url)
        #expect(m.paths[m.tab] == [.book(5)])
        m.open(widget: WidgetLink(.title(kind: "series", tmdbId: 9), user: user).url)
        #expect(m.paths[m.tab]?.last == .title(kind: "series", tmdbId: 9))
    }

    @Test func aTapBeforeTheMainScreenWaitsForIt() async throws {
        let m = try await signedIn(Recorder())
        let user = try #require(m.account?.storageKey)
        m.phase = .launching
        m.open(widget: WidgetLink(.page(kind: "movie", id: 5), user: user).url)
        #expect(m.paths[m.tab, default: []].isEmpty)
        m.phase = .main
        #expect(m.paths[m.tab] == [.item(5)])
    }

    /// The invitation's link from the server's page (no profile in it), tapped while the app starts after an update:
    /// it waits for the main screen and then joins the session.
    @Test func theInvitationLinkJoinsOnAColdStart() async throws {
        let server = FakeServer()
        let m = try await signedIn(Recorder(), server: server)
        m.togetherRoom = { _, _, _, _ in throw APIError.offline }
        m.phase = .launching
        m.open(widget: URL(string: "antresol://together/5")!)
        #expect(!server.requests.contains { $0.path == "/api/me/together/5/join" })
        m.phase = .main
        await eventually { server.requests.contains { $0.path == "/api/me/together/5/join" } }
        #expect(server.requests.contains { $0.method == "POST" && $0.path == "/api/me/together/5/join" })
    }
}
