import SwiftUI
import VaultCore

/// A playlist (web Playlist.tsx): the cover, «Плейлист», the name, «12
/// песен, 46 мин», «Слушать» / «Перемешать» and the songs. «Ещё» in the
/// toolbar edits it: «Изменить» (reorder by dragging, swipe to remove),
/// «Переименовать», «Удалить плейлист».
struct PlaylistView: View {
    var playlistId: Int64
    @Bindable var model: AppModel
    @State private var loader = PageLoader<PlaylistDetail>()
    @State private var editing = false
    @State private var renaming = false
    @State private var newName = ""
    @State private var deleting = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        PageStateView(loader: loader, errorTitle: L10n.playlistOpenFailed, systemImage: "music.note.list", retry: reload) { detail in
            content(detail)
        }
        .task(id: playlistId) { await load() }
        .reloadOnLibraryChange(model) { await load(quiet: true) }
        .onChange(of: model.playlistsVersion) { Task { await load(quiet: true) } }
        .inlineTitle()
        .toolbar {
            if let d = loader.value, model.api != nil {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button(L10n.editPlaylist, systemImage: "arrow.up.arrow.down") { editing = true }
                            .disabled(d.tracks.isEmpty)
                        Button(L10n.renamePlaylist, systemImage: "pencil") {
                            newName = d.playlist.name
                            renaming = true
                        }
                        Divider()
                        Button(L10n.deletePlaylist, systemImage: "trash", role: .destructive) { deleting = true }
                    } label: {
                        Label(L10n.more, systemImage: "ellipsis")
                    }
                    .disabled(model.serverUnavailable)
                    .barItem()
                }
            }
        }
        .sheet(isPresented: $editing) {
            if let d = loader.value, let api = model.api {
                PlaylistEditSheet(detail: d, api: api, onError: { model.consume($0) }) {
                    editing = false
                    Task { await load(quiet: true) }
                    model.playlistsVersion += 1
                }
            }
        }
        .alert(L10n.renamePlaylist, isPresented: $renaming) {
            TextField(L10n.playlistName, text: $newName)
            Button(L10n.cancel, role: .cancel) {}
            Button(L10n.save) { rename() }
        }
        .confirmationDialog(L10n.deletePlaylist, isPresented: $deleting, titleVisibility: .visible) {
            Button(L10n.delete, role: .destructive) { delete() }
            Button(L10n.cancel, role: .cancel) {}
        } message: {
            Text(L10n.deletePlaylistAsk)
        }
    }

    private func rename() {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            model.audio.showError(L10n.enterPlaylistName)
            return
        }
        edit(fallback: L10n.editPlaylistFailed) { try await $0.editPlaylist(id: $1, name: name) }
    }

    private func delete() {
        edit(fallback: L10n.deletePlaylistFailed, close: true) { try await $0.deletePlaylist(id: $1) }
    }

    private func edit(fallback: String, close: Bool = false, _ call: @escaping @Sendable (APIClient, Int64) async throws -> Void) {
        guard let api = model.api else { return }
        let id = playlistId
        Task {
            do {
                try await call(api, id)
                model.playlistsVersion += 1
                if close { dismiss() } else { await load(quiet: true) }
            } catch {
                if !model.consume(error) { model.audio.showError(AppModel.message(for: error, fallback: fallback)) }
            }
        }
    }

    private func content(_ d: PlaylistDetail) -> some View {
        let tracks = d.tracks
        let nowId = model.audio.content == .music ? model.audio.currentTrack?.id : nil
        let ms = d.playlist.durationMs > 0 ? d.playlist.durationMs : tracks.reduce(0) { $0 + $1.durationMs }
        return ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Spacing.s6) {
                MusicHeader(ref: d.playlist.cover, systemImage: "music.note.list") { alignment in
                    PageTitleBlock(eyebrow: L10n.kindPlaylist, title: d.playlist.name,
                                   lines: [AlbumText.footer(count: tracks.count, durationMs: ms)], alignment: alignment)
                    ListenShuffleButtons(disabled: tracks.isEmpty, onListen: { play(tracks, at: 0, shuffle: false) },
                                         onShuffle: { play(tracks, at: Int.random(in: 0..<max(tracks.count, 1)), shuffle: true) })
                }
                if tracks.isEmpty {
                    Text(L10n.playlistEmpty)
                        .font(Tokens.Typography.body)
                        .foregroundStyle(Tokens.Colors.label2)
                        .frame(maxWidth: .infinity)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(Self.rows(tracks), id: \.id) { row in
                            let i = row.index, t = row.track
                            TrackRow(track: t, number: i + 1, variant: .songs(.artist), albumArtist: "", current: nowId == t.id,
                                     playing: model.audio.isPlaying, menu: SongMenuContext(model: model), onPlay: { play(tracks, at: i, shuffle: false) }) {
                                SongMenu(song: t, model: model)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: Tokens.Control.readableWidth, alignment: .leading)
            .padding(.horizontal, Tokens.Spacing.gutter)
            .padding(.vertical, Tokens.Spacing.s4)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
    }

    private func play(_ tracks: [TrackDTO], at i: Int, shuffle: Bool) {
        guard !tracks.isEmpty else { return }
        model.perform(.playAudio(AudioRequest(.tracks(tracks, startIndex: i), shuffle: shuffle)))
    }

    private func reload() { Task { await load() } }

    private func load(quiet: Bool = false) async {
        let id = playlistId
        await loader.load(model: model, quiet: quiet, notFound: L10n.playlistNotFound, fallback: L10n.playlistOpenFailed) { try await $0.playlist(id: id) }
    }
}

extension PlaylistView {
    /// The rows with an identity that survives an edit: the song and which
    /// of its occurrences in the playlist this is (a position would make
    /// every row below a removed song another song's row).
    static func rows(_ tracks: [TrackDTO]) -> [(id: String, index: Int, track: TrackDTO)] {
        let ids = occurrenceIds(tracks.map(\.id))
        return tracks.enumerated().map { i, t in (ids[i], i, t) }
    }

    /// «song-occurrence» for every song of a list that may hold one twice (the queue's rows too).
    static func occurrenceIds(_ songs: [Int64]) -> [String] {
        var seen: [Int64: Int] = [:]
        return songs.map { id in
            let n = seen[id, default: 0]
            seen[id] = n + 1
            return "\(id)-\(n)"
        }
    }
}

/// «Изменить»: the playlist's songs in an editable list. A drag reorders
/// (`order`), a swipe or the minus removes (`remove`); each change goes to
/// the server at once, and a refusal reloads what the server has.
struct PlaylistEditSheet: View {
    @State var detail: PlaylistDetail
    var api: APIClient
    var onError: (Error) -> Bool
    var onDone: () -> Void
    @State private var error: String?
    /// The changes go out one after another, in the order they were made.
    @State private var last: Task<Void, Never>?

    var body: some View {
        // every change is sent at once: ✕ and ✓ both just close
        SheetChrome(title: detail.playlist.name, onCancel: onDone, confirmTitle: L10n.done, onConfirm: onDone) {
            List {
                if let error {
                    Text(error)
                        .font(Tokens.Typography.caption)
                        .foregroundStyle(Tokens.Colors.red)
                }
                ForEach(PlaylistView.rows(detail.tracks), id: \.id) { row in
                    let i = row.index, t = row.track
                    ListRow(title: t.title, subtitle: t.artist) {
                        Thumbnail(ref: t.cover, systemImage: "music.note")
                    } accessory: { EmptyView() }
                    .accessibilityAction(named: L10n.moveUp) { if i > 0 { move(IndexSet(integer: i), to: i - 1) } }
                    .accessibilityAction(named: L10n.moveDown) { if i + 1 < detail.tracks.count { move(IndexSet(integer: i), to: i + 2) } }
                    .accessibilityAction(named: L10n.removeFromPlaylist) { remove(IndexSet(integer: i)) }
                }
                .onMove(perform: move)
                .onDelete(perform: remove)
            }
            #if os(iOS)
            .environment(\.editMode, .constant(.active))
            #endif
        }
    }

    private func move(_ from: IndexSet, to: Int) {
        let order = detail.move(fromOffsets: from, toOffset: to)
        send { try await $0.editPlaylist(id: $1, order: order) }
    }

    private func remove(_ rows: IndexSet) {
        // one at a time: positions shift after each
        for i in rows.sorted(by: >) {
            let pos = detail.positions[i]
            detail.remove(at: i)
            send { try await $0.editPlaylist(id: $1, remove: [pos]) }
        }
    }

    private func send(_ call: @escaping @Sendable (APIClient, Int64) async throws -> Void) {
        let id = detail.playlist.id
        let api = api
        let previous = last
        last = Task {
            await previous?.value
            do {
                try await call(api, id)
                error = nil
            } catch {
                guard !onError(error) else { return }
                self.error = AppModel.message(for: error, fallback: L10n.editPlaylistFailed)
                if let fresh = try? await api.playlist(id: id) { detail = fresh }
            }
        }
    }
}
