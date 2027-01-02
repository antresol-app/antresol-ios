import Foundation
import Synchronization
import Testing
import VaultCore
@testable import VaultUI

// MARK: - a host-keyed URLProtocol stub (tests run in parallel)

final class FakeServer: Sendable {
    struct Seen: Sendable {
        var method: String
        var path: String
        var authorization: String?
        var query: [URLQueryItem] = []
        /// The request's JSON body, read from its stream.
        var body: Data?

        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        /// The body as a JSON object.
        var json: [String: Any]? { body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } }
    }

    /// URLProtocol sees the body as a stream.
    static func body(of request: URLRequest) -> Data? {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let n = stream.read(&buffer, maxLength: buffer.count)
            guard n > 0 else { break }
            data.append(buffer, count: n)
        }
        return data
    }

    typealias Reply = (status: Int, headers: [String: String], body: Data)

    let host = "m\(UUID().uuidString.prefix(8).lowercased()).test"
    var base: String { "http://\(host):8420" }
    private let routes = Mutex<[String: Reply]>([:])
    private let seen = Mutex<[Seen]>([])

    init(serverId: String = "srv-1") {
        FakeServer.registry.withLock { $0[host] = self }
        route("GET /api/health", body: Data(#"{"ok":true,"version":"dev","serverId":"\#(serverId)"}"#.utf8))
        route("GET /api/setup", body: Data(#"{"needsSetup":false,"remote":false}"#.utf8))
        route("GET /api/profiles", body: FakeServer.capture("profiles"))
        route("POST /api/auth/token", body: FakeServer.capture("auth-token"))
        route("GET /api/me", body: FakeServer.capture("me"))
        route("POST /api/logout", status: 204, body: Data())
    }

    /// Captured fixtures from Tests/VaultCoreTests/Fixtures (never typed by hand).
    static func capture(_ name: String, file: String = #filePath) -> Data {
        let url = URL(fileURLWithPath: file).deletingLastPathComponent()
            .appending(path: "../VaultCoreTests/Fixtures/\(name).json").standardized
        return (try? Data(contentsOf: url)) ?? Data()
    }

    /// «Ребёнок» (id 2, no password) signs in with its own token.
    func routeKidSignIn(token: String = "kid-tok") {
        let user = #"{"id":2,"name":"Ребёнок","avatar":"grad-2","hasPassword":false,"isAdmin":false,"isKid":true,"maxRating":null,"remote":false}"#
        route("POST /api/auth/token", body: Data(#"{"token":"\#(token)","user":\#(user)}"#.utf8))
    }

    func route(_ key: String, status: Int = 200, headers: [String: String] = [:], body: Data) {
        routes.withLock { $0[key] = (status, headers, body) }
    }

    func error(_ key: String, status: Int, message: String, headers: [String: String] = [:]) {
        let body = try! JSONSerialization.data(withJSONObject: ["error": message])
        route(key, status: status, headers: headers, body: body)
    }

    var requests: [Seen] { seen.withLock { $0 } }

    /// A per-request answer (and a delay in seconds) that wins over `route`;
    /// nil falls through to the routes.
    typealias Dynamic = @Sendable (Seen) -> (reply: Reply, delay: TimeInterval)?
    private let dynamic = Mutex<Dynamic?>(nil)
    func respond(_ handler: Dynamic?) { dynamic.withLock { $0 = handler } }

    /// Every request fails as if the network were gone.
    let offline = Mutex(false)
    /// Every request fails with this transport error.
    let failure = Mutex<URLError.Code?>(nil)

    /// The answer for a request plus how long to hold it.
    func answer(_ request: URLRequest) -> (reply: Reply, delay: TimeInterval) {
        let r = reply(request)
        let query = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
        let seen = Seen(method: request.httpMethod ?? "GET", path: request.url?.path() ?? "",
                        authorization: request.value(forHTTPHeaderField: "Authorization"), query: query)
        guard let d = dynamic.withLock({ $0 })?(seen) else { return (r, 0) }
        return d
    }

    func reply(_ request: URLRequest) -> Reply {
        let path = request.url?.path() ?? ""
        let method = request.httpMethod ?? "GET"
        let query = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
        seen.withLock { $0.append(Seen(method: method, path: path, authorization: request.value(forHTTPHeaderField: "Authorization"), query: query,
                                       body: Self.body(of: request))) }
        return routes.withLock { $0["\(method) \(path)"] } ?? (404, [:], Data())
    }

    static let registry = Mutex<[String: FakeServer]>([:])

    static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FakeServerProtocol.self]
        return URLSession(configuration: config)
    }
}

final class FakeServerProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url, let server = FakeServer.registry.withLock({ $0[url.host() ?? ""] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        }
        if server.offline.withLock({ $0 }) {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        if let code = server.failure.withLock({ $0 }) {
            client?.urlProtocol(self, didFailWithError: URLError(code))
            return
        }
        let (r, delay) = server.answer(request)
        guard delay > 0 else { deliver(r, url: url); return }
        DispatchQueue.global().asyncAfter(deadline: .now() + delay) { [self] in deliver(r, url: url) }
    }

    private func deliver(_ r: FakeServer.Reply, url: URL) {
        var headers = r.headers
        if headers["Content-Type"] == nil { headers["Content-Type"] = "application/json" }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: r.status, httpVersion: "HTTP/1.1", headerFields: headers)!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: r.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

// MARK: - tests

@MainActor
@Suite struct AppModelTests {
    private let defaults = UserDefaults(suiteName: UUID().uuidString)!
    private let tokens = MemoryTokenStore()
    /// Each test's own queues (the shared default file let one test's queued
    /// write reach another test's server).
    private let support = FileManager.default.temporaryDirectory.appending(path: "vault-tests-\(UUID().uuidString)")

    /// The network path is not the test machine's: the watch reports `paths` as it starts, then nothing.
    private func model(paths: [NetworkPath] = [], session: URLSession = FakeServer.session()) -> AppModel {
        let m = AppModel(defaults: defaults, tokens: tokens, session: session, plainSession: FakeServer.session(),
                         supportDirectory: support)
        m.pathWatch = { report in
            for path in paths { report(path) }
            return {}
        }
        return m
    }

    private func profiles() throws -> [ProfileSummary] {
        try APIClient.decoder.decode([ProfileSummary].self, from: FakeServer.capture("profiles"))
    }

    /// Connects and signs in as the admin (password accepted by the fake).
    private func signedIn(_ server: FakeServer) async throws -> AppModel {
        let m = model()
        await m.connect(address: server.base)
        #expect(m.phase == .profiles)
        let admin = try #require(try profiles().first { $0.hasPassword })
        await m.signIn(admin, password: "fixture-admin", deviceName: "iPhone")
        #expect(m.phase == .main)
        return m
    }

    // MARK: the cast

    /// A tap on a person opens the page the server names; a kid's page offers none, and only a web address is taken.
    @Test func aCastMemberOpensTheirPage() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        var opened: [URL] = []
        m.openURL = { opened.append($0) }
        server.route("GET /api/people/287", body: Data(#"{"url":"https://example.org/name/nm0000093/"}"#.utf8))
        await m.openPerson(287)
        #expect(opened.map(\.absoluteString) == ["https://example.org/name/nm0000093/"])
        server.route("GET /api/people/288", body: Data(#"{"url":"tel:123"}"#.utf8))
        await m.openPerson(288)
        #expect(opened.count == 1)

        let cast = try APIClient.decoder.decode([CastMember].self, from: Data(#"[{"name":"A","id":287},{"name":"B"}]"#.utf8))
        #expect(cast.map(\.id) == [287, nil])
        #expect(ItemDetailView.pageId(cast[0], isKid: false) == 287)
        #expect(ItemDetailView.pageId(cast[1], isKid: false) == nil)
        #expect(ItemDetailView.pageId(cast[0], isKid: true) == nil)
        #expect(ItemDetailView.pageId(cast[0], isKid: nil) == nil)
        #expect(ItemDetailView.castShown == 30)
    }

    // MARK: the car (CarPlay)

    /// A previous run's signed-in profile, so `start()` asks `/api/me`.
    private func storeAccount(_ server: FakeServer) throws {
        let account = ServerAccount(serverId: "srv-1", addresses: [URL(string: server.base)!], userId: 1, userName: "A", avatar: "grad-1")
        AccountStore(defaults: defaults).save(account)
        try tokens.save("tok", for: account)
    }

    private func engine() -> DownloadEngine {
        let store = AccountStore(defaults: defaults)
        let root = FileManager.default.temporaryDirectory.appending(path: "vault-car-\(UUID().uuidString)")
        return DownloadEngine(transport: NullTransport(), libraries: OfflineLibraries(root: root), tokens: tokens,
                              accounts: { store.accounts }, defaults: defaults)
    }

    private func meRequests(_ server: FakeServer) -> Int { server.requests.filter { $0.path == "/api/me" }.count }

    @Test func theCarAloneStartsTheAppOnce() async throws {
        let server = FakeServer()
        try storeAccount(server)
        let m = model()
        await m.carDidConnect()
        #expect(m.carConnected)
        #expect(m.phase == .main)
        #expect(m.eventsRunning)
        // the phone's window comes after: the app is not launched again
        await m.start()
        #expect(meRequests(server) == 1)
        m.stopEvents()
    }

    @Test func aCarConnectingWhileTheWindowStartsWaitsForTheLaunch() async throws {
        let server = FakeServer()
        try storeAccount(server)
        let m = model()
        async let window: Void = m.start()
        async let car: Void = m.carDidConnect()
        _ = await (window, car)
        #expect(m.phase == .main)
        #expect(meRequests(server) == 1)
        m.stopEvents()
    }

    @Test func withTheCarConnectedAWindowInTheBackgroundChangesNothing() async throws {
        let server = FakeServer()
        try storeAccount(server)
        let m = model()
        let e = engine()
        m.attach(e)
        await m.windowBecameActive()
        await m.start()
        await m.carDidConnect()
        await m.windowWentBackground()
        #expect(m.eventsRunning)
        // the car goes while the window is away: now the app is in the background
        await m.carDidDisconnect()
        #expect(!m.carConnected)
        #expect(!m.eventsRunning)
    }

    @Test func aCarThatGoesWhileTheWindowShowsLeavesItAlone() async throws {
        let server = FakeServer()
        try storeAccount(server)
        let m = model()
        let e = engine()
        m.attach(e)
        await m.carDidConnect()
        await m.windowBecameActive()
        await m.carDidDisconnect()
        #expect(m.eventsRunning)
        await m.windowWentBackground()
        #expect(!m.eventsRunning)
    }

    @Test func aSignInWithTheCarConnectedOpensTheEvents() async throws {
        let server = FakeServer()
        let m = model()
        await m.carDidConnect()
        #expect(m.phase == .address)
        await m.connect(address: server.base)
        let admin = try #require(try profiles().first { $0.hasPassword })
        await m.signIn(admin, password: "fixture-admin", deviceName: "iPhone")
        #expect(m.eventsRunning)
        m.stopEvents()
    }

    @Test func aDemoOpenedByTheCarAloneIsSignedIn() async {
        let m = DemoMode().makeModel()
        await m.carDidConnect()
        #expect(m.phase == .main)
    }

    // «Смотреть вместе»: the invitation's banner. «Позже» only hides it; nothing is declined.
    @Test func aTogetherInvitationShowsInTheBannerAndLaterOnlyHidesIt() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        m.togetherRoom = { _, _, _, _ in throw APIError.offline }
        let invited = ServerEvent(type: "together.invited", data: Data(
            #"{"sessionId":5,"from":{"id":3,"name":"Mom","avatar":"grad-1"},"item":{"id":7,"title":"Show · One","poster":""},"userIds":[1]}"#.utf8))
        m.receive(invited)
        #expect(m.togetherInvitation?.sessionId == 5 && m.togetherInvitation?.from.name == "Mom" && m.togetherInvitation?.title == "Show · One")
        m.hideTogetherInvitation()
        #expect(m.togetherInvitation == nil)
        #expect(!server.requests.contains { $0.path.hasSuffix("/decline") }, "«Позже» is not a decline")
        // the same invitation again (an event of the same session, or the list after a reconnect) stays hidden
        m.receive(invited)
        #expect(m.togetherInvitation == nil)
        server.route("GET /api/me/together", body: Data(
            #"[{"id":5,"item":{"id":7,"title":"Show · One","poster":""},"host":{"id":3,"name":"Mom","avatar":"grad-1"},"from":{"id":3,"name":"Mom","avatar":"grad-1"},"members":[],"state":{"itemId":7,"seq":0},"serverMs":1}]"#.utf8))
        await m.refreshTogether()
        #expect(m.togetherInvitation == nil)
        // another session is shown
        m.receive(ServerEvent(type: "together.invited", data: Data(
            #"{"sessionId":6,"from":{"id":4,"name":"Dad","avatar":"grad-2"},"item":{"id":7,"title":"Film","poster":""},"userIds":[1]}"#.utf8)))
        #expect(m.togetherInvitation?.sessionId == 6)
        // and it goes when the session ends
        m.receive(ServerEvent(type: "together.ended", data: Data(#"{"sessionId":6,"userIds":[1]}"#.utf8)))
        #expect(m.togetherInvitation == nil)
    }

    private static let askedInvitation = Data(
        #"[{"id":5,"item":{"id":7,"title":"Show · One","poster":""},"host":{"id":3,"name":"Mom","avatar":"grad-1"},"from":{"id":3,"name":"Mom","avatar":"grad-1"},"members":[],"state":{"itemId":7,"seq":0},"serverMs":1}]"#.utf8)

    /// When the event stream opens, a server whose voice service does not answer is asked nothing more about Watch
    /// Together: no list of sessions, no banner (an administrator's answer, with the setup block, counts as no).
    @Test func withoutTheVoiceServiceTheStreamOpeningAsksNoTogetherInvitations() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        m.togetherRoom = { _, _, _, _ in throw APIError.offline }
        server.route("GET /api/me/together/config", body: Data(#"{"available":false,"admin":{"block":"x","reason":"off"}}"#.utf8))
        server.route("GET /api/me/together", body: Self.askedInvitation)
        await m.refreshTogetherOnConnect()
        #expect(!m.togetherAvailable)
        #expect(m.togetherInvitation == nil)
        #expect(!server.requests.contains { $0.path == "/api/me/together" }, "the list is not asked")
        // an older server has no route at all: the same
        server.error("GET /api/me/together/config", status: 404, message: "Не найдено")
        await m.refreshTogetherOnConnect()
        #expect(!server.requests.contains { $0.path == "/api/me/together" })
    }

    @Test func withTheVoiceServiceTheStreamOpeningShowsTheTogetherInvitationsThatCameMeanwhile() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        m.togetherRoom = { _, _, _, _ in throw APIError.offline }
        server.route("GET /api/me/together/config", body: Data(#"{"available":true}"#.utf8))
        server.route("GET /api/me/together", body: Self.askedInvitation)
        await m.refreshTogetherOnConnect()
        #expect(m.togetherAvailable)
        #expect(m.togetherInvitation?.sessionId == 5)
        // the service goes away: the banner goes with it, and the list is not asked again
        server.route("GET /api/me/together/config", body: Data(#"{"available":false}"#.utf8))
        let asked = server.requests.filter { $0.path == "/api/me/together" }.count
        await m.refreshTogetherOnConnect()
        #expect(!m.togetherAvailable)
        #expect(m.togetherInvitation == nil)
        #expect(server.requests.filter { $0.path == "/api/me/together" }.count == asked)
    }

    /// Leaving (or the player closing, or another title replacing it) ends the session on this device now: a task
    /// that stops it later could run after the player is gone, with a loop still reading it.
    @Test func leavingASessionStopsItAtOnceAndTellsTheServerAfter() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let r = Rig()
        await r.start()
        m.together = r.controller
        m.leaveTogether(videoPlays: false)
        #expect(m.together == nil)
        #expect(r.controller.stopped, "stopped in the call, not in a task")
        await eventually { r.service.left }
        #expect(r.service.left, "the server is told after")
        await r.controller.settle()
        #expect(r.log.last == "leave voice false")
        // a session the server ended is not told of a leave
        let over = Rig()
        await over.start()
        over.controller.end()
        m.together = over.controller
        m.leaveTogether(videoPlays: true)
        try await Task.sleep(for: .milliseconds(50))
        #expect(!over.service.left)
        await over.controller.settle()
    }

    @Test func withoutAVoiceRoomTogetherEventsAreIgnored() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        #expect(m.togetherRoom == nil)
        m.receive(ServerEvent(type: "together.invited", data: Data(
            #"{"sessionId":5,"from":{"id":3,"name":"Mom","avatar":"grad-1"},"item":{"id":7,"title":"Film","poster":""},"userIds":[1]}"#.utf8)))
        #expect(m.togetherInvitation == nil)
        await m.refreshTogetherConfig()
        #expect(!m.togetherAvailable)
    }

    @Test func theToolIsOfferedWhenTheServerHasTheVoiceService() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        m.togetherRoom = { _, _, _, _ in throw APIError.offline }
        server.route("GET /api/me/together/config", body: Data(#"{"available":true}"#.utf8))
        await m.refreshTogetherConfig()
        #expect(m.togetherAvailable)
        server.route("GET /api/me/together/config", body: Data(#"{"available":false}"#.utf8))
        await m.refreshTogetherConfig()
        #expect(!m.togetherAvailable)
        // an older server has no such route: no tool, no error
        server.error("GET /api/me/together/config", status: 404, message: "Не найдено")
        await m.refreshTogetherConfig()
        #expect(!m.togetherAvailable)
    }

    /// «Спрашивать каждый раз» on an episode of a series with its own choice of voice-overs: the sheet starts from that
    /// choice, and a change of quality asks for the tracks again without fetching the episode's page again.
    @Test func askSheetStartsFromTheSeriesChoiceAndFetchesThePageOnce() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("GET /api/items/55", body: Data(
            #"{"id":55,"kind":"episode","title":"E5","seriesId":100,"files":[{"id":550,"name":"e5.mkv","size":1}]}"#.utf8))
        server.route("GET /api/device-copies/options", body: Data(
            #"{"durationMs":1000,"video":{"copy":true,"height":1080,"bytes":100},"audio":[{"index":1,"lang":"rus","title":"Дубляж","preferred":true},{"index":2,"lang":"eng","title":"Original","original":true}]}"#.utf8))
        let picks = [AudioPick(lang: "eng", title: "Original")]
        m.setTitleAudio(picks, seriesId: 100)
        #expect(await m.askAudioPicks(itemId: 55, seriesId: nil) == picks)
        #expect(await m.askAudioPicks(itemId: 1, seriesId: 100) == picks)
        #expect(await m.copyOptions(itemId: 55, quality: "auto")?.audio.count == 2)
        #expect(await m.copyOptions(itemId: 55, quality: "720")?.audio.count == 2)
        #expect(server.requests.filter { $0.path == "/api/items/55" }.count == 1)
        #expect(server.requests.filter { $0.path == "/api/device-copies/options" }.compactMap { $0.value("fileId") } == ["550", "550"])
    }

    // «Экономия трафика»: this device's switch, off by default, kept in the device's defaults, read at launch.
    @Test func dataSaverIsPerDeviceAndKept() {
        let m = model()
        #expect(!m.dataSaver && !DataSaver.isOn(defaults))
        m.dataSaver = true
        #expect(DataSaver.isOn(defaults) && defaults.bool(forKey: "vault.player.dataSaver"))
        #expect(model().dataSaver)
        m.dataSaver = false
        #expect(!DataSaver.isOn(defaults) && !model().dataSaver)
    }

    @Test func launchesToAddressWithoutAccount() async {
        let m = model()
        #expect(m.phase == .launching)
        await m.launch()
        #expect(m.phase == .address)
    }

    @Test func connectAddsSchemeAndLoadsProfiles() async throws {
        let server = FakeServer()
        let m = model()
        await m.connect(address: "  \(server.host):8420 ")
        #expect(m.addressError == nil)
        #expect(m.phase == .profiles)
        #expect(m.profiles.count == 2)
        #expect(server.requests.map(\.path).contains("/api/health"))
    }

    /// A schemeless host outside the home network is tried over https: an
    /// http address there sends the password in the clear, and a redirect to
    /// https turns the sign-in POST into a GET.
    @Test func connectTriesHTTPSForRemoteHost() async throws {
        let server = FakeServer()
        let m = model()
        await m.connect(address: server.host)
        #expect(m.phase == .profiles)
        let admin = try #require(try profiles().first { $0.hasPassword })
        await m.signIn(admin, password: "fixture-admin", deviceName: "iPhone")
        #expect(m.phase == .main)
        #expect(AccountStore(defaults: defaults).last?.addresses.first?.scheme == "https")
    }

    @Test func connectNeedsSetup() async {
        let server = FakeServer()
        server.route("GET /api/setup", body: Data(#"{"needsSetup":true,"remote":false}"#.utf8))
        let m = model()
        await m.connect(address: server.base)
        #expect(m.phase == .address)
        #expect(m.addressError?.hasPrefix("Сначала создайте администратора") == true)
        #expect(m.addressError?.hasSuffix(server.base) == true)
    }

    @Test func connectUnreachable() async {
        let m = model()
        await m.connect(address: "http://nobody.test:8420")
        #expect(m.phase == .address)
        #expect(m.addressError == L10n.connectFailed)
    }

    @Test func signInSavesTokenAndAccount() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let account = try #require(m.account)
        #expect(account.serverId == "srv-1")
        #expect(account.addresses.map(\.absoluteString) == [server.base])
        #expect(try tokens.token(for: account) == "tok")
        #expect(m.me?.isAdmin == true)
        // relaunch: the stored account and token go straight to .main
        let again = model()
        await again.launch()
        #expect(again.phase == .main)
        // /api/me and the profile's interface language, asked together
        let me = try #require(server.requests.last { $0.path == "/api/me" })
        #expect(me.authorization == "Bearer tok")
        // (the platform report is its own call, on its own time)
        let asked = server.requests.filter { $0.path != "/api/me/device" }
        #expect(Set(asked.suffix(2).map(\.path)) == ["/api/me", "/api/me/ui-language"])
    }

    // MARK: the platform

    private func platformReports(_ server: FakeServer) -> [FakeServer.Seen] {
        server.requests.filter { $0.method == "PATCH" && $0.path == "/api/me/device" }
    }

    /// The sign-in names the platform, and the server is told once more for the token it just issued (a
    /// server updated later would not know it otherwise); once it took it, no later start asks again.
    @Test func signInCarriesThePlatformAndTheServerIsToldOnce() async throws {
        let server = FakeServer()
        server.route("PATCH /api/me/device", status: 204, body: Data())
        let m = try await signedIn(server)
        let signIn = try #require(server.requests.first { $0.path == "/api/auth/token" })
        let device = try #require(signIn.json?["device"] as? [String: Any])
        #expect(device["platform"] as? String == AppModel.devicePlatform)
        #expect(!AppModel.devicePlatform.isEmpty)

        await m.platformReportTask?.value
        let first = platformReports(server)
        #expect(first.count == 1)
        #expect(first.first?.json?["platform"] as? String == AppModel.devicePlatform)
        #expect(first.first?.authorization == "Bearer tok")
        let account = try #require(m.account)
        #expect(defaults.bool(forKey: "vault.device.platformSent.\(account.serverId).\(account.userId)"))

        // relaunches ask nothing more
        for _ in 0..<2 {
            let again = model()
            await again.launch()
            #expect(again.phase == .main)
            await again.platformReportTask?.value
        }
        #expect(platformReports(server).count == 1)
    }

    /// A server without the call (404) keeps signing in and launching; it is asked again at the next start,
    /// so one updated later still learns it.
    @Test func anOlderServerIsToldAtTheNextStartAfterItIsUpdated() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.platformReportTask?.value
        #expect(platformReports(server).count == 1, "asked, and silently refused")
        let account = try #require(m.account)
        #expect(!defaults.bool(forKey: "vault.device.platformSent.\(account.serverId).\(account.userId)"))
        #expect(m.phase == .main)
        #expect(m.signInError == nil)

        let still = model()
        await still.launch()
        await still.platformReportTask?.value
        #expect(still.phase == .main)
        #expect(platformReports(server).count == 2, "an older server is asked at every start")

        server.route("PATCH /api/me/device", status: 204, body: Data())
        let updated = model()
        await updated.launch()
        await updated.platformReportTask?.value
        #expect(platformReports(server).count == 3)
        #expect(defaults.bool(forKey: "vault.device.platformSent.\(account.serverId).\(account.userId)"))

        let later = model()
        await later.launch()
        await later.platformReportTask?.value
        #expect(platformReports(server).count == 3, "taken: never again")
    }

    @Test func addAddressOtherServerRefused() async throws {
        let home = FakeServer(serverId: "srv-1")
        let stranger = FakeServer(serverId: "srv-2")
        let m = try await signedIn(home)
        await m.addAddress(stranger.base)
        #expect(m.addressError == "Это другой сервер")
        #expect(m.account?.addresses.count == 1)

        let away = FakeServer(serverId: "srv-1")
        await m.addAddress(away.base)
        #expect(m.addressError == nil)
        #expect(m.account?.addresses.map(\.absoluteString) == [home.base, away.base])
        #expect(AccountStore(defaults: defaults).last?.addresses.count == 2)
    }

    @Test func signInWrongPassword() async throws {
        let server = FakeServer()
        server.error("POST /api/auth/token", status: 401, message: "Неверный пароль")
        let m = model()
        await m.connect(address: server.base)
        let admin = try #require(try profiles().first { $0.hasPassword })
        await m.signIn(admin, password: "nope", deviceName: "iPhone")
        #expect(m.signInError == "Неверный пароль")
        #expect(m.phase == .profiles)
        #expect(m.account == nil)
    }

    @Test func forbiddenRemoteKeepsAccount() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let account = try #require(m.account)
        let msg = "Для входа не из дома у профиля должен быть пароль."
        server.error("GET /api/me", status: 403, message: msg, headers: ["X-Vault-Error": "remote-passwordless"])
        let outside = model()
        await outside.launch()
        #expect(outside.phase == .blocked(msg))
        #expect(try tokens.token(for: account) == "tok")
        #expect(outside.account == account)
    }

    @Test func unauthorizedDropsToken() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let account = try #require(m.account)
        server.error("GET /api/me", status: 401, message: "Нужно войти")
        m.handle(APIError.unauthorized("Нужно войти"))
        await m.sessionCheck?.value
        #expect(m.phase == .profiles)
        #expect(try tokens.token(for: account) == nil)
        let again = model()
        await again.launch()
        #expect(again.phase == .profiles)
    }

    @Test func itemPageWarmsTheMediaKeyOnce() async throws {
        let server = FakeServer()
        server.route("POST /api/auth/media-key", body: Data(#"{"key":"mk-test","expiresAt":"2099-01-01T00:00:00Z"}"#.utf8))
        let m = try await signedIn(server)
        let asked = { server.requests.filter { $0.path == "/api/auth/media-key" }.count }
        await m.warmMediaKey()?.value
        #expect(asked() == 1)
        // the key is fresh: the next page asks nothing
        await m.warmMediaKey()?.value
        #expect(asked() == 1)
        // no server: nothing to ask
        m.handle(APIError.offline)
        #expect(m.warmMediaKey() == nil)
    }

    @Test func offlineGoesOffline() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        m.handle(APIError.offline)
        #expect(m.phase == .offline)
        #expect(m.isOffline)
    }

    // MARK: fix round 1

    private nonisolated static func httpDate(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return f.string(from: date)
    }

    private func skewHealth(_ server: FakeServer, by seconds: TimeInterval, serverId: String = "srv-1") {
        let body = Data(#"{"ok":true,"version":"dev","serverId":"\#(serverId)"}"#.utf8)
        server.route("GET /api/health", body: body)
        // the Date header is made when the request arrives: a busy test run
        // (snapshots on the main actor) must not age it
        server.respond { seen in
            guard seen.path == "/api/health" else { return nil }
            return ((200, ["Date": Self.httpDate(Date().addingTimeInterval(seconds))], body), 0)
        }
    }

    /// Stores an account and token as a previous run would have.
    private func storedAccount(addresses: [String]) throws -> ServerAccount {
        let account = ServerAccount(serverId: "srv-1", addresses: addresses.map { URL(string: $0)! }, userId: 1, userName: "A", avatar: "grad-1")
        AccountStore(defaults: defaults).save(account)
        try tokens.save("tok", for: account)
        return account
    }

    @Test func launchClockReachesClient() async throws {
        // the answer may wait seconds for the main actor in a full run; the skews are minutes apart
        let slack: TimeInterval = 30
        let server = FakeServer()
        _ = try storedAccount(addresses: [server.base])
        skewHealth(server, by: 120)
        let m = model()
        await m.launch()
        #expect(m.phase == .main)
        let offset = try #require(await m.api?.clock?.offset)
        #expect(abs(offset - 120) < slack)
        // a later refresh (network change, scene active) updates the same clock
        skewHealth(server, by: -300)
        await m.refreshAddress()
        let later = try #require(await m.api?.clock?.offset)
        #expect(abs(later + 300) < slack)
        // a new client after a profile switch shares that clock
        await m.switchProfile()
        #expect(abs((await m.api?.clock?.offset ?? 0) + 300) < slack)
    }

    @Test func remoteAddressSurvivesProfileSwitch() async throws {
        let away = FakeServer()
        let home = "http://h\(UUID().uuidString.prefix(8).lowercased()).test:8420" // nobody answers
        _ = try storedAccount(addresses: [home, away.base])
        let m = model()
        await m.launch()
        #expect(m.phase == .main)
        #expect(await m.api?.resolver.active().absoluteString == away.base)

        await m.switchProfile()
        #expect(await m.api?.resolver.active().absoluteString == away.base)
        // the picker opens over the live session: nothing is revoked yet
        #expect(!away.requests.contains { $0.method == "POST" && $0.path == "/api/logout" })
        // the profile list loads from the away address
        await eventually { !m.profiles.isEmpty }
        #expect(m.profiles.count == 2)
        #expect(m.profilesError == nil)

        let admin = try #require(m.profiles.first { $0.hasPassword })
        await m.signIn(admin, password: "fixture-admin", deviceName: "iPhone")
        #expect(m.phase == .main)
        #expect(await m.api?.resolver.active().absoluteString == away.base)
        let kid = try #require(m.profiles.first { !$0.hasPassword })
        await m.switchProfile()
        away.routeKidSignIn()
        await m.signIn(kid, password: nil, deviceName: "iPhone")
        #expect(m.phase == .main)
        #expect(away.requests.contains { $0.method == "POST" && $0.path == "/api/logout" })
        #expect(await m.api?.resolver.active().absoluteString == away.base)

        // a 401 drops to the picker, still on the away address
        m.handle(APIError.unauthorized(nil))
        #expect(await m.api?.resolver.active().absoluteString == away.base)
    }

    @Test func addAddressReprobes() async throws {
        let home = FakeServer()
        let m = try await signedIn(home)
        let away = FakeServer()
        // home goes away, then the user adds the external address
        FakeServer.registry.withLock { $0[home.host] = nil }
        await m.addAddress(away.base)
        #expect(m.addressError == nil)
        #expect(await m.api?.resolver.active().absoluteString == away.base)
    }

    @Test func launchServerErrorShowsRetry() async throws {
        let server = FakeServer()
        _ = try storedAccount(addresses: [server.base])
        server.route("GET /api/me", status: 502, body: Data("<html>Bad Gateway</html>".utf8))
        let m = model()
        await m.launch()
        #expect(m.phase == .failed(L10n.genericError))
        // the server is back: «Повторить» signs in
        server.route("GET /api/me", body: FakeServer.capture("me"))
        await m.retry()
        #expect(m.phase == .main)
    }

    /// core-net-2: cellular data turned off for the app (or roaming off)
    /// is "offline": launch lands on the offline home with the downloads,
    /// not on the failed screen. Any other transport error that never got a
    /// response from the server is treated the same way at launch.
    @Test func launchWithoutNetworkPermissionGoesOffline() async throws {
        for code in [URLError.Code.dataNotAllowed, .internationalRoamingOff, .resourceUnavailable] {
            let server = FakeServer()
            let defaults = UserDefaults(suiteName: UUID().uuidString)!
            let tokens = MemoryTokenStore()
            let account = ServerAccount(serverId: "srv-1", addresses: [URL(string: server.base)!], userId: 1, userName: "A", avatar: "grad-1")
            AccountStore(defaults: defaults).save(account)
            try tokens.save("tok", for: account)
            server.failure.withLock { $0 = code }
            let m = AppModel(defaults: defaults, tokens: tokens, session: FakeServer.session(), plainSession: FakeServer.session(), supportDirectory: support)
            await m.launch()
            #expect(m.phase == .offline, "\(code)")
            #expect(m.isOffline)
        }
    }

    @Test func launchDecodingErrorShowsRetry() async throws {
        let server = FakeServer()
        _ = try storedAccount(addresses: [server.base])
        server.route("GET /api/me", body: Data(#"{"id":"not a number"}"#.utf8))
        let m = model()
        await m.launch()
        #expect(m.phase == .failed(L10n.genericError))
    }

    @Test func launchServerMessageShown() async throws {
        let server = FakeServer()
        _ = try storedAccount(addresses: [server.base])
        server.error("GET /api/me", status: 429, message: "Подождите")
        let m = model()
        await m.launch()
        #expect(m.phase == .failed("Подождите"))
    }

    /// ui-players-2: a flush that timed out left a further position in the
    /// queue. Reopening the book online opens there, not at the server's
    /// older position (compared in server time); a newer server write wins.
    @Test func readerStartUsesNewerLocalProgress() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.route("GET /api/books/15", body: FakeServer.capture("book"))
        let sync = try #require(m.progressSync())
        let userId = try #require(m.account?.userId)
        let now = Date()
        await sync.record(PendingProgress(itemId: 15, userId: userId, at: now, locator: "page:9", fraction: 0.9))
        let older = #"{"positionMs":0,"durationMs":0,"locator":"page:3","fraction":0.3,"updatedAt":"\#(RFC3339.string(from: now.addingTimeInterval(-600)))"}"#
        server.route("GET /api/progress/15", body: Data(older.utf8))
        let services = try #require(m.makeReaderServices(bookId: 15))
        let book = try await services.loadBook()
        #expect(book.progress?.locator == "page:9")
        #expect(book.progress?.fraction == 0.9)
        // another device read further later: the server's position stands
        let newer = #"{"positionMs":0,"durationMs":0,"locator":"page:3","fraction":0.3,"updatedAt":"\#(RFC3339.string(from: now.addingTimeInterval(600)))"}"#
        server.route("GET /api/progress/15", body: Data(newer.utf8))
        let fresh = try await services.loadBook()
        #expect(fresh.progress?.locator != "page:9")
    }

    /// ui-players-3: offline, the reader's saves count as saved.
    @Test func readerServicesReportOffline() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let services = try #require(m.makeReaderServices(bookId: 15))
        #expect(!services.offline())
        m.handle(APIError.offline)
        #expect(services.offline())
    }

    /// Launch asks the address for its health once: the resolver's probe
    /// answers for the server clock too.
    @Test func launchAsksHealthOnce() async throws {
        let server = FakeServer()
        _ = try storedAccount(addresses: [server.base])
        let m = model()
        await m.launch()
        #expect(m.phase == .main)
        #expect(server.requests.filter { $0.path == "/api/health" }.count == 1)
    }

    // MARK: a stale server id (the server's database made anew at the same address)

    /// The stored account remembers «srv-1»; the server at its address answers «srv-new» now and
    /// has no token of it. The sign-in from the profile picker keeps the id the server answers
    /// with (a TV of this server would be refused otherwise), and the old profile stays as it was.
    @Test func signInAfterLaunchTakesTheIdTheServerAnswersWith() async throws {
        let server = FakeServer(serverId: "srv-new")
        let old = ServerAccount(serverId: "srv-1", addresses: [URL(string: server.base)!], userId: 1, userName: "A", avatar: "grad-1")
        AccountStore(defaults: defaults).save(old)
        let m = model()
        await m.launch()
        #expect(m.phase == .profiles)
        let healthBefore = server.requests.filter { $0.path == "/api/health" }.count
        let admin = try #require(try profiles().first { $0.hasPassword })
        await m.signIn(admin, password: "fixture-admin", deviceName: "iPhone")
        #expect(m.phase == .main)
        let account = try #require(m.account)
        #expect(account.serverId == "srv-new")
        #expect(account.addresses.map(\.absoluteString) == [server.base])
        #expect(try tokens.token(for: account) == "tok")
        #expect(AccountStore(defaults: defaults).last?.serverId == "srv-new")
        #expect(AccountStore(defaults: defaults).accounts.contains(old), "the old profile (and its downloads) is not dropped silently")
        #expect(server.requests.filter { $0.path == "/api/health" }.count > healthBefore,
                "the new id's resolver confirms the address")
        // relaunch: the new account goes straight to .main
        let again = model()
        await again.launch()
        #expect(again.phase == .main)
        #expect(again.account?.serverId == "srv-new")
    }

    /// The same with a token the new database refuses: the token is not even sent (the id is another server's),
    /// the profile picker comes, and the sign-in takes the new id.
    @Test func aRefusedTokenOfAStaleIdSignsInWithTheNewId() async throws {
        let server = FakeServer(serverId: "srv-new")
        let old = try storedAccount(addresses: [server.base])
        server.error("GET /api/me", status: 401, message: "Нужно войти")
        let m = model()
        await m.launch()
        #expect(m.phase == .profiles)
        #expect(!server.requests.contains { $0.path == "/api/me" })
        #expect(try tokens.token(for: old) == "tok")
        server.route("GET /api/me", body: FakeServer.capture("me"))
        let admin = try #require(try profiles().first { $0.hasPassword })
        await m.signIn(admin, password: "fixture-admin", deviceName: "iPhone")
        #expect(m.phase == .main)
        #expect(m.account?.serverId == "srv-new")
        #expect(AccountStore(defaults: defaults).last?.serverId == "srv-new")
    }

    /// Another server at the home address (the same private IP on another network) does not sign the user out:
    /// it gets no token, and at home the profile opens again: in the same app, which asks at every return, and at a launch.
    @Test func aStrangerAtTheHomeAddressKeepsTheToken() async throws {
        let server = FakeServer(serverId: "srv-stranger")
        let account = try storedAccount(addresses: [server.base])
        server.error("GET /api/me", status: 401, message: "Нужно войти")
        let away = model()
        await away.launch()
        #expect(away.phase == .profiles)
        #expect(server.requests.allSatisfy { $0.authorization == nil })
        #expect(try tokens.token(for: account) == "tok")
        // still away
        await away.sceneBecameActive()
        #expect(away.phase == .profiles)
        #expect(server.requests.allSatisfy { $0.authorization == nil })
        // home again
        server.route("GET /api/health", body: Data(#"{"ok":true,"version":"dev","serverId":"srv-1"}"#.utf8))
        server.route("GET /api/me", body: FakeServer.capture("me"))
        await away.sceneBecameActive()
        #expect(away.phase == .main)
        #expect(away.account == account)
        let home = model()
        await home.launch()
        #expect(home.phase == .main)
        #expect(home.account == account)
    }

    /// The same while the app is open: the profile stays, offline, and nothing is sent to the stranger.
    @Test func aStrangerAtTheAddressOfAnOpenAppIsOffline() async throws {
        let server = FakeServer()
        _ = try storedAccount(addresses: [server.base])
        let m = model()
        await m.launch()
        await m.platformReportTask?.value // not awaited by the launch: it would come after `before`
        #expect(m.phase == .main)
        #expect(!m.consume(APIError.offline))
        server.route("GET /api/health", body: Data(#"{"ok":true,"version":"dev","serverId":"srv-stranger"}"#.utf8))
        let before = server.requests.count
        #expect(await !m.refreshAddress())
        #expect(m.phase == .main && m.isOffline && m.needsReconcile)
        #expect(server.requests.dropFirst(before).allSatisfy { $0.path == "/api/health" })
    }

    /// The server's id unchanged: the sign-in asks nothing more than before.
    @Test func signInWithTheSameIdAsksNoExtraHealth() async throws {
        let server = FakeServer()
        let stored = ServerAccount(serverId: "srv-1", addresses: [URL(string: server.base)!], userId: 1, userName: "A", avatar: "grad-1")
        AccountStore(defaults: defaults).save(stored)
        let m = model()
        await m.launch()
        let healthBefore = server.requests.filter { $0.path == "/api/health" }.count
        let admin = try #require(try profiles().first { $0.hasPassword })
        await m.signIn(admin, password: "fixture-admin", deviceName: "iPhone")
        #expect(m.account?.serverId == "srv-1")
        #expect(server.requests.filter { $0.path == "/api/health" }.count == healthBefore)
    }

    /// ui-app-4: a second window (or a re-created scene) does not launch again.
    @Test func startRunsOncePerProcess() async throws {
        let server = FakeServer()
        _ = try storedAccount(addresses: [server.base])
        let m = model()
        await m.start()
        #expect(m.phase == .main)
        let api = m.api
        await m.start()
        #expect(server.requests.filter { $0.path == "/api/me" }.count == 1)
        #expect(m.api === api)
        m.stopEvents()
    }

    /// The network watch starts before launch. Nothing changed meanwhile:
    /// the monitor's reports of the path as it is (it often makes two as it
    /// starts) do not ask the server again.
    @Test func startDoesNotProbeAgainOnThePathLaunchUsed() async throws {
        let server = FakeServer()
        _ = try storedAccount(addresses: [server.base])
        let wifi = NetworkPath(satisfied: true, interface: "en0 wifi", gateways: ["192.168.1.1"])
        let m = model(paths: [wifi, wifi])
        await m.start()
        #expect(m.phase == .main)
        // the decision after launch has had its time
        try await Task.sleep(for: .milliseconds(200))
        #expect(server.requests.filter { $0.path == "/api/health" }.count == 1)
        m.stopEvents()
    }

    /// The path changed while launch was still talking to the server (the
    /// phone joined Wi-Fi after the address was picked): the address is
    /// picked again once launch is over.
    @Test func aPathChangeDuringLaunchIsProbedAfterIt() async throws {
        let server = FakeServer()
        _ = try storedAccount(addresses: [server.base])
        let me = FakeServer.capture("me")
        // launch is held on `me()`, after its own address probe
        server.respond { $0.path == "/api/me" ? ((200, [:], me), 0.4) : nil }
        let m = model()
        let start = Task { await m.start() }
        await eventually { server.requests.contains { $0.path == "/api/me" } }
        #expect(server.requests.filter { $0.path == "/api/health" }.count == 1)
        let watch = try #require(m.connectivity)
        // the path as it was, then the change
        await watch.pathChanged(NetworkPath(satisfied: true, interface: "pdp_ip0 cellular"))
        await watch.pathChanged(NetworkPath(satisfied: true, interface: "en0 wifi", gateways: ["192.168.1.1"]))
        // not probed under launch's feet
        #expect(server.requests.filter { $0.path == "/api/health" }.count == 1)
        await start.value
        #expect(m.phase == .main)
        await eventually { server.requests.filter({ $0.path == "/api/health" }).count >= 2 }
        try await Task.sleep(for: .milliseconds(200))
        #expect(server.requests.filter { $0.path == "/api/health" }.count == 2)
        m.stopEvents()
    }

    /// ui-app-5: the home server moved (a new DHCP address). Connecting to
    /// its new address keeps the signed-in profile, its token and its
    /// downloads (all keyed by serverId), and puts the new address first.
    @Test func connectToMovedServerKeepsAccount() async throws {
        let home = FakeServer()
        let m = try await signedIn(home)
        let account = try #require(m.account)
        let away = "http://a\(UUID().uuidString.prefix(8).lowercased()).test:8420"
        var stored = account
        stored.addresses.append(URL(string: away)!)
        AccountStore(defaults: defaults).save(stored)
        FakeServer.registry.withLock { $0[home.host] = nil } // the old address is gone
        let moved = FakeServer(serverId: "srv-1")
        let again = model()
        await again.launch()
        #expect(again.phase == .offline)
        again.changeServerAddress()
        #expect(again.phase == .address)
        #expect(again.canCancelAddress)
        await again.connect(address: moved.base)
        #expect(again.phase == .main)
        #expect(again.account?.storageKey == account.storageKey)
        #expect(again.account?.addresses.map(\.absoluteString) == [moved.base, home.base, away])
        #expect(AccountStore(defaults: defaults).last?.addresses.first?.absoluteString == moved.base)
        #expect(try tokens.token(for: account) == "tok")
        #expect(await again.api?.resolver.active().absoluteString == moved.base)
    }

    /// Re-review minor: typing the server's known away address on the address
    /// screen must not make it «home» (`addresses[0]`); the order is kept.
    @Test func connectWithKnownAwayAddressKeepsHomeFirst() async throws {
        let home = FakeServer()
        let m = try await signedIn(home)
        let account = try #require(m.account)
        let away = FakeServer(serverId: "srv-1")
        var stored = account
        stored.addresses.append(URL(string: away.base)!)
        AccountStore(defaults: defaults).save(stored)
        let again = model()
        await again.launch()
        again.changeServerAddress()
        await again.connect(address: away.base)
        #expect(again.account?.storageKey == account.storageKey)
        #expect(AccountStore(defaults: defaults).last?.addresses.map(\.absoluteString) == [home.base, away.base])
        #expect(try tokens.token(for: account) == "tok")
        again.stopEvents()
    }

    /// core-net-1: the client maps a 401 on an unsigned request to
    /// `.server(401)`; that one keeps the token and the profile.
    @Test func unsignedUnauthorizedKeepsToken() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let account = try #require(m.account)
        m.handle(APIError.server(status: 401, message: nil))
        #expect(m.phase == .main)
        #expect(try tokens.token(for: account) == "tok")
        m.stopEvents()
    }

    /// ui-app-5: a wrong address (another Vault) leaves this server's accounts alone.
    @Test func connectToOtherServerKeepsOldAccounts() async throws {
        let home = FakeServer()
        let m = try await signedIn(home)
        let account = try #require(m.account)
        let other = FakeServer(serverId: "srv-2")
        m.changeServerAddress()
        await m.connect(address: other.base)
        #expect(m.phase == .profiles)
        let kept = AccountStore(defaults: defaults).accounts.first { $0.storageKey == account.storageKey }
        #expect(kept?.addresses.map(\.absoluteString) == [home.base])
        #expect(try tokens.token(for: account) == "tok")
        // «Назад» from the address screen goes back to the last profile
        m.changeServerAddress()
        await m.retry()
        #expect(m.phase == .main)
        #expect(m.account?.storageKey == account.storageKey)
    }

    /// The event stream is open to the server in use: another server's address closes it, so the sign-in there
    /// opens its own.
    @Test func connectToOtherServerMovesTheEventStream() async throws {
        let hold: FakeServer.Dynamic = { req in
            req.path == "/api/events" ? ((200, ["Content-Type": "text/event-stream"], Data()), 30) : nil
        }
        let asks = { (s: FakeServer) in s.requests.filter { $0.path == "/api/events" }.count }
        let home = FakeServer()
        let m = try await signedIn(home)
        home.respond(hold)
        m.startEvents()
        await eventually { asks(home) >= 1 }
        #expect(asks(home) == 1)
        let other = FakeServer(serverId: "srv-2")
        other.respond(hold)
        m.changeServerAddress()
        await m.connect(address: other.base)
        #expect(!m.eventsRunning)
        let admin = try #require(try profiles().first { $0.hasPassword })
        await m.signIn(admin, password: "fixture-admin", deviceName: "iPhone")
        m.startEvents()
        await eventually { asks(other) >= 1 }
        #expect(asks(other) == 1)
        m.stopEvents()
    }

    /// «Сменить профиль», then «Назад»: still signed in, nothing revoked,
    /// the same screens and client.
    @Test func switchThenCancelKeepsTheSession() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let account = try #require(m.account)
        let client = try #require(m.api)
        m.open(.search)
        await m.switchProfile()
        #expect(m.phase == .profiles)
        #expect(m.switchingFrom == account)
        #expect(m.profiles.count == 2)
        #expect(!server.requests.contains { $0.path == "/api/logout" })
        #expect(try tokens.token(for: account) == "tok")
        m.cancelSwitch()
        #expect(m.phase == .main)
        #expect(m.switchingFrom == nil)
        #expect(m.api === client)
        #expect(m.account == account)
        #expect(m.me?.id == account.userId)
        #expect(m.paths[.home] == [.search])
        // an app restart is signed in too
        let again = model()
        await again.launch()
        #expect(again.phase == .main)
        m.stopEvents()
        again.stopEvents()
    }

    /// Picking the profile being switched from returns without a password.
    @Test func pickingOwnProfileReturnsWithoutPassword() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let client = try #require(m.api)
        await m.switchProfile()
        let admin = try #require(m.profiles.first { $0.hasPassword })
        let asked = server.requests.filter { $0.path == "/api/auth/token" }.count
        await m.signIn(admin, password: nil, deviceName: "iPhone")
        #expect(m.signInError == nil)
        #expect(m.phase == .main)
        #expect(m.api === client)
        #expect(server.requests.filter { $0.path == "/api/auth/token" }.count == asked)
        m.stopEvents()
    }

    /// Another profile signs in first; only then is the old token revoked (its own Bearer).
    @Test func switchToAnotherProfileRevokesTheOldToken() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let account = try #require(m.account)
        await m.switchProfile()
        // a wrong password keeps the old session reachable
        server.error("POST /api/auth/token", status: 401, message: "Неверный пароль")
        let kid = try #require(m.profiles.first { !$0.hasPassword })
        await m.signIn(kid, password: nil, deviceName: "iPhone")
        #expect(m.signInError == "Неверный пароль")
        #expect(try tokens.token(for: account) == "tok")
        #expect(!server.requests.contains { $0.path == "/api/logout" })
        server.routeKidSignIn()
        await m.signIn(kid, password: nil, deviceName: "iPhone")
        #expect(m.phase == .main)
        #expect(m.account?.userId == 2)
        #expect(m.switchingFrom == nil)
        let logout = try #require(server.requests.first { $0.path == "/api/logout" })
        #expect(logout.method == "POST")
        #expect(logout.authorization == "Bearer tok")
        #expect(try tokens.token(for: account) == nil)
        m.stopEvents()
    }

    /// A 401 from another endpoint only asks `/api/me`: it answers, the session stays.
    @Test func unauthorizedElsewhereKeepsTheSessionWhileMeAnswers() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        let account = try #require(m.account)
        #expect(!m.consume(APIError.unauthorized("Нет доступа")))
        await m.sessionCheck?.value
        #expect(server.requests.last { $0.path == "/api/me" }?.authorization == "Bearer tok")
        #expect(m.phase == .main)
        #expect(m.account == account)
        #expect(try tokens.token(for: account) == "tok")
        // /api/me says 401 too: signed out
        server.error("GET /api/me", status: 401, message: "Нужно войти")
        m.handle(APIError.unauthorized(nil))
        await m.sessionCheck?.value
        #expect(m.phase == .profiles)
        #expect(m.account == nil)
        #expect(try tokens.token(for: account) == nil)
    }

    // MARK: foreground refresh (I-01)

    /// Requests of the foreground refresh: the profile, its language, Главная.
    private func foregroundRequests(_ server: FakeServer) -> [String] {
        server.requests.map(\.path).filter { ["/api/me", "/api/me/ui-language", "/api/home"].contains($0) }
    }

    /// A glance (Control Centre, a system alert: `.inactive` → `.active`, never the
    /// background) asks the server nothing.
    @Test func aGlanceWithoutTheBackgroundAsksNothing() async throws {
        let server = FakeServer()
        server.route("GET /api/home", body: FakeServer.capture("home"))
        let m = try await signedIn(server)
        let before = server.requests.count
        await m.sceneBecameActive()
        await m.sceneBecameActive()
        #expect(server.requests.count == before)
        m.stopEvents()
    }

    /// A return from the background still refreshes: the language, the profile, Главная.
    @Test func returnFromTheBackgroundRefreshes() async throws {
        let server = FakeServer()
        server.route("GET /api/home", body: FakeServer.capture("home"))
        let m = try await signedIn(server)
        let before = foregroundRequests(server).count
        let probes = { server.requests.filter { $0.path == "/api/health" }.count }
        let probed = probes()
        await m.sceneWentBackground()
        await m.sceneBecameActive()
        let asked = Array(foregroundRequests(server).dropFirst(before))
        #expect(Set(asked) == ["/api/me", "/api/me/ui-language", "/api/home"])
        #expect(asked.filter { $0 == "/api/home" }.count == 1)
        // the server's address is picked again first
        #expect(probes() > probed)
        m.stopEvents()
    }

    /// The «remote passwordless» screen waits for the server being reachable
    /// the other way: every return asks the address, a glance too.
    @Test func blockedScreenAsksTheAddressAtEveryReturn() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        await m.sceneWentBackground()
        await m.sceneBecameActive()
        m.handle(APIError.forbidden("Нельзя", remotePasswordless: true))
        #expect(m.phase == .blocked("Нельзя"))
        let probes = { server.requests.filter { $0.path == "/api/health" }.count }
        let before = probes()
        // a glance within the minute
        await m.sceneBecameActive()
        #expect(probes() > before)
        m.stopEvents()
    }

    /// A second return within the interval of the last refresh does not repeat it.
    @Test func quickSecondReturnAsksNothing() async throws {
        let server = FakeServer()
        server.route("GET /api/home", body: FakeServer.capture("home"))
        let m = try await signedIn(server)
        await m.sceneWentBackground()
        await m.sceneBecameActive()
        let before = server.requests.count
        await m.sceneWentBackground()
        await m.sceneBecameActive()
        #expect(server.requests.count == before)
        // later (the interval over) it asks again
        m.foregroundRefreshInterval = .zero
        await m.sceneWentBackground()
        await m.sceneBecameActive()
        #expect(server.requests.count > before)
        m.stopEvents()
    }

    /// Without an answer from the server every return retries.
    @Test func offlineReturnAlwaysRetries() async throws {
        let server = FakeServer()
        server.route("GET /api/home", body: FakeServer.capture("home"))
        let m = try await signedIn(server)
        await m.sceneWentBackground()
        await m.sceneBecameActive()
        m.isOffline = true
        let before = server.requests.filter { $0.path == "/api/health" }.count
        await m.sceneBecameActive()
        #expect(server.requests.filter { $0.path == "/api/health" }.count > before)
        m.stopEvents()
    }

    // MARK: the response cache (I-14)

    /// The session ends (the token is gone): what the session kept on disk goes.
    @Test func sessionEndClearsTheResponseCache() async throws {
        let cache = URLCache(memoryCapacity: 1 << 20, diskCapacity: 0, directory: nil)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FakeServerProtocol.self]
        config.urlCache = cache
        let server = FakeServer()
        let m = model(session: URLSession(configuration: config))
        await m.connect(address: server.base)
        let admin = try #require(try profiles().first { $0.hasPassword })
        await m.signIn(admin, password: "fixture-admin", deviceName: "iPhone")
        #expect(m.phase == .main)
        let cover = URLRequest(url: URL(string: server.base + "/api/images/1")!)
        let response = try #require(HTTPURLResponse(url: cover.url!, statusCode: 200, httpVersion: nil, headerFields: nil))
        cache.storeCachedResponse(CachedURLResponse(response: response, data: Data("cover".utf8)), for: cover)
        #expect(cache.cachedResponse(for: cover) != nil)
        server.error("GET /api/me", status: 401, message: "Нужно войти")
        m.handle(APIError.unauthorized(nil))
        await m.sessionCheck?.value
        #expect(m.phase == .profiles)
        #expect(cache.cachedResponse(for: cover) == nil)
    }

    // MARK: the event stream's retries (I-11)

    /// The server is reachable again: a loop that sleeps through a long backoff tries at once.
    @Test func eventLoopTriesAtOnceWhenTheServerIsBack() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.error("GET /api/events", status: 503, message: "down")
        m.eventRetryDelay = .seconds(30)
        let asks = { server.requests.filter { $0.path == "/api/events" }.count }
        m.startEvents()
        await eventually { asks() >= 1 }
        #expect(asks() == 1)
        // it now waits 30 s; a request that reached the server ends the wait
        m.isOffline = true
        m.noteOnline()
        await eventually { asks() >= 2 }
        m.stopEvents()
        #expect(asks() == 2)
    }

    /// An unreachable server is asked less and less often, not every few seconds.
    @Test func eventRetriesBackOff() async throws {
        let server = FakeServer()
        let m = try await signedIn(server)
        server.error("GET /api/events", status: 503, message: "down")
        m.eventRetryDelay = .milliseconds(20)
        m.eventRetryLimit = .seconds(1)
        let asks = { server.requests.filter { $0.path == "/api/events" }.count }
        m.startEvents()
        await eventually { asks() >= 2 } // a busy machine may start late
        try await Task.sleep(for: .milliseconds(500))
        m.stopEvents()
        // 20, 40, 80, 160, 320 ms between the tries: a fixed 20 ms would make about 25
        #expect(asks() >= 2)
        #expect(asks() <= 8)
    }
}
