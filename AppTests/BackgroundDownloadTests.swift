import AVFoundation
import Foundation
import Testing
import VaultCore
import VaultUI
#if os(iOS)
import UIKit
#endif

/// The download engine over a real background URLSession, against the
/// fixture server. Skipped without `VAULT_FIXTURE_URL`. Each test uses its
/// own session identifier, so it never meets the app delegate's session.
@MainActor
@Suite(.serialized, .enabled(if: AppTestSupport.fixtureURL != nil, "VAULT_FIXTURE_URL is not set"))
struct BackgroundDownloadTests {
    struct Signed {
        let model: AppModel
        let account: ServerAccount
        let tokens: MemoryTokenStore
    }

    /// A model signed in as «Админ» on the fixture server (its token in `tokens`).
    private func signedIn() async throws -> Signed {
        let url = try #require(AppTestSupport.fixtureURL)
        let support = FileManager.default.temporaryDirectory.appending(path: "vault-apptests-\(UUID().uuidString)")
        let tokens = MemoryTokenStore()
        let model = AppModel(defaults: AppTestSupport.freshDefaults(), tokens: tokens, supportDirectory: support)
        await model.connect(address: url)
        let admin = try #require(model.profiles.first { $0.hasPassword })
        await model.signIn(admin, password: AppTestSupport.adminPassword, deviceName: "VaultAppTests")
        #expect(model.phase == .main)
        return Signed(model: model, account: try #require(model.account), tokens: tokens)
    }

    private func engine(for s: Signed) async -> (DownloadEngine, URLSessionTransport, OfflineLibraries) {
        let root = FileManager.default.temporaryDirectory.appending(path: "vault-offline-\(UUID().uuidString)", directoryHint: .isDirectory)
        let config = URLSessionTransport.backgroundConfiguration(identifier: AppIdentifiers.downloadsSession + ".tests." + UUID().uuidString)
        let transport = URLSessionTransport(configuration: config, incomingRoot: root)
        let libraries = OfflineLibraries(root: root)
        let account = s.account
        let defaults = AppTestSupport.freshDefaults()
        defaults.set(false, forKey: DownloadEngine.wifiOnlyKey)
        let engine = DownloadEngine(transport: transport, libraries: libraries, tokens: s.tokens, accounts: { [account] }, defaults: defaults)
        await engine.start()
        return (engine, transport, libraries)
    }

    private func movie(_ title: String, in model: AppModel) async throws -> ItemDetail {
        let api = try #require(model.api)
        let page = try await api.items(kind: "movie")
        let card = try #require(page.items.first { $0.title == title }, "no \(title) on the fixture server")
        return try await api.item(id: card.id)
    }

    /// Polls `condition` every 200 ms for up to `seconds`.
    private func wait(_ seconds: Double, _ condition: () async -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return await condition()
    }

    @Test func backgroundSessionDownloadsFixture() async throws {
        let s = try await signedIn()
        let (engine, transport, libraries) = await engine(for: s)
        defer { transport.invalidate() }
        let item = try await movie("Fixture Three", in: s.model) // H.264/AAC MP4
        let file = try #require(item.files.first)
        let key = DownloadKey(kind: .movie, id: item.id)
        await engine.save(DownloadRequest(key: key, title: item.title, subtitle: ""),
                          assets: [Asset(remotePath: DownloadPlan.detailPath(key), localBase: "detail"),
                                   Asset(remotePath: "/api/stream/\(file.id)", localBase: "video-1", expectedBytes: file.size)],
                          account: s.account)
        let library = libraries.library(for: s.account)
        #expect(await wait(60) { await library.entry(key)?.state == .done })
        let media = OfflineMedia(library: library, tokens: s.tokens)
        let video = try #require(await media.localVideo(itemId: item.id))
        #expect(video.parts.first?.pathExtension == "mp4")
        #expect(try await AVURLAsset(url: try #require(video.parts.first)).load(.isPlayable))
        #expect(await library.entry(key)?.bytes ?? 0 >= file.size)
    }

    /// «Сохранить офлайн» as the app does it: the item page's action through
    /// AppModel and DownloadCenter, a device copy at 480, the real background
    /// session; the button must end at «Сохранено на устройстве ✓» with a
    /// playable file.
    @Test func savedThroughTheAppEndsDone() async throws {
        let s = try await signedIn()
        let (engine, transport, libraries) = await engine(for: s)
        defer { transport.invalidate() }
        s.model.attach(engine)
        let item = try await movie("Fixture One", in: s.model)
        let key = DownloadKey(kind: .movie, id: item.id)
        await s.model.saveVideo(itemId: item.id, quality: "480")
        let center = s.model.downloadCenter
        var seen: [String] = []
        let ok = await wait(240) {
            await center.refresh()
            let state = center.state(for: key)
            let text = "\(state)"
            if seen.last != text { seen.append(text) }
            return state == .done
        }
        #expect(ok, "states: \(seen.suffix(12))")
        let library = libraries.library(for: s.account)
        let entry = await library.entry(key)
        #expect(entry?.state == .done, "entry: \(String(describing: entry))")
        let media = OfflineMedia(library: library, tokens: s.tokens)
        let url = try #require(await media.localVideo(itemId: item.id)?.parts.first)
        #expect(try await AVURLAsset(url: url).load(.isPlayable))
        await engine.remove(key, account: s.account)
    }

    #if os(macOS)
    @Test func deviceCopyEndToEnd() async throws {
        let s = try await signedIn()
        let (engine, transport, libraries) = await engine(for: s)
        defer { transport.invalidate() }
        let item = try await movie("Fixture Two", in: s.model) // HEVC 10-bit MKV, E-AC-3, SRT
        let key = DownloadKey(kind: .movie, id: item.id)
        await engine.save(DownloadRequest(key: key, title: item.title, subtitle: "", quality: "480"), account: s.account)
        let library = libraries.library(for: s.account)
        #expect(await wait(240) { await library.entry(key)?.state == .done })
        let entry = await library.entry(key)
        #expect(entry?.error == nil)
        let media = OfflineMedia(library: library, tokens: s.tokens)
        let url = try #require(await media.localVideo(itemId: item.id)?.parts.first)
        let asset = AVURLAsset(url: url)
        #expect(try await asset.load(.isPlayable))
        let group = try #require(try await asset.loadMediaSelectionGroup(for: .legible))
        #expect(group.options.count >= 1)
    }
    #endif

    #if os(iOS) && !targetEnvironment(simulator)
    /// The app delegate made the engine at launch (no scene needed), and
    /// `reattach()` finds a task this run started on its session.
    /// `UIApplication.shared.delegate` is SwiftUI's adaptor object, not ours:
    /// the delegate is reached through `AppPlatforms.current`.
    @Test func engineExistsWithoutScene() async throws {
        let shared = UIApplication.shared.delegate.map { String(describing: type(of: $0)) } ?? "nil"
        let platform = try #require(await AppPlatforms.current, "no AppPlatform registered (UIApplication delegate: \(shared))")
        let engine = try #require(await platform.downloadEngine)
        let s = try await signedIn()
        // the delegate's engine reads the real account store and token store: add the
        // test account for the duration of the test, then put the previous state back
        let store = AccountStore(defaults: .standard)
        let previous = store.last
        let tokens = TokenStores.platformDefault()
        let token = try #require(try s.tokens.token(for: s.account))
        store.save(s.account)
        try tokens.save(token, for: s.account)
        defer {
            store.remove(s.account)
            try? tokens.delete(for: s.account)
            if let previous { store.save(previous) }
        }
        let item = try await movie("Fixture One", in: s.model)
        let file = try #require(item.files.first)
        let key = DownloadKey(kind: .movie, id: item.id)
        await engine.save(DownloadRequest(key: key, title: item.title, subtitle: ""),
                          assets: [Asset(remotePath: "/api/stream/\(file.id)", localBase: "video-1")], account: s.account)
        await engine.reattach()
        let mapped = await engine.runningTransfers().values.contains { $0.key == key && $0.account == s.account.storageKey }
        let done = await engine.libraries.library(for: s.account).entry(key)?.state == .done
        #expect(mapped || done)
        await engine.remove(key, account: s.account)
    }
    #endif

    #if os(iOS) && !targetEnvironment(simulator)
    /// The real app's engine (the delegate's background session, the app's
    /// defaults and Keychain) saves a device copy through AppModel to the end.
    @Test func appEngineSavesDeviceCopy() async throws {
        let platform = try #require(await AppPlatforms.current)
        let engine = try #require(await platform.downloadEngine)
        let s = try await signedIn()
        let store = AccountStore(defaults: .standard)
        let previous = store.last
        let tokens = TokenStores.platformDefault()
        let token = try #require(try s.tokens.token(for: s.account))
        store.save(s.account)
        try tokens.save(token, for: s.account)
        defer {
            store.remove(s.account)
            try? tokens.delete(for: s.account)
            if let previous { store.save(previous) }
        }
        s.model.attach(engine)
        let item = try await movie("Fixture Two", in: s.model)
        let key = DownloadKey(kind: .movie, id: item.id)
        await engine.remove(key, account: s.account)
        await s.model.saveVideo(itemId: item.id, quality: "480")
        let center = s.model.downloadCenter
        var seen: [String] = []
        let ok = await wait(240) {
            await center.refresh()
            let text = "\(center.state(for: key))"
            if seen.last != text { seen.append(text) }
            return center.state(for: key) == .done
        }
        let entry = await engine.libraries.library(for: s.account).entry(key)
        #expect(ok, "states: \(seen.suffix(15)) entry: \(String(describing: entry))")
        await engine.remove(key, account: s.account)
    }
    #endif

}
