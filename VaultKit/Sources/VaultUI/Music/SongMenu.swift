import os
import SwiftUI
import VaultCore

/// Where a song menu leaves out a «Перейти к …» item (the page it is on).
enum SongMenuHide: Sendable {
    case none, artist, album
}

/// Where a song stands on this device, for its menu's save item.
enum SongSaveState: Equatable, Sendable {
    /// Not saved: «Сохранить на устройство». (Not `.none`, which an
    /// optional `SongSaveState?` would read as nil.)
    case notSaved
    /// Being saved on its own: «Отменить сохранение».
    case saving
    /// Saved on its own: «Удалить с устройства».
    case saved
    /// Not saved on its own, but on a saved album: no item (the album's
    /// page removes it).
    case inSavedAlbum

    /// The song's state in `center`: its own entry (`track:<id>`) first; an
    /// interrupted or failed save counts as not saved (saving again restarts it).
    static func of(trackId: Int64, center: DownloadCenter) -> SongSaveState {
        switch center.phase(for: DownloadKey(kind: .track, id: trackId)) {
        case .preparing, .downloading: return .saving
        case .done: return .saved
        case .none, .interrupted, .failed: break
        }
        return center.savedAlbumSongs.contains(trackId) ? .inSavedAlbum : .notSaved
    }

    /// The menu item it gives (none in a saved album).
    var action: SongMenuAction? {
        switch self {
        case .notSaved: .save
        case .saving: .cancelSave
        case .saved: .removeSaved
        case .inSavedAlbum: nil
        }
    }
}

/// An item of the song's «Ещё» menu (web SongMenu.tsx), in its order. The
/// web's «Скачать песню» is the app's «Сохранить на устройство» (a
/// `track:<id>` download).
enum SongMenuAction: Hashable, Sendable {
    case playNext
    case append
    /// «Добавить в плейлист…»: the sheet with the profile's playlists.
    case addToPlaylist
    /// «В избранное» / «Убрать из избранного»; the value is the star now.
    case star(Bool)
    /// «Сохранить на устройство», «Отменить сохранение», «Удалить с устройства».
    case save, cancelSave, removeSaved
    case artist
    case album

    /// The items for `song`. `save` is the song's `SongSaveState.of(trackId:center:)`
    /// (the menu has no download state of its own); nil leaves the save item out.
    static func actions(for song: TrackDTO, hide: SongMenuHide = .none, save: SongSaveState? = nil) -> [SongMenuAction] {
        var out: [SongMenuAction] = [.playNext, .append, .addToPlaylist, .star(song.starred)]
        if let item = save?.action { out.append(item) }
        if hide != .artist && song.artistId > 0 { out.append(.artist) }
        if hide != .album && song.albumId > 0 { out.append(.album) }
        return out
    }

    var title: String {
        switch self {
        case .playNext: L10n.playNext
        case .append: L10n.addToQueue
        case .addToPlaylist: L10n.addToPlaylistMenu
        case .star(let on): on ? L10n.removeFromFavorites : L10n.addToFavorites
        case .save: L10n.saveToDevice
        case .cancelSave: L10n.cancelSaving
        case .removeSaved: L10n.removeFromDevice
        case .artist: L10n.goToArtist
        case .album: L10n.goToAlbum
        }
    }

    var systemImage: String {
        switch self {
        case .playNext: "text.line.first.and.arrowtriangle.forward"
        case .append: "text.line.last.and.arrowtriangle.forward"
        case .addToPlaylist: "text.badge.plus"
        case .star(let on): on ? "heart.fill" : "heart"
        case .save: "arrow.down.circle"
        case .cancelSave: "xmark"
        case .removeSaved: "xmark.circle"
        case .artist: "music.microphone"
        case .album: "music.note.square.stack"
        }
    }

    /// The web's separators: queue and playlist, the star (and the device
    /// save), the links.
    var group: Int {
        switch self {
        case .playNext, .append, .addToPlaylist: 0
        case .star, .save, .cancelSave, .removeSaved: 1
        case .artist, .album: 2
        }
    }

    var isStar: Bool {
        if case .star = self { return true }
        return false
    }

    /// A write or a save: off while the server is unreachable.
    var needsServer: Bool { isStar || self == .addToPlaylist || self == .save }

    func disabled(offline: Bool) -> Bool { needsServer && offline }

    /// Runs the item. With nothing playing, «Воспроизвести следующим» and
    /// «В конец очереди» start the song. The star flips at once for every
    /// screen (`AppModel.shown`) and goes back when the server refuses; the
    /// failure's text is returned.
    @discardableResult
    func perform(song: TrackDTO, model: AppModel) async -> String? {
        let audio = model.audio
        switch self {
        case .playNext, .append:
            guard audio.content == .music else {
                model.perform(.playAudio(AudioRequest(.tracks([song], startIndex: 0))))
                return nil
            }
            if self == .playNext {
                await audio.playNext([song])
            } else {
                await audio.append([song])
            }
        case .addToPlaylist:
            model.playlistAsk = PlaylistAsk(trackIds: [song.id])
        case .star(let on):
            guard let api = model.api, !model.serverUnavailable else { return L10n.favoritesFailed }
            model.starWrites += 1
            model.starOverrides[song.id] = !on
            do {
                try await api.setStar(id: song.id, on: !on)
                model.noteOnline()
            } catch {
                model.starOverrides[song.id] = on
                if model.consume(error) { return nil }
                Logger(subsystem: AppIdentifiers.logSubsystem, category: "music").error("star: \(String(describing: error), privacy: .public)")
                // the server's own words when it answered, else the app's offline text
                return (error as? APIError)?.message ?? L10n.favoritesFailed
            }
        case .save:
            model.perform(.save(.track(song)))
        case .cancelSave:
            model.perform(.cancelSave(DownloadKey(kind: .track, id: song.id)))
        case .removeSaved:
            model.perform(.removeDownload(DownloadKey(kind: .track, id: song.id)))
        case .artist:
            model.openFromPlayer(.artist(song.artistId))
        case .album:
            model.openFromPlayer(.album(song.albumId))
        }
        return nil
    }
}

extension AppModel {
    /// Reads the song's star from the server (`tracks/{id}`); quiet when
    /// offline or on failure. A toggle made while it runs wins.
    func refreshStar(of id: Int64) async {
        let writes = starWrites
        guard let api, !serverUnavailable, let track = try? await api.track(id: id), starWrites == writes else { return }
        starOverrides[id] = track.starred
    }

    /// The song with the star it has now (a change made in this session wins
    /// over the list it came from).
    func shown(_ song: TrackDTO) -> TrackDTO {
        guard let on = starOverrides[song.id], on != song.starred else { return song }
        var s = song
        s.starred = on
        return s
    }
}

/// The items of a song's menu: the «Ещё» button's `Menu` and the rows'
/// `.contextMenu` (album, songs, search, queue, «Сейчас играет»). A failure
/// shows as the player's passing toast (web: SongMenu's toast).
struct SongMenuItems: View {
    var song: TrackDTO
    var hide: SongMenuHide = .none
    var model: AppModel

    var body: some View {
        let actions = SongMenuAction.actions(for: model.shown(song), hide: hide,
                                             save: SongSaveState.of(trackId: song.id, center: model.downloadCenter))
        ForEach(Array(actions.enumerated()), id: \.element) { i, action in
            if i > 0 && actions[i - 1].group != action.group { Divider() }
            Button {
                run(action)
            } label: {
                Label(action.title, systemImage: action.systemImage)
            }
            // `serverUnavailable`, not `isOffline`: a blocked profile (away
            // from home) plays saved songs with this menu too
            .disabled(action.disabled(offline: model.serverUnavailable))
        }
    }

    private func run(_ action: SongMenuAction) {
        let song = model.shown(song)
        let model = model
        Task {
            if let message = await action.perform(song: song, model: model) {
                model.audio.showError(message)
            }
        }
    }
}

/// What a row's context menu needs: the app and the item it leaves out.
struct SongMenuContext {
    var model: AppModel
    var hide: SongMenuHide = .none
}

/// The «Ещё» button of a song row.
struct SongMenu: View {
    var song: TrackDTO
    var hide: SongMenuHide = .none
    var model: AppModel

    var body: some View {
        Menu {
            SongMenuItems(song: song, hide: hide, model: model)
        } label: {
            SongMenuLabel()
        }
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .fixedSize()
    }
}
