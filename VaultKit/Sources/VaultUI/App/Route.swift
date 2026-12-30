import SwiftUI
import VaultCore

/// The tabs of MainView, in ⌘1…⌘5 order, plus «Поиск». Films and series
/// share «Кино и сериалы» (the web's «Фильмы» and «Сериалы» sections, with a
/// Фильмы / Сериалы switch); «ТВ» (live channels) comes after it, as on the web.
public enum MainTab: String, Hashable, CaseIterable, Sendable {
    case home, video, tv, music, books, search

    public var title: String {
        switch self {
        case .home: L10n.tabHome
        case .video: L10n.tabVideo
        case .tv: L10n.tabTV
        case .music: L10n.tabMusic
        case .books: L10n.tabBooks
        case .search: L10n.tabSearch
        }
    }

    public var systemImage: String {
        switch self {
        case .home: "house"
        case .video: "film"
        // the web's tab icon (antennaRadiowaves): an antenna with its waves
        case .tv: "antenna.radiowaves.left.and.right"
        case .music: "music.note"
        case .books: "book"
        case .search: "magnifyingglass"
        }
    }

    /// ⌘1…⌘5.
    public static let numbered: [MainTab] = [.home, .video, .tv, .music, .books]
}

/// A screen pushed on a tab's NavigationStack.
public enum Route: Hashable, Sendable {
    case item(Int64)
    /// A movie or series by its TMDB id, in the library or not (`GET /api/title/…`).
    case title(kind: String, tmdbId: Int64)
    case browse(kind: String)
    case album(Int64)
    case artist(Int64)
    case playlist(Int64)
    case albums
    case artists
    case songs
    case playlists
    /// «Избранное»: the starred songs.
    case favorites
    case book(Int64)
    case audiobook(Int64)
    case comicSeries(Int64)
    case books(kind: String)
    /// A genre's films and series (a category tile of «Поиск»).
    case genre(String)
    case downloads
    /// «Мои запросы»: what a kid profile asked a parent for.
    case myRequests
    /// «Поиск» on iPhone: pushed from the top bar's magnifier (the tab bar
    /// holds five: «Главная», «Кино», «ТВ», «Музыка», «Книги»).
    case search

    /// The library's item an addon's card opens, by the page it names
    /// (`libraryKind`); without one, the video page.
    public static func of(libraryItem id: Int64, kind: String?) -> Route {
        switch kind {
        case "book": .book(id)
        case "audiobook": .audiobook(id)
        case "album": .album(id)
        default: .item(id)
        }
    }

    /// Where a card leads (web Card.tsx itemHref).
    public static func of(_ card: Card) -> Route {
        switch card.kind {
        case "album": .album(card.id)
        case "artist": .artist(card.id)
        case "playlist": .playlist(card.id)
        case "book": .book(card.id)
        case "audiobook": .audiobook(card.id)
        case "comic": .comicSeries(card.id)
        case "comic_volume": .comicSeries(card.seriesId ?? card.id)
        // a title off the library (an addon's «Продолжить», the Family's online places) opens by its TMDB id
        default: card.isOnline ? .title(kind: card.titleKind, tmdbId: card.tmdbId) : .item(card.id)
        }
    }
}

/// The view for a route.
struct RouteView: View {
    var route: Route
    @Bindable var model: AppModel

    var body: some View {
        page
            #if os(iOS)
            // a pushed page keeps the large title it had: the tab roots are inline now
            // (they draw their own, TabTitle), and «automatic» would inherit that; a
            // page that wants the small one still says so itself (inner wins)
            .navigationBarTitleDisplayMode(.large)
            #endif
            .zoomDestination(route)
    }

    @ViewBuilder private var page: some View {
        switch route {
        case .item(let id):
            ItemDetailView(itemId: id, model: model)
        case .title(let kind, let tmdbId):
            ItemDetailView(title: kind, tmdbId: tmdbId, model: model)
        case .browse(let kind):
            BrowseGridView(kind: kind, model: model)
        case .album(let id):
            AlbumView(albumId: id, model: model)
        case .artist(let id):
            ArtistView(artistId: id, model: model)
        case .playlist(let id):
            PlaylistView(playlistId: id, model: model)
        case .albums:
            AlbumsView(model: model)
        case .artists:
            ArtistsView(model: model)
        case .songs:
            SongsView(model: model)
        case .playlists:
            PlaylistsView(model: model)
        case .favorites:
            FavoritesView(model: model)
        case .audiobook(let id):
            BookDetailView(bookId: id, page: "audiobook", model: model)
        case .book(let id):
            BookDetailView(bookId: id, model: model)
        case .comicSeries(let id):
            BookDetailView(bookId: id, page: "comic", model: model)
        case .books(let kind):
            BooksListView(kind: kind, model: model)
        case .genre(let name):
            GenreView(genre: name, model: model)
        case .downloads:
            DownloadsView(model: model)
        case .myRequests:
            MyRequestsView(model: model)
        case .search:
            PushedSearch(model: model)
        }
    }
}

/// «Поиск» pushed on a tab's stack (iPhone), as the TV app's Search: the
/// large title, the field under it, the category tiles; the field is not
/// focused until tapped (the keyboard covered the tiles).
struct PushedSearch: View {
    @Bindable var model: AppModel

    var body: some View {
        SearchView(model: model, search: model.search)
            #if os(iOS)
            .searchable(text: $model.search.query, placement: .navigationBarDrawer(displayMode: .always), prompt: model.search.scope.prompt)
            #else
            .searchable(text: $model.search.query, placement: .automatic, prompt: model.search.scope.prompt)
            #endif
            .searchTextAsTyped()
            .searchScopes($model.search.scope) {
                ForEach(SearchScope.allCases) { Text($0.title).tag($0) }
            }
            .onSubmit(of: .search) { model.search.submitted() }
            .navigationTitle(L10n.tabSearch)
    }
}
