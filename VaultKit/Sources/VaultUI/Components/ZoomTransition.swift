import SwiftUI
import VaultCore

/// The Apple TV app's card zoom: a tapped poster grows into its page and
/// the page shrinks back into the tile on «‹» or an interactive swipe
/// (iOS `.navigationTransition(.zoom)`). One per tab stack: the tiles mark
/// themselves as sources (`zoomSource`), a tap notes which tile opened the
/// route (the same title can sit on two shelves of a page), and the pushed
/// page zooms from that tile (`zoomDestination`). Elsewhere (macOS, a route
/// no tile opened) the push stays the plain one.
@MainActor
final class ZoomTransition {
    /// A tile: the route it opens on a shelf or grid of a tab, and the card it shows (`Card.shelfKey`): one title from
    /// two addons is two tiles of one route on one shelf, and each is its own source.
    struct SourceID: Hashable {
        var route: Route
        var context: String
        var tile: String = ""
    }

    let namespace: Namespace.ID
    let tab: MainTab
    private var opened: [Route: (context: String, card: Card?)] = [:]

    init(namespace: Namespace.ID, tab: MainTab) {
        self.namespace = namespace
        self.tab = tab
    }

    /// Pages a tile zooms into: a title's, an album's, a book's.
    static func zooms(_ route: Route) -> Bool {
        switch route {
        case .item, .title, .album, .artist, .playlist, .book, .audiobook, .comicSeries: true
        default: false
        }
    }

    func source(_ route: Route, context: String, tile: String = "") -> SourceID {
        SourceID(route: route, context: tab.rawValue + "/" + context, tile: tile)
    }

    /// A tile in `context` was tapped and opens `route`; `card` is what it showed.
    func note(_ route: Route, context: String, card: Card? = nil) {
        opened[route] = (context, card)
    }

    /// The tile the pushed `route` zooms from, if a tile opened it.
    func openedSource(_ route: Route) -> SourceID? {
        guard Self.zooms(route), let note = opened[route] else { return nil }
        return source(route, context: note.context, tile: note.card?.shelfKey ?? "")
    }

    /// The card of the tile that opened `route`: what its page shows until the server answers.
    func openedCard(_ route: Route) -> Card? { opened[route]?.card }
}

extension EnvironmentValues {
    /// The tab stack's zoom (nil outside MainView's stacks: snapshots, the offline home).
    @Entry var zoomTransition: ZoomTransition? = nil
    /// The shelf or grid a tile sits on (its shelf's id), so one title on two shelves is two sources.
    @Entry var zoomContext = ""
}

extension View {
    /// A tile's artwork as the source of the zoom into `card`'s page.
    func zoomSource(_ card: Card) -> some View { modifier(ZoomSource(route: Route.of(card), tile: card.shelfKey)) }

    /// A pushed page that zooms out of the tile that opened it.
    func zoomDestination(_ route: Route) -> some View { modifier(ZoomDestination(route: route)) }
}

private struct ZoomSource: ViewModifier {
    var route: Route
    var tile: String
    @Environment(\.zoomTransition) private var zoom
    @Environment(\.zoomContext) private var context

    func body(content: Content) -> some View {
        #if os(iOS)
        if let zoom, ZoomTransition.zooms(route) {
            content.matchedTransitionSource(id: zoom.source(route, context: context, tile: tile), in: zoom.namespace)
        } else {
            content
        }
        #else
        content
        #endif
    }
}

private struct ZoomDestination: ViewModifier {
    var route: Route
    @Environment(\.zoomTransition) private var zoom

    func body(content: Content) -> some View {
        #if os(iOS)
        if let zoom, let source = zoom.openedSource(route) {
            content.navigationTransition(.zoom(sourceID: source, in: zoom.namespace))
        } else {
            content
        }
        #else
        content
        #endif
    }
}

/// A tile's tap: notes the tile for the zoom, then runs `onSelect`.
struct ZoomNote {
    var zoom: ZoomTransition?
    var context: String

    func callAsFunction(_ card: Card, _ onSelect: (Card) -> Void) {
        zoom?.note(Route.of(card), context: context, card: card)
        onSelect(card)
    }
}
