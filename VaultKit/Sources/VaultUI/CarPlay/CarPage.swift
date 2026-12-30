import Foundation
import VaultCore

// The car's screens as values: `CarCatalog` builds them from `AppModel`, the
// CarPlay renderer (CarPlayController) turns them into templates.

/// A screen of the car.
public enum CarDestination: Hashable, Sendable {
    case home, library, books
    case playlists, artists, albums, songs, genres, favorites, downloads
    /// «Недавно добавленные» in full (music, audiobooks).
    case recentAlbums, recentBooks
    case savedBooks, allBooks
    case album(Int64), artist(Int64), playlist(Int64), book(Int64)
}

/// What a tap does.
public enum CarAction: Sendable, Equatable {
    case open(CarDestination)
    case play(AudioRequest)
    case shuffle(ShuffleSource)
    /// Goes on with what is in the player.
    case resume
    case chapter(bookId: Int64, startMs: Int64)
    /// The search with its keyboard (the car locks it while driving when it must).
    case search
}

/// A row's picture: a saved cover (`key`), else the server's image (`ref`), else the symbol, else none.
public struct CarArt: Hashable, Sendable {
    public var key: String?
    public var ref: String?
    public var symbol: String?

    public init(key: String? = nil, ref: String? = nil, symbol: String? = nil) {
        self.key = key
        self.ref = ref
        self.symbol = symbol
    }
}

public struct CarRow: Identifiable, Sendable, Equatable {
    public var id: String
    public var title: String
    public var subtitle: String?
    public var art: CarArt
    /// 0…1: listened so far.
    public var progress: Double?
    /// The song this row is (the playing one is marked).
    public var trackId: Int64?
    /// The audiobook this row is or belongs to.
    public var bookId: Int64?
    public var action: CarAction

    public init(id: String, title: String, subtitle: String? = nil, art: CarArt = CarArt(), progress: Double? = nil,
                trackId: Int64? = nil, bookId: Int64? = nil, action: CarAction) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.art = art
        self.progress = progress
        self.trackId = trackId
        self.bookId = bookId
        self.action = action
    }
}

public struct CarSection: Sendable, Equatable {
    /// Plain rows, or one line of covers (Apple Music's and Podcasts' shelves).
    public enum Style: Sendable, Equatable { case rows, shelf }

    public var title: String?
    public var style: Style
    public var rows: [CarRow]
    /// A shelf's full list, opened by its title.
    public var more: CarDestination?

    public init(title: String? = nil, style: Style = .rows, rows: [CarRow], more: CarDestination? = nil) {
        self.title = title
        self.style = style
        self.rows = rows
        self.more = more
    }
}

public struct CarPage: Sendable, Equatable {
    public var title: String
    public var sections: [CarSection]
    /// What an empty page says.
    public var message: String?

    public init(title: String, sections: [CarSection] = [], message: String? = nil) {
        self.title = title
        self.sections = sections
        self.message = message
    }

    public var rows: [CarRow] { sections.flatMap(\.rows) }
}
