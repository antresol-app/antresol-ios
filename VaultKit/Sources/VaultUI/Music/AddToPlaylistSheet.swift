import SwiftUI
import VaultCore

/// «Добавить в плейлист» (web AddToPlaylistSheet.tsx): the profile's
/// playlists, where a tap appends the songs, and «Новый плейлист…», which
/// creates one with them. The answers are the toast's words («Добавлено в
/// «Дорога»») or nil with `error` set.
@MainActor @Observable
final class AddToPlaylistModel {
    let api: APIClient
    let trackIds: [Int64]
    private(set) var playlists: [PlaylistDTO] = []
    private(set) var loaded = false
    private(set) var loadError: String?
    private(set) var busy = false
    /// The last add or create failure (or «Введите название плейлиста»).
    var error: String?
    /// The app's reaction to an error (a lost session); true = handled.
    @ObservationIgnored var onError: (Error) -> Bool = { _ in false }

    init(api: APIClient, trackIds: [Int64]) {
        self.api = api
        self.trackIds = trackIds
    }

    func load() async {
        do {
            playlists = try await api.playlists()
            loaded = true
            loadError = nil
        } catch {
            guard !onError(error), !(error is CancellationError) else { return }
            loadError = AppModel.message(for: error, fallback: L10n.playlistsLoadFailed)
        }
    }

    /// A tap on a playlist: `PATCH {append}`.
    func add(to playlist: PlaylistDTO) async -> String? {
        guard !busy else { return nil }
        busy = true
        error = nil
        defer { busy = false }
        do {
            try await api.appendToPlaylist(id: playlist.id, trackIds: trackIds)
            return L10n.addedTo(playlist.name)
        } catch {
            if !onError(error) { self.error = AppModel.message(for: error, fallback: L10n.addSongFailed) }
            return nil
        }
    }

    /// «Создать»: a new playlist with the songs (the name trimmed, never blank).
    func create(name: String) async -> String? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            error = L10n.enterPlaylistName
            return nil
        }
        guard !busy else { return nil }
        busy = true
        error = nil
        defer { busy = false }
        do {
            let created = try await api.createPlaylist(name: name, trackIds: trackIds)
            return trackIds.isEmpty ? L10n.newPlaylist + ": " + (created?.name ?? name) : L10n.addedTo(created?.name ?? name)
        } catch {
            if !onError(error) { self.error = AppModel.message(for: error, fallback: L10n.createPlaylistFailed) }
            return nil
        }
    }
}

/// The sheet: the list, or the name field after «Новый плейлист…». Done
/// closes it and shows the toast under the player.
struct AddToPlaylistSheet: View {
    var model: AppModel
    @State private var sheet: AddToPlaylistModel
    @State private var creating = false
    @State private var name = ""
    @FocusState private var nameFocused: Bool

    /// The web's TextField maxLength.
    static let nameLimit = 200

    /// The ask this sheet answers (a newer one may have replaced it).
    private let askId: UUID

    init(model: AppModel, api: APIClient, ask: PlaylistAsk) {
        self.model = model
        askId = ask.id
        _sheet = State(initialValue: AddToPlaylistModel(api: api, trackIds: ask.trackIds))
        _creating = State(initialValue: ask.create)
    }

    @State private var query = ""
    @State private var added = 0

    var body: some View {
        SheetChrome(title: creating ? L10n.newPlaylist : L10n.addToPlaylist,
                    onCancel: { close() },
                    confirmTitle: creating ? L10n.create : nil, confirmBusy: sheet.busy,
                    confirmDisabled: name.trimmingCharacters(in: .whitespaces).isEmpty, onConfirm: { create() }) {
            Group {
                if creating { nameForm } else { list }
            }
        }
        .environment(\.apiClient, sheet.api)
        .sensoryFeedback(.success, trigger: added)
        .task {
            sheet.onError = { [model] in model.consume($0) }
            await sheet.load()
        }
    }

    private var filtered: [PlaylistDTO] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? sheet.playlists : sheet.playlists.filter { $0.name.localizedStandardContains(q) }
    }

    private var list: some View {
        List {
            if let error = sheet.error {
                Text(error).font(Tokens.Typography.caption).foregroundStyle(Tokens.Colors.red)
            }
            Section {
                Button {
                    sheet.error = nil
                    creating = true
                } label: {
                    HStack(spacing: Tokens.Spacing.s3) {
                        Image(systemName: "plus")
                            .font(Tokens.Typography.rowSymbol)
                            .foregroundStyle(Tokens.Colors.accent)
                            .frame(width: Self.art, height: Self.art)
                            .background(Tokens.Colors.fill3, in: RoundedRectangle(cornerRadius: Tokens.Radius.thumb, style: .continuous))
                            .accessibilityHidden(true)
                        Text(L10n.newPlaylistMenu)
                            .font(Tokens.Typography.body)
                            .foregroundStyle(Tokens.Colors.accent)
                    }
                }
            }
            Section {
                ForEach(filtered) { p in
                    Button { add(to: p) } label: {
                        HStack(spacing: Tokens.Spacing.s3) {
                            Thumbnail(ref: p.cover, systemImage: "music.note.list", size: Self.art)
                            VStack(alignment: .leading, spacing: Tokens.Spacing.s1) {
                                Text(p.name).font(Tokens.Typography.body).foregroundStyle(Tokens.Colors.label)
                                Text(L10n.songsCount(p.trackCount)).font(Tokens.Typography.meta).foregroundStyle(Tokens.Colors.label2)
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .disabled(sheet.busy)
                }
                if !sheet.loaded {
                    HStack { Spacer(); if sheet.loadError == nil { ProgressView() } else { Text(sheet.loadError ?? "").foregroundStyle(Tokens.Colors.label2) }; Spacer() }
                        .listRowBackground(Color.clear)
                }
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic))
        #else
        .searchable(text: $query)
        #endif
        .scrollContentBackground(.hidden)
    }

    private static var art: CGFloat { Tokens.Control.pickerCover }

    private var nameForm: some View {
        Form {
            Section {
                TextField(L10n.playlistName, text: $name)
                    .autocorrectionDisabled()
                    .focused($nameFocused)
                    .onSubmit { create() }
                    .onChange(of: name) { _, n in
                        if n.count > Self.nameLimit { name = String(n.prefix(Self.nameLimit)) }
                    }
                    .onAppear { nameFocused = true }
            }
            if let error = sheet.error {
                Section { Text(error).font(Tokens.Typography.caption).foregroundStyle(Tokens.Colors.red) }
            }
        }
        .scrollContentBackground(.hidden)
    }

    private func add(to p: PlaylistDTO) {
        Task {
            if let toast = await sheet.add(to: p) { done(toast) }
        }
    }

    private func create() {
        Task {
            if let toast = await sheet.create(name: name) { done(toast) }
        }
    }

    private func done(_ toast: String) {
        added += 1
        model.audio.showNotice(toast)
        // an open «Плейлисты» or playlist page shows the new song
        model.playlistsVersion += 1
        close()
    }

    private func close() {
        model.endPlaylistAsk(askId)
    }
}

/// Who presents «Добавить в плейлист» on iPhone: a sheet only shows from the
/// top of the stack, so «Сейчас играет» presents it while open, else
/// MainView. iPad and Mac present covers inside MainView's window.
enum PlaylistSheetHost: Equatable {
    case main, nowPlaying

    static func current(nowPlayingOpen: Bool) -> PlaylistSheetHost {
        #if os(iOS)
        if nowPlayingOpen { return .nowPlaying }
        #endif
        return .main
    }
}

extension View {
    /// Presents `model.playlistAsk` when `host` is the one on top.
    func addToPlaylistSheet(model: AppModel, host: PlaylistSheetHost) -> some View {
        sheet(item: Binding(
            get: {
                PlaylistSheetHost.current(nowPlayingOpen: model.nowPlayingOpen) == host
                    ? model.playlistAsk : nil
            },
            set: { if $0 == nil { model.playlistAsk = nil } })
        ) { ask in
            if let api = model.api {
                AddToPlaylistSheet(model: model, api: api, ask: ask)
                    .halfSheet()
            }
        }
    }
}
