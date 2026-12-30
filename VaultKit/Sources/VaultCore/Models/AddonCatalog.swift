import Foundation

/// A way of an addon: what a button of the app stands for. The addon's id
/// and the way's own id are passed back to the server as they came.
public struct WayEntry: Sendable, Hashable, Identifiable {
    public var addon: String
    public var way: AddonWay

    public var id: String { addon + "/" + way.id }

    public init(addon: String, way: AddonWay) {
        self.addon = addon
        self.way = way
    }
}

/// What the profile's addons offer the app: every addon that spoke the
/// protocol, in the order of their ids (the web's order).
public struct AddonCatalog: Sendable, Hashable {
    public var apps: [AddonApp]

    public static let empty = AddonCatalog(apps: [])

    public init(apps: [AddonApp]) {
        self.apps = apps.sorted { $0.id < $1.id }
    }

    public var isEmpty: Bool { apps.isEmpty }

    /// The ways for a title of `kind`, in the library or not, for the
    /// whole title or one of its episodes, of one role (nil: both), in the
    /// order they are shown: addon by addon, each addon's own order.
    public func ways(kind: String, inLibrary: Bool, episode: Bool = false, role: AddonWay.Role? = nil) -> [WayEntry] {
        apps.flatMap { app in
            app.info.ways
                .filter { $0.applies(kind: kind, inLibrary: inLibrary, episode: episode) && (role == nil || $0.role == role) }
                .map { WayEntry(addon: app.id, way: $0) }
        }
    }

    /// An addon's search and the words that head its results.
    public struct Search: Sendable, Hashable, Identifiable {
        public var addon: String
        public var label: String
        public var id: String { addon }

        public init(addon: String, label: String) {
            self.addon = addon
            self.label = label
        }
    }

    /// The addons that search, in the same order.
    public var searches: [Search] {
        apps.compactMap { app in app.info.search.map { Search(addon: app.id, label: $0.label) } }
    }

    /// The entry of a way by its ids.
    public func entry(addon: String, way: String) -> WayEntry? {
        apps.first { $0.id == addon }?.info.ways.first { $0.id == way }.map { WayEntry(addon: addon, way: $0) }
    }
}
