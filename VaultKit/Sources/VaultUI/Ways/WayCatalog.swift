import Foundation
import Observation
import VaultCore

/// What the profile's addons offer this app, for the length of a sign-in:
/// asked once (`ensure`), forgotten when the profile or the server changes
/// and on pull-to-refresh of Главная (`refresh`). Without addons, for a
/// kid's profile, offline, or on a server that does not speak the protocol
/// it is empty, and nothing in the app shows.
@MainActor @Observable
public final class WayCatalog {
    public private(set) var catalog = AddonCatalog.empty
    /// Bumped whenever `catalog` was replaced.
    public private(set) var version = 0

    /// The client the catalog was asked for.
    @ObservationIgnored private var client: APIClient?
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Asks for the catalog (tests swap in a fake).
    @ObservationIgnored var discover: @Sendable (APIClient) async -> [AddonApp]? = { await $0.discoverAddons() }

    public init() {}

    /// Loads the catalog when it is not loaded for this client yet (or is
    /// being); waits for the load that is under way. `enabled` false (a kid,
    /// no server) empties it.
    public func ensure(api: APIClient?, enabled: Bool) async {
        guard let api, enabled else {
            reset()
            return
        }
        if client !== api { reset() }
        if loaded { return }
        if let task {
            await task.value
            return
        }
        client = api
        let discover = discover
        let work = Task { [weak self] in
            let found = await discover(api)
            guard let self, !Task.isCancelled, self.client === api else { return }
            // the server did not answer: nothing is known, so the next screen asks again
            if let found {
                self.catalog = AddonCatalog(apps: found)
                self.version += 1
                self.loaded = true
            }
            self.task = nil
        }
        task = work
        await work.value
    }

    /// Asks again (pull-to-refresh, a way that is gone).
    public func refresh(api: APIClient?, enabled: Bool) async {
        invalidate()
        await ensure(api: api, enabled: enabled)
    }

    /// Forgets what was loaded; the next `ensure` asks again.
    public func invalidate() {
        task?.cancel()
        task = nil
        loaded = false
    }

    /// Forgets everything (another profile or server, or signed out).
    public func reset() {
        invalidate()
        client = nil
        if !catalog.isEmpty {
            catalog = .empty
            version += 1
        }
    }

    /// Ways for a title: see `AddonCatalog.ways`.
    func ways(kind: String, inLibrary: Bool, episode: Bool = false, role: AddonWay.Role? = nil) -> [WayEntry] {
        catalog.ways(kind: kind, inLibrary: inLibrary, episode: episode, role: role)
    }

    /// The addons that search, with the words of their results' heading.
    var searches: [AddonCatalog.Search] { catalog.searches }
}
