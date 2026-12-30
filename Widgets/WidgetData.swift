import CryptoKit
import Foundation
import ImageIO
import UIKit
import VaultCore
import WidgetKit

/// A title with its pictures' bytes.
struct WidgetItemView: Identifiable {
    var item: WidgetItem
    var poster: Data?
    var wide: Data?
    var id: String { item.id }
}

/// What a widget draws at one moment.
struct Entry: TimelineEntry {
    enum State { case items([WidgetItemView]), empty, signedOut, unreachable }
    var date: Date
    var state: State
    var text: WidgetText
}

/// The server as a widget asks it, with the last answer kept for when it is out of reach.
struct WidgetSource {
    let session: WidgetSession
    private let api: APIClient
    private let resolver: AddressResolver
    private let dir: URL

    /// nil: nobody is signed in (what earlier profiles left on disk goes).
    /// Throws while the Keychain is closed (before the first unlock): nobody is signed out then.
    static func current() throws -> WidgetSource? {
        guard let store = KeychainWidgetSessionStore.shared() else { return nil }
        guard let session = try store.load() else {
            try? FileManager.default.removeItem(at: root)
            return nil
        }
        return WidgetSource(session)
    }

    private static var root: URL { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appending(path: "widgets") }

    /// One for every request of the process: its connections are used again, and it holds nothing of a profile
    /// (no cookies, credentials or cache; the token is set per request).
    private static let urlSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        // a widget has seconds, not minutes
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 12
        return URLSession(configuration: config)
    }()

    private init(_ session: WidgetSession) {
        self.session = session
        resolver = AddressResolver(addresses: session.account.addresses, serverId: session.account.serverId, probe: AddressResolver.healthProbe())
        api = APIClient(resolver: resolver, token: session.token, session: Self.urlSession)
        APIClient.language = session.language
        let mine = Self.name(session.account.storageKey)
        dir = Self.root.appending(path: mine)
        // another profile's titles and pictures never stay
        for other in (try? FileManager.default.contentsOfDirectory(atPath: Self.root.path)) ?? [] where other != mine {
            try? FileManager.default.removeItem(at: Self.root.appending(path: other))
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    private static func name(_ s: String) -> String { SHA256.hash(data: Data(s.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined() }

    enum Answer { case items([WidgetItem]), signedOut, unreachable }

    /// `ask`'s titles; the last ones when the server does not answer.
    func items(_ key: String, _ ask: (APIClient) async throws -> [WidgetItem]) async -> Answer {
        // the last answer is kept per interface language: its titles are in it
        let file = dir.appending(path: Self.name(key + "|" + session.language) + ".json")
        await resolver.refresh()
        do {
            let items = try await ask(api)
            try? JSONEncoder().encode(items).write(to: file, options: .atomic)
            return .items(items)
        } catch {
            if case .unauthorized? = error as? APIError {
                try? FileManager.default.removeItem(at: dir)
                return .signedOut
            }
            if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode([WidgetItem].self, from: data) { return .items(saved) }
            return .unreachable
        }
    }

    func channels() async throws -> ChannelList {
        await resolver.refresh()
        return try await api.channels()
    }

    enum Shape { case poster, wide }

    /// The pictures of the titles on screen, side by side, small enough for a widget's memory.
    func pictures(_ items: [WidgetItem], _ shape: Shape, width: Int) async -> [WidgetItemView] {
        await withTaskGroup(of: (Int, Data?).self) { group in
            for (i, item) in items.enumerated() {
                let refs = shape == .poster ? [item.poster, item.wide] : [item.wide, item.poster]
                group.addTask {
                    for ref in refs where !ref.isEmpty { if let d = await picture(ref, width: width) { return (i, d) } }
                    return (i, nil)
                }
            }
            var out = items.map { WidgetItemView(item: $0) }
            for await (i, data) in group { if shape == .poster { out[i].poster = data } else { out[i].wide = data } }
            return out
        }
    }

    private func picture(_ ref: String, width: Int) async -> Data? {
        let file = dir.appending(path: Self.name("\(ref) \(width)") + ".jpg")
        if let saved = try? Data(contentsOf: file) { return saved }
        guard let url = imageURL(server: await resolver.active(), ref: ref, width: width),
              let (raw, _) = try? await api.data(from: url),
              let source = CGImageSourceCreateWithData(raw as CFData, nil),
              let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                                                        kCGImageSourceThumbnailMaxPixelSize: width * 3 / 2] as CFDictionary),
              let data = UIImage(cgImage: small).jpegData(compressionQuality: 0.8) else { return nil }
        prune()
        try? data.write(to: file, options: .atomic)
        return data
    }

    /// The oldest pictures go past 80 of them.
    private func prune() {
        let files = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.creationDateKey])) ?? []).filter { $0.pathExtension == "jpg" }
        guard files.count > 80 else { return }
        func made(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast }
        for old in files.sorted(by: { made($0) < made($1) }).prefix(20) { try? FileManager.default.removeItem(at: old) }
    }
}

/// How many titles a size holds, and their pictures.
struct Plan {
    var count: Int
    var shape: WidgetSource.Shape
    var width: Int

    static func shelf(_ f: WidgetFamily) -> Plan {
        switch f {
        case .systemSmall: Plan(count: 1, shape: .wide, width: 640)
        case .systemMedium: Plan(count: 4, shape: .poster, width: 320)
        case .systemLarge: Plan(count: 6, shape: .poster, width: 320)
        case .systemExtraLarge: Plan(count: 10, shape: .poster, width: 320)
        default: Plan(count: 1, shape: .poster, width: 160)
        }
    }

    static func rows(_ f: WidgetFamily) -> Plan {
        switch f {
        case .systemSmall: Plan(count: 1, shape: .wide, width: 640)
        case .systemMedium: Plan(count: 2, shape: .wide, width: 240)
        case .systemLarge: Plan(count: 5, shape: .wide, width: 240)
        case .systemExtraLarge: Plan(count: 10, shape: .wide, width: 240)
        default: Plan(count: 1, shape: .wide, width: 160)
        }
    }
}

extension WidgetFamily {
    var isAccessory: Bool { self == .accessoryInline || self == .accessoryCircular || self == .accessoryRectangular }
}

/// The four widgets' one way from the server to an entry.
func makeEntry(_ key: String, plan: Plan, family: WidgetFamily, _ ask: (APIClient, WidgetSession) async throws -> [WidgetItem]) async -> Entry {
    let found: WidgetSource?
    do { found = try WidgetSource.current() } catch { return Entry(date: .now, state: .unreachable, text: WidgetText(nil)) }
    guard let source = found else { return Entry(date: .now, state: .signedOut, text: WidgetText(nil)) }
    let text = WidgetText(source.session.language)
    switch await source.items(key, { try await ask($0, source.session) }) {
    case .signedOut: return Entry(date: .now, state: .signedOut, text: text)
    case .unreachable: return Entry(date: .now, state: .unreachable, text: text)
    case .items(let all):
        let items = Array(all.prefix(plan.count))
        guard !items.isEmpty else { return Entry(date: .now, state: .empty, text: text) }
        let views = family.isAccessory ? items.map { WidgetItemView(item: $0) } : await source.pictures(items, plan.shape, width: plan.width)
        return Entry(date: .now, state: .items(views), text: text)
    }
}
