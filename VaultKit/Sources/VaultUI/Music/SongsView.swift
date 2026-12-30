import SwiftUI
import VaultCore

/// The rows of a song list (Песни, Избранное): each with its cover and
/// menu, the playing one marked. Playing a song queues `songs` from it.
struct SongRows: View {
    var songs: [TrackDTO]
    var second: TrackRow<SongMenu>.Second
    var model: AppModel

    var body: some View {
        let nowId = model.audio.content == .music ? model.audio.currentTrack?.id : nil
        ForEach(Array(songs.enumerated()), id: \.element.id) { i, t in
            TrackRow(track: t, number: i + 1, variant: .songs(second), albumArtist: "", current: nowId == t.id,
                     playing: model.audio.isPlaying, menu: SongMenuContext(model: model),
                     onPlay: { model.perform(.playAudio(AudioRequest(.tracks(songs, startIndex: i)))) }) {
                SongMenu(song: t, model: model)
            }
        }
    }
}

/// «Песни» (web Songs.tsx): every song in one list with covers, more on
/// scroll. Playing a song queues the loaded list from it.
struct SongsView: View {
    @Bindable var model: AppModel
    @State private var list = PagedList<TrackDTO>()

    var body: some View {
        PagedPage(title: L10n.sectionSongs, list: list, model: model, rows: true, load: { await load(quiet: $0) }) {
            PagedContent(list: list, errorTitle: L10n.songsLoadFailed,
                         empty: ("music.note", L10n.songsEmpty, L10n.songsEmptyHint),
                         retry: { Task { await load() } }, loadMore: { Task { await list.loadMore(model: model, Self.fetch) } }) {
                SongRows(songs: list.items, second: .artist, model: model)
            }
        }
    }

    private static let fetch: PagedList<TrackDTO>.Fetch = { api, offset in
        let page = try await api.songs(limit: 100, offset: offset)
        return (page.items, page.total)
    }

    private func load(quiet: Bool = false) async {
        await list.load(model: model, quiet: quiet, fallback: L10n.songsLoadFailed, Self.fetch)
    }
}
