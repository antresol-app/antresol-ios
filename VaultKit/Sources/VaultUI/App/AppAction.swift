import Foundation
import VaultCore

/// Everything a screen can ask the app to do. `AppModel.perform` routes it.
public enum AppAction: Sendable, Equatable {
    case playVideo(itemId: Int64, fileId: Int64?, fromStart: Bool)
    case playAudio(AudioRequest)
    case read(bookId: Int64)
    /// «ТВ»: a channel live; `among` are the channels channel up / down
    /// walks (the list it was opened from), `filter` keeps it that list.
    case watchChannel(Channel, among: [Channel], filter: ChannelFilter = .all)
    case save(DownloadRequest)
    case cancelSave(DownloadKey)
    case removeDownload(DownloadKey)
}

/// What to play in the audio player.
public struct AudioRequest: Sendable, Hashable {
    public enum Content: Sendable, Hashable {
        /// Songs (an album, a playlist, search results), from `startIndex`.
        case tracks([TrackDTO], startIndex: Int)
        /// An audiobook from `fromMs` (nil: where it was left).
        case audiobook(bookId: Int64, fromMs: Int64?)
    }

    public var content: Content
    /// Music: start in a random order (the first track stays first).
    public var shuffle: Bool

    public init(_ content: Content, shuffle: Bool = false) {
        self.content = content
        self.shuffle = shuffle
    }
}

extension DownloadRequest {
    /// «На это устройство» on a movie or an episode page (quality «Авто»
    /// unless the quality sheet picks one).
    public static func video(_ item: ItemDetail, quality: String = "auto", audio: [AudioPick]? = nil) -> DownloadRequest {
        DownloadRequest(key: DownloadKey(kind: item.kind == "episode" ? .episode : .movie, id: item.id), title: item.title,
                        subtitle: item.subtitle, poster: item.poster.isEmpty ? nil : item.poster, quality: quality, audio: audio)
    }

    public static func album(_ album: AlbumDetail) -> DownloadRequest {
        DownloadRequest(key: DownloadKey(kind: .album, id: album.card.id), title: album.card.title, subtitle: album.artist.name,
                        poster: album.card.poster.isEmpty ? nil : album.card.poster)
    }

    /// «Сохранить на устройство» in a song's menu: the song alone (`track:<id>`).
    public static func track(_ song: TrackDTO) -> DownloadRequest {
        DownloadRequest(key: DownloadKey(kind: .track, id: song.id), title: song.title, subtitle: song.artist, poster: song.cover)
    }

    /// A book, an audiobook or a comic series (by the book's kind).
    public static func book(_ book: BookDetail) -> DownloadRequest {
        let kind: DownloadKey.Kind = switch book.kind {
        case "audiobook": .audiobook
        case "comic", "comic_volume": .comic
        default: .book
        }
        return DownloadRequest(key: DownloadKey(kind: kind, id: book.card.id), title: book.card.title,
                               subtitle: book.authors.joined(separator: ", "), poster: book.card.poster.isEmpty ? nil : book.card.poster)
    }
}
