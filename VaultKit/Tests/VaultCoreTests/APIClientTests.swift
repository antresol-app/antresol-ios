import Foundation
import Synchronization
import Testing
@testable import VaultCore

/// A client on a unique stub host. `plain` is the credential-less session
/// (a second stub session, so the tests see which one carried a request).
private struct Harness {
    let client: APIClient
    let stub: Stub
    let base: URL

    init(token: String? = "tok", session: URLSession = Stub.session(), _ handler: @escaping @Sendable (Stub.Seen) -> Stub.Outcome) {
        let host = Stub.host()
        base = URL(string: "http://\(host):8420")!
        stub = Stub(handler)
        Stub.register(stub, host: host)
        let resolver = AddressResolver(addresses: [base], probe: { _ in nil })
        client = APIClient(resolver: resolver, token: token, session: session, plainSession: Stub.session())
    }
}

private let device = DeviceInfo(id: "3F2504E0-4F89-11D3-9A0C-0305E82C3301", name: "iPhone", model: "iPhone17,3", version: "1.0.0", platform: "ios")

@Suite struct APIClientTests {
    // A profile's photo: its versioned address, resolved on the server like
    // any image path; none decodes as nil (the letter).
    @Test func profilePhoto() throws {
        let json = #"[{"id":1,"name":"A","avatar":"grad-1","photo":"/api/profiles/1/photo?v=17","hasPassword":false},{"id":2,"name":"B","avatar":"grad-2","hasPassword":false}]"#
        let list = try APIClient.decoder.decode([ProfileSummary].self, from: Data(json.utf8))
        #expect(list[0].photo == "/api/profiles/1/photo?v=17" && list[1].photo == nil)
        let me = try APIClient.decoder.decode(Me.self, from: Data(#"{"id":1,"name":"A","avatar":"grad-1","photo":"/api/profiles/1/photo?v=17","hasPassword":false,"isAdmin":true,"isKid":false,"remote":false}"#.utf8))
        #expect(me.photo == "/api/profiles/1/photo?v=17")
        let url = imageURL(server: URL(string: "http://nas.local:8420")!, ref: me.photo, width: 120)
        #expect(url?.absoluteString == "http://nas.local:8420/api/profiles/1/photo?v=17")
    }

    @Test func decodeProfilesAndMe() async throws {
        let profiles = try fixture("profiles")
        // an unknown key in the server's answer is ignored
        var me = try fixtureText("me")
        me = me.replacingOccurrences(of: "{", with: "{\n  \"futureField\": {\"a\": [1, 2]},", options: [], range: me.range(of: "{"))
        let meBody = me
        let h = Harness { req in
            switch req.path {
            case "/api/profiles": .respond(.data(profiles))
            case "/api/me": .respond(.json(meBody))
            default: .respond(.json("{}", status: 404))
            }
        }
        let list = try await h.client.profiles()
        #expect(list.count == 2)
        #expect(list[0].hasPassword)
        #expect(list.contains { !$0.hasPassword })
        let user = try await h.client.me()
        #expect(user.isAdmin)
        #expect(user.id == list[0].id)
        #expect(user.maxRating == nil)
    }

    @Test func issueTokenSendsJSONAndDevice() async throws {
        let answer = try fixture("auth-token")
        let h = Harness(token: nil) { _ in .respond(.data(answer)) }
        let resp = try await h.client.issueToken(userId: 1, password: "secret", device: device)
        #expect(resp.token == "tok")
        #expect(resp.user.isAdmin)
        let req = try #require(h.stub.requests.first)
        #expect(req.method == "POST")
        #expect(req.path == "/api/auth/token")
        #expect(req.header("Content-Type") == "application/json")
        #expect(req.header("Authorization") == nil)
        let body = try #require(req.body)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["userId"] as? Int == 1)
        #expect(json["password"] as? String == "secret")
        let dev = try #require(json["device"] as? [String: Any])
        #expect(dev["id"] as? String == device.id)
        #expect(dev["model"] as? String == "iPhone17,3")
        // the server offers a device as a TV only for the platform it is told
        #expect(dev["platform"] as? String == "ios")
    }

    @Test func reportPlatformPatchesTheDevice() async throws {
        let h = Harness(token: "tok") { _ in .respond(.data(Data(), status: 204)) }
        #expect(try await h.client.reportPlatform("ipados"))
        let req = try #require(h.stub.requests.first)
        #expect(req.method == "PATCH")
        #expect(req.path == "/api/me/device")
        #expect(req.header("Authorization") == "Bearer tok")
        #expect(req.header("Content-Type") == "application/json")
        let body = try #require(req.body)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: String])
        #expect(json == ["platform": "ipados"])
    }

    /// A server without the call goes on working: 404 and 405 are an answer, not an error.
    @Test(arguments: [404, 405]) func reportPlatformOlderServerIsAnAnswer(status: Int) async throws {
        let h = Harness { _ in .respond(.json(#"{"error":"no"}"#, status: status)) }
        #expect(try await h.client.reportPlatform("ios") == false)
    }

    @Test(arguments: [400, 401, 403, 500]) func reportPlatformOtherFailuresThrow(status: Int) async throws {
        let h = Harness { _ in .respond(.json(#"{"error":"no"}"#, status: status)) }
        await #expect(throws: APIError.self) { try await h.client.reportPlatform("ios") }
    }

    @Test func bearerHeaderSent() async throws {
        let profiles = try fixture("profiles")
        let me = try fixture("me")
        let h = Harness(token: "tok") { req in
            .respond(.data(req.path == "/api/me" ? me : profiles))
        }
        _ = try await h.client.me()
        _ = try await h.client.profiles()
        _ = try await h.client.data(from: h.base.appending(path: "api/images/local/9/poster"))
        #expect(h.stub.requests.count == 3)
        for req in h.stub.requests {
            #expect(req.header("Authorization") == "Bearer tok")
            // the server shows this app what the first App Store build is spared
            #expect(req.header("X-Vault-Caps") == "external-audio")
        }
    }

    @Test func noBearerToForeignHost() async throws {
        let h = Harness(token: "tok") { _ in .respond(.json("{}")) }
        let tmdb = Stub { _ in .respond(.data(Data([0xFF, 0xD8, 0xFF]))) }
        Stub.register(tmdb, host: "image.tmdb.org")
        let (data, response) = try await h.client.data(from: URL(string: "https://image.tmdb.org/t/p/w500/poster.jpg")!)
        #expect(response.statusCode == 200)
        #expect(data.count == 3)
        let req = try #require(tmdb.requests.first)
        #expect(req.header("Authorization") == nil)
        // the server's own host on another port, or over https: also foreign
        _ = try await h.client.data(from: URL(string: "http://\(h.base.host()!):9999/x")!)
        _ = try await h.client.data(from: URL(string: "https://\(h.base.host()!):8420/x")!)
        #expect(h.stub.requests.count == 2)
        for req in h.stub.requests {
            #expect(req.header("Authorization") == nil)
        }
    }

    @Test func noContentTypeWithoutBody() async throws {
        let me = try fixture("me")
        let h = Harness { req in
            req.path == "/api/logout" ? .respond(.data(Data(), status: 204)) : .respond(.data(me))
        }
        _ = try await h.client.me()
        try await h.client.logout()
        #expect(h.stub.requests.count == 2)
        for req in h.stub.requests {
            #expect(req.header("Content-Type") == nil)
        }
        #expect(h.stub.requests[1].method == "POST")
        #expect(h.stub.requests[1].header("Authorization") == "Bearer tok")
    }

    @Test func noCookiesStoredOrSent() async throws {
        // a session that does keep cookies: the client must still neither send nor store them
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        let storage = HTTPCookieStorage.sharedCookieStorage(forGroupContainerIdentifier: "vault.test.\(UUID().uuidString)")
        config.httpCookieStorage = storage
        let me = try fixture("me")
        let h = Harness(session: URLSession(configuration: config)) { _ in
            .respond(.data(me, headers: ["Set-Cookie": "vault_session=stale; Path=/; HttpOnly"]))
        }
        storage.setCookie(HTTPCookie(properties: [.name: "vault_session", .value: "old", .domain: h.base.host()!, .path: "/"])!)
        _ = try await h.client.me()
        _ = try await h.client.me()
        for req in h.stub.requests {
            #expect(req.header("Cookie") == nil)
        }
        #expect(storage.cookies(for: h.base)?.map(\.value) == ["old"])
        // the default sessions keep no cookies at all
        #expect(URLSession.ephemeralNoCredentials.configuration.httpCookieStorage == nil)
        #expect(URLSession.ephemeralNoCredentials.configuration.httpShouldSetCookies == false)
        #expect(URLSession.vault.configuration.httpCookieStorage == nil)
        #expect(URLSession.vault.configuration.httpShouldSetCookies == false)
    }

    @Test func errorUnauthorized() async throws {
        let h = Harness { _ in .respond(.json(#"{"error":"Нужно войти"}"#, status: 401)) }
        await #expect(throws: APIError.unauthorized("Нужно войти")) { try await h.client.me() }
    }

    @Test func errorForbiddenRemotePasswordless() async throws {
        let msg = "Для входа не из дома у профиля должен быть пароль."
        let h = Harness { req in
            req.path == "/api/me"
                ? .respond(.json(#"{"error":"\#(msg)"}"#, status: 403, headers: ["X-Vault-Error": "remote-passwordless"]))
                : .respond(.json(#"{"error":"Нет доступа"}"#, status: 403))
        }
        await #expect(throws: APIError.forbidden(msg, remotePasswordless: true)) { try await h.client.me() }
        await #expect(throws: APIError.forbidden("Нет доступа", remotePasswordless: false)) { try await h.client.profiles() }
    }

    @Test func errorServerNoMessage() async throws {
        let h = Harness { _ in .respond(.data(Data(), status: 500)) }
        await #expect(throws: APIError.server(status: 500, message: nil)) { try await h.client.me() }
    }

    @Test func errorNotFoundAndTooMany() async throws {
        let h = Harness { req in
            req.path == "/api/me"
                ? .respond(.json(#"{"error":"Не найдено"}"#, status: 404))
                : .respond(.json(#"{"error":"Подождите"}"#, status: 429, headers: ["Retry-After": "7"]))
        }
        await #expect(throws: APIError.notFound("Не найдено")) { try await h.client.me() }
        await #expect(throws: APIError.tooMany("Подождите", retryAfter: 7)) { try await h.client.profiles() }
    }

    @Test func shuffleErrorKeepsServerMessage() async throws {
        let h = Harness { _ in .respond(.json(#"{"error":"Не найдено"}"#, status: 404)) }
        await #expect(throws: APIError.notFound("Не найдено")) { try await h.client.shuffle(.artist(8)) }
        await #expect(throws: APIError.notFound("Не найдено")) { try await h.client.genres() }
    }

    @Test func apiSongsStarredAndTrack() async throws {
        let album = try fixtureText("album")
        let detail = try JSONSerialization.jsonObject(with: Data(album.utf8)) as? [String: Any]
        let first = try #require((detail?["tracks"] as? [[String: Any]])?.first)
        let trackBody = String(decoding: try JSONSerialization.data(withJSONObject: first), as: UTF8.self)
        let h = Harness { req in
            switch (req.method, req.path) {
            case ("GET", "/api/music/songs"): .respond(.json(#"{"items":[],"total":0}"#))
            case ("GET", "/api/music/tracks/42"): .respond(.json(trackBody))
            case ("PATCH", "/api/music/playlists/5"): .respond(.json(#"{"id":5,"name":"Дорога","trackCount":4,"durationMs":0,"covers":[]}"#))
            case ("POST", "/api/music/playlists"): .respond(.data(Data(), status: 204))
            default: .respond(.json("{}", status: 404))
            }
        }
        // «Избранное»: starred=1 (and only then)
        _ = try await h.client.songs(starred: true)
        _ = try await h.client.songs()
        let songs = h.stub.requests.filter { $0.path == "/api/music/songs" }
        #expect(songs.count == 2)
        #expect(URLComponents(url: songs[0].url, resolvingAgainstBaseURL: false)?.queryItems?.contains(URLQueryItem(name: "starred", value: "1")) == true)
        #expect(URLComponents(url: songs[1].url, resolvingAgainstBaseURL: false)?.queryItems?.contains { $0.name == "starred" } == false)
        // one song
        let t = try await h.client.track(id: 42)
        #expect(t.id == Int64(first["id"] as? Int ?? -1))
        #expect(t.title == first["title"] as? String)
        #expect(h.stub.requests.last?.path == "/api/music/tracks/42")
        // «Добавить в плейлист»: PATCH {"append":[42]}, the answer ignored
        try await h.client.appendToPlaylist(id: 5, trackIds: [42])
        let patch = try #require(h.stub.requests.last)
        #expect(patch.method == "PATCH")
        #expect(patch.path == "/api/music/playlists/5")
        let body = try #require(patch.body)
        #expect(try JSONSerialization.jsonObject(with: body) as? [String: [Int]] == ["append": [42]])
        // «Создать» with an empty answer (demo mode) → nil
        let created = try await h.client.createPlaylist(name: "Вечер", trackIds: [42])
        #expect(created == nil)
        let post = try #require(h.stub.requests.last)
        #expect(post.method == "POST")
        let postBody = try #require(post.body)
        let json = try #require(try JSONSerialization.jsonObject(with: postBody) as? [String: Any])
        #expect(json["name"] as? String == "Вечер")
        #expect(json["trackIds"] as? [Int] == [42])
    }

    @Test func offlineMapping() async throws {
        for code in [URLError.Code.cannotConnectToHost, .notConnectedToInternet, .timedOut, .networkConnectionLost, .cannotFindHost, .dnsLookupFailed,
                     // cellular data off for the app, roaming off, a call without simultaneous data, a captive portal
                     .dataNotAllowed, .internationalRoamingOff, .callIsActive, .cannotLoadFromNetwork, .secureConnectionFailed] {
            let h = Harness { _ in .fail(URLError(code)) }
            await #expect(throws: APIError.offline) { try await h.client.me() }
        }
    }

    /// Every request path shares the one classifier: downloads, subtitles,
    /// the events stream and the playlist waiter map the same codes.
    @Test func offlineMappingSharedByEveryPath() async throws {
        let h = Harness { _ in .fail(URLError(.dataNotAllowed)) }
        let dest = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        await #expect(throws: APIError.offline) { try await h.client.download(from: h.base.appending(path: "api/download/1"), to: dest) }
        await #expect(throws: APIError.offline) { _ = try await h.client.subtitles(path: "/api/subs/1/1.vtt") }
        await #expect(throws: APIError.offline) { _ = try await h.client.events() }
        await #expect(throws: APIError.offline) {
            try await PlaylistWaiter.wait(url: h.base.appending(path: "hls/1/index.m3u8"), using: Stub.session(), timeout: 1)
        }
    }

    /// A refused playlist keeps the server's message (it used to be dropped).
    @Test func playlistWaiterKeepsServerMessage() async throws {
        let h = Harness { _ in .respond(.json(#"{"error":"Нужно войти"}"#, status: 401)) }
        await #expect(throws: APIError.unauthorized("Нужно войти")) {
            try await PlaylistWaiter.wait(url: h.base.appending(path: "hls/1/index.m3u8"), using: Stub.session(), timeout: 1)
        }
    }

    /// core-net-1: the resolver switching addresses while requests are in
    /// flight must never send one of them unsigned (the 401 would delete the
    /// token). The URL and the token check read the address once.
    @Test func addressSwitchMidRequestKeepsBearer() async throws {
        let home = Stub.host(), away = Stub.host()
        let stub = Stub { _ in .respond(.json(#"{"ok":true}"#)) }
        Stub.register(stub, host: home)
        Stub.register(stub, host: away)
        let homeURL = URL(string: "http://\(home):8420")!, awayURL = URL(string: "http://\(away):8420")!
        let flip = Mutex(false)
        // each refresh lands on the other address
        let resolver = AddressResolver(addresses: [homeURL, awayURL], serverId: "srv") { url in
            if url == homeURL { return flip.withLock { $0.toggle(); return $0 } ? "srv" : nil }
            return "srv"
        }
        let client = APIClient(resolver: resolver, token: "tok", session: Stub.session(), plainSession: Stub.session())
        let flipping = (0..<8).map { _ in
            Task { while !Task.isCancelled { await resolver.refresh() } }
        }
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<1000 {
                group.addTask { try? await client.sendNoContent("POST", "/api/x", body: nil as EmptyBody?) }
            }
        }
        flipping.forEach { $0.cancel() }
        let unsigned = stub.requests.filter { $0.header("Authorization") == nil }
        #expect(stub.requests.count == 1000)
        #expect(unsigned.isEmpty, "\(unsigned.count) of 1000 requests went out without the token")
    }

    /// core-net-1 (reader and comic paths): a URL built from one address and
    /// sent after a refresh switched to the other is still the account's
    /// server, so it goes out signed.
    @Test func addressSwitchBetweenBuildAndSendKeepsBearer() async throws {
        let home = Stub.host(), away = Stub.host()
        let stub = Stub { _ in .respond(.json(#"{"ok":true}"#)) }
        Stub.register(stub, host: home)
        Stub.register(stub, host: away)
        let homeURL = URL(string: "http://\(home):8420")!, awayURL = URL(string: "http://\(away):8420")!
        let homeAnswers = Mutex(true)
        let resolver = AddressResolver(addresses: [homeURL, awayURL], serverId: "srv") { url in
            url == homeURL ? (homeAnswers.withLock { $0 } ? "srv" : nil) : "srv"
        }
        let client = APIClient(resolver: resolver, token: "tok", session: Stub.session(), plainSession: Stub.session())
        let source = ServerBookSource(api: client)
        // built on home, then the refresh moves to away before the send
        let built = await client.url("/api/stream/7")
        #expect(built.host() == home)
        homeAnswers.withLock { $0 = false }
        await resolver.refresh()
        #expect(await resolver.active() == awayURL)
        _ = try await client.data(from: built)
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try await client.download(from: built, to: file)
        try? FileManager.default.removeItem(at: file)
        // and the other way round, through the reader source
        let comicURL = await client.comicPageURL(fileId: 3, n: 0)
        #expect(comicURL.host() == away)
        homeAnswers.withLock { $0 = true }
        await resolver.refresh()
        #expect(await resolver.active() == homeURL)
        _ = try await client.data(from: comicURL)
        _ = try await source.comicPage(fileId: 3, n: 1)
        _ = try await source.data(fileId: 7)
        #expect(stub.requests.count == 5)
        #expect(stub.requests.allSatisfy { $0.header("Authorization") == "Bearer tok" })
    }

    /// On another network the home address may be a stranger's: while no address answers with this server's id,
    /// the token does not leave over plain http, whichever way the URL was built. An address that answers again
    /// is found by the next request; https names its host by its certificate and is asked as before.
    @Test func noTokenToAnAddressThatDoesNotAnswerAsTheServer() async throws {
        let home = Stub.host(), safe = Stub.host()
        let stub = Stub { _ in .respond(.json(#"{"ok":true}"#)) }
        Stub.register(stub, host: home)
        Stub.register(stub, host: safe)
        let homeURL = URL(string: "http://\(home):8420")!
        let answer = Mutex<String?>("srv")
        let resolver = AddressResolver(addresses: [homeURL], serverId: "srv") { _ in answer.withLock { $0 } }
        let client = APIClient(resolver: resolver, token: "tok", session: Stub.session(), plainSession: Stub.session())
        await resolver.refresh()
        let built = await client.url("/api/stream/7")
        let keys = MediaKeyProvider(api: client)
        for id in [nil, "stranger"] {
            answer.withLock { $0 = id }
            await resolver.refresh()
            await #expect(throws: APIError.offline) { try await client.sendNoContent("POST", "/api/x", body: nil as EmptyBody?) }
            await #expect(throws: APIError.offline) { _ = try await client.data(from: built) }
            await #expect(throws: APIError.offline) { _ = try await client.events() }
            await #expect(throws: APIError.offline) { _ = try await keys.keyed(built) }
        }
        #expect(stub.requests.isEmpty)
        // a sign-in client has no token to lose: it still asks (the profile picker of a server made anew)
        let anon = APIClient(resolver: resolver, token: nil, session: Stub.session(), plainSession: Stub.session())
        try await anon.sendNoContent("POST", "/api/x", body: nil as EmptyBody?)
        // back: no refresh of the app's own is needed
        answer.withLock { $0 = "srv" }
        try await client.sendNoContent("POST", "/api/x", body: nil as EmptyBody?)
        #expect(stub.requests.map { $0.header("Authorization") } == [nil, "Bearer tok"])

        let overTLS = AddressResolver(addresses: [URL(string: "https://\(safe)")!], serverId: "srv") { _ in nil }
        await overTLS.refresh()
        try await APIClient(resolver: overTLS, token: "tok", session: Stub.session(), plainSession: Stub.session())
            .sendNoContent("POST", "/api/x", body: nil as EmptyBody?)
        #expect(stub.requests.last?.header("Authorization") == "Bearer tok")
    }

    /// The reader paths under a resolver flipping home/away all the time.
    @Test func readerFetchesStaySignedWhileAddressFlips() async throws {
        let home = Stub.host(), away = Stub.host()
        let stub = Stub { _ in .respond(.json(#"{"ok":true}"#)) }
        Stub.register(stub, host: home)
        Stub.register(stub, host: away)
        let homeURL = URL(string: "http://\(home):8420")!, awayURL = URL(string: "http://\(away):8420")!
        let flip = Mutex(false)
        let resolver = AddressResolver(addresses: [homeURL, awayURL], serverId: "srv") { url in
            if url == homeURL { return flip.withLock { $0.toggle(); return $0 } ? "srv" : nil }
            return "srv"
        }
        let client = APIClient(resolver: resolver, token: "tok", session: Stub.session(), plainSession: Stub.session())
        let source = ServerBookSource(api: client)
        let flipping = (0..<8).map { _ in
            Task { while !Task.isCancelled { await resolver.refresh() } }
        }
        await withTaskGroup(of: Void.self) { group in
            for i in 0..<600 {
                group.addTask {
                    if i % 2 == 0 { _ = try? await source.data(fileId: 1) } else { _ = try? await source.comicPage(fileId: 2, n: i) }
                }
            }
        }
        flipping.forEach { $0.cancel() }
        let unsigned = stub.requests.filter { $0.header("Authorization") == nil }
        #expect(stub.requests.count == 600)
        #expect(unsigned.isEmpty, "\(unsigned.count) of 600 reader requests went out without the token")
    }

    /// A 401 on a request that carried no token says nothing about the
    /// token: it must not come back as `.unauthorized` (which signs out).
    @Test func unsignedUnauthorizedIsNotSessionLoss() async throws {
        let foreign = Stub.host()
        let stub = Stub { _ in .respond(.json(#"{"error":"nope"}"#, status: 401)) }
        Stub.register(stub, host: foreign)
        let h = Harness { _ in .respond(.json("{}")) }
        let url = URL(string: "http://\(foreign):8420/api/stream/1")!
        await #expect(throws: APIError.server(status: 401, message: "nope")) { _ = try await h.client.data(from: url) }
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        await #expect(throws: APIError.server(status: 401, message: "nope")) { try await h.client.download(from: url, to: file) }
        #expect(stub.requests.allSatisfy { $0.header("Authorization") == nil })
        // a signed request's 401 is still the session's
        let signed = Harness { _ in .respond(.json(#"{"error":"Нужно войти"}"#, status: 401)) }
        await #expect(throws: APIError.unauthorized("Нужно войти")) { _ = try await signed.client.data(from: signed.base.appending(path: "api/stream/1")) }
        // a client without a token (sign-in) keeps .unauthorized: a wrong password
        let anon = Harness(token: nil) { _ in .respond(.json(#"{"error":"Неверный пароль"}"#, status: 401)) }
        await #expect(throws: APIError.unauthorized("Неверный пароль")) { _ = try await anon.client.data(from: anon.base.appending(path: "api/x")) }
    }

    @Test func decodingErrorIsTyped() async throws {
        let h = Harness { _ in .respond(.json(#"{"id":"not a number"}"#)) }
        do {
            _ = try await h.client.me()
            Issue.record("expected a decoding error")
        } catch let APIError.decoding(text) {
            #expect(!text.isEmpty)
        }
    }

    @Test func imageURLRule() {
        let server = URL(string: "http://192.168.1.10:8420")!
        #expect(imageURL(server: server, ref: "https://image.tmdb.org/t/p/w500/a.jpg")?.absoluteString == "https://image.tmdb.org/t/p/w500/a.jpg")
        #expect(imageURL(server: server, ref: "/api/images/local/9/poster")?.absoluteString == "http://192.168.1.10:8420/api/images/local/9/poster")
        #expect(imageURL(server: server, ref: "abc def.jpg")?.absoluteString == "http://192.168.1.10:8420/api/images/abc%20def.jpg")
        #expect(imageURL(server: server, ref: nil) == nil)
        // a width asks the server for its copy at the smallest step that wide (the web's steps)
        #expect(imageURL(server: server, ref: "abc def.jpg", width: 300)?.absoluteString == "http://192.168.1.10:8420/api/images/abc%20def.jpg?w=320")
        #expect(imageURL(server: server, ref: "/api/images/local/9/poster", width: 320)?.absoluteString == "http://192.168.1.10:8420/api/images/local/9/poster?w=320")
        #expect(imageURL(server: server, ref: "/api/images/local/9/poster", width: 1)?.query() == "w=160")
        #expect(imageURL(server: server, ref: "/api/images/local/9/poster", width: 1921)?.query() == nil)
        // not the server's resizable images: as they are
        #expect(imageURL(server: server, ref: "/api/images/frame/9", width: 300)?.query() == nil)
        #expect(imageURL(server: server, ref: "/api/images/x?v=2", width: 300)?.query() == "v=2")
        #expect(imageURL(server: server, ref: "/api/trickplay/9/sheet", width: 300)?.query() == nil)
        #expect(imageURL(server: server, ref: "https://image.tmdb.org/t/p/w500/a.jpg", width: 300)?.absoluteString == "https://image.tmdb.org/t/p/w500/a.jpg")
        #expect(imageURL(server: server, ref: "") == nil)
    }

    @Test func urlUsesActiveAddress() async throws {
        let h = Harness { _ in .respond(.json("{}")) }
        let url = await h.client.url("/api/items", query: [URLQueryItem(name: "kind", value: "movie")])
        #expect(url.absoluteString == h.base.absoluteString + "/api/items?kind=movie")
    }

    @Test func healthReadsServerDate() async throws {
        let health = try fixture("health")
        let h = Harness { _ in .respond(.data(health, headers: ["Date": "Sun, 25 Oct 2026 19:30:00 GMT"])) }
        let (info, date) = try await h.client.health(at: h.base)
        #expect(info.ok)
        #expect(!info.serverId.isEmpty)
        #expect(date == RFC3339.date(from: "2026-10-25T19:30:00Z"))
        #expect(h.stub.requests.first?.header("Authorization") == nil)
    }

    @Test func lyricsOffsetDecodesAndSets() async throws {
        let h = Harness { req in
            switch (req.method, req.path) {
            case ("GET", "/api/music/tracks/7/lyrics"):
                .respond(.json(#"{"lyrics":"[00:01.00]One","synced":true,"source":"lrclib","offsetMs":-1250}"#))
            case ("GET", "/api/music/tracks/8/lyrics"):
                .respond(.json(#"{"lyrics":"Words","synced":false}"#))
            case ("PUT", "/api/music/tracks/7/lyrics/offset"): .respond(.json(#"{"offsetMs":10000}"#))
            default: .respond(.json("{}", status: 404))
            }
        }
        #expect(try await h.client.lyrics(trackId: 7).offsetMs == -1250)
        // an older server has no offsetMs
        #expect(try await h.client.lyrics(trackId: 8).offsetMs == 0)
        #expect(try await h.client.setLyricsOffset(trackId: 7, offsetMs: 12000) == 10000)
        let req = try #require(h.stub.requests.last)
        #expect(req.method == "PUT")
        let body = try #require(req.body)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["offsetMs"] as? Int == 12000)
    }
}

@Suite struct TrickplayEndpointTests {
    @Test func indexOrNilUntilMade() async throws {
        let ready = Harness { req in
            req.path == "/api/files/5/trickplay"
                ? .respond(.json(#"{"version":1,"key":"k","interval":10,"width":320,"height":180,"columns":10,"rows":10,"count":3,"sheets":1}"#))
                : .respond(.json("{}", status: 500))
        }
        let ix = try await ready.client.trickplay(fileId: 5)
        #expect(ix?.count == 3)
        #expect(ready.stub.requests.first?.header("Authorization") == "Bearer tok")

        let none = Harness { _ in .respond(.json(#"{"error":"Превью для перемотки ещё не готовы"}"#, status: 404)) }
        #expect(try await none.client.trickplay(fileId: 5) == nil)
    }
}

/// «Звук и субтитры»: GET /api/me/playback-prefs, PUT …/prefer-cleaned.
@Suite struct PlaybackPrefsEndpointTests {
    /// A copy of an external track names it like the play request.
    @Test func deviceCopyCarriesAudioSrc() async throws {
        let h = Harness { _ in .respond(.json(#"{"id":"c1","state":"queued","progress":0,"size":0,"fileId":5}"#, status: 202)) }
        _ = try await h.client.requestDeviceCopy(fileId: 5, quality: "auto", audioIndex: 2000, audioSrc: "c1e4")
        _ = try await h.client.requestDeviceCopy(fileId: 5, quality: "auto", audioIndex: nil)
        let bodies = h.stub.requests.map { req in
            (req.body.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
        }
        #expect(bodies.count == 2)
        #expect(bodies[0]["audioIndex"] as? Int == 2000 && bodies[0]["audioSrc"] as? String == "c1e4")
        #expect(bodies[1]["audioIndex"] == nil && bodies[1]["audioSrc"] == nil)
    }

    @Test func roundTrip() async throws {
        let answer = #"{"audioLangs":["ru"],"subMode":"off","subLangs":[],"subSize":"m","subBackground":"translucent","custom":true,"preferCleaned":true}"#
        let h = Harness { _ in .respond(.json(answer)) }
        let p = try await h.client.playbackPrefs()
        #expect(p.preferCleaned && p.custom)
        let saved = try await h.client.setPreferCleaned(true)
        #expect(saved.preferCleaned)
        let put = try #require(h.stub.requests.last)
        #expect(put.method == "PUT" && put.path == "/api/me/playback-prefs/prefer-cleaned")
        let putBody = try #require(put.body)
        // the switch alone: the defaults are not sent (they would become the profile's own)
        let json = try #require(try JSONSerialization.jsonObject(with: putBody) as? [String: Any])
        #expect(json.count == 1 && json["on"] as? Bool == true)
        #expect(h.stub.requests.first?.method == "GET" && h.stub.requests.first?.path == "/api/me/playback-prefs")
    }

    /// «Пропускать сам»: read with the prefs (an older server says nothing),
    /// saved one kind at a time (the other kinds stay on the server).
    @Test func autoSkipIsReadAndSavedPartially() async throws {
        let h = Harness { req in
            req.method == "PUT"
                ? .respond(.json(#"{"audioLangs":["ru"],"subMode":"off","autoSkip":{"recap":false,"intro":true,"credits":false}}"#))
                : .respond(.json(#"{"audioLangs":["ru"],"subMode":"off"}"#))
        }
        let old = try await h.client.playbackPrefs()
        #expect(old.autoSkip == nil)
        let saved = try await h.client.setAutoSkip(.intro, true)
        let put = try #require(h.stub.requests.last)
        #expect(put.method == "PUT" && put.path == "/api/me/playback-prefs/auto-skip")
        let putBody = try #require(put.body)
        let json = try #require(try JSONSerialization.jsonObject(with: putBody) as? [String: Any])
        #expect(json.count == 1 && json["intro"] as? Bool == true)
        #expect(saved.autoSkip == AutoSkip(recap: false, intro: true, credits: false))
        _ = try await h.client.setAutoSkip(.credits, false)
        let offBody = try #require(h.stub.requests.last?.body)
        let off = try #require(try JSONSerialization.jsonObject(with: offBody) as? [String: Any])
        #expect(off.count == 1 && off["credits"] as? Bool == false)
    }
}
