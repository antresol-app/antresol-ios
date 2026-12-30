import SwiftUI
import VaultCore

/// The queue's rows (web QueueList.tsx).
enum QueueText {
    /// A queued song and where it sits in the queue.
    struct Entry: Identifiable {
        var index: Int
        var track: TrackDTO
        /// The song and its occurrence in the whole queue: a removed or moved song leaves the other songs' rows theirs.
        var id: String
    }

    /// The songs at `places` of the queue that are known.
    private static func entries(_ p: AudioPlayer, _ places: some Sequence<Int>) -> [Entry] {
        let ids = PlaylistView.occurrenceIds(p.queue.items.map(\.trackId))
        return places.compactMap { i in
            p.tracks[p.queue.items[i].trackId].map { Entry(index: i, track: $0, id: ids[i]) }
        }
    }

    /// The songs after the current one («Далее»).
    static func upcoming(_ p: AudioPlayer) -> [Entry] {
        guard p.content == .music, p.queue.index + 1 < p.queue.items.count else { return [] }
        return entries(p, p.queue.index + 1..<p.queue.items.count)
    }

    /// The songs before the current one («История»), latest first.
    static func history(_ p: AudioPlayer) -> [Entry] {
        guard p.content == .music, p.queue.index > 0 else { return [] }
        return entries(p, (0..<p.queue.index).reversed())
    }

    /// The album, when the song that plays and every one after it share it.
    static func album(now: TrackDTO?, upcoming: [Entry]) -> String? {
        guard let name = now?.album, !name.isEmpty, upcoming.allSatisfy({ $0.track.album == name }) else { return nil }
        return name
    }

    /// A List move inside «Далее» (offsets in `upcoming`) as a queue move.
    static func queueMove(source: Int, destination: Int, base: Int) -> (from: Int, to: Int) {
        (base + source, base + (destination > source ? destination - 1 : destination))
    }
}

/// «Очередь» in «Сейчас играет», as in Apple Music: shuffle and repeat on
/// top, the song that plays (iPad and Mac), «Дальше играет» with its album,
/// rows that reorder by dragging (the handle shows where) and
/// leave with a swipe, then «История». VoiceOver has «Выше», «Ниже» and
/// «Убрать» on every row.
struct QueueView: View {
    @Bindable var model: AppModel
    /// The phone shows the current song above already.
    var hideNow: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let audio = model.audio
        let upcoming = QueueText.upcoming(audio)
        let history = QueueText.history(audio)
        let base = audio.queue.index + 1
        VStack(spacing: 0) {
        modes(audio).padding(.top, Tokens.Spacing.s1)
        List {
            if !hideNow, let now = audio.currentTrack {
                Section {
                    QueueRow(track: now, model: model).queueRowStyle()
                } header: {
                    heading(L10n.nowPlaying)
                }
            }
            Section {
                if upcoming.isEmpty {
                    Text(L10n.queueEmpty)
                        .font(Tokens.Typography.body)
                        .foregroundStyle(Tokens.Colors.onMedia2)
                        .padding(.vertical, Tokens.Spacing.s2)
                        .queueRowStyle()
                } else {
                    ForEach(Array(upcoming.enumerated()), id: \.element.id) { j, entry in
                        QueueRow(track: entry.track, model: model, onTap: { Task { await audio.jump(to: entry.index) } }) {
                            Image(systemName: "line.3.horizontal")
                                .font(Tokens.Typography.pageSubtitle)
                                .foregroundStyle(Tokens.Colors.vibrantFaint)
                                .blendMode(.plusLighter)
                                .frame(width: Tokens.Control.dragHandle, height: Tokens.Control.minHit)
                                .accessibilityHidden(true)
                        }
                        .queueRowStyle()
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) { Task { await audio.remove(at: entry.index) } } label: {
                                Label(L10n.remove, systemImage: "trash")
                            }
                        }
                        .accessibilityAction(named: L10n.moveUp) {
                            if j > 0 { audio.move(from: entry.index, to: entry.index - 1) }
                        }
                        .accessibilityAction(named: L10n.moveDown) {
                            if j < upcoming.count - 1 { audio.move(from: entry.index, to: entry.index + 1) }
                        }
                        .accessibilityAction(named: L10n.remove) { Task { await audio.remove(at: entry.index) } }
                    }
                    .onMove { from, to in
                        guard let s = from.first else { return }
                        let m = QueueText.queueMove(source: s, destination: to, base: base)
                        Motion.run(.default, reduce: reduceMotion) { audio.move(from: m.from, to: m.to) }
                    }
                }
            } header: {
                nextHeader(audio, upcoming: upcoming)
            }
            if !history.isEmpty {
                Section {
                    ForEach(history) { entry in
                        QueueRow(track: entry.track, model: model, onTap: { Task { await audio.jump(to: entry.index) } }) { EmptyView() }
                            .opacity(Tokens.Opacity.disabled)
                            .queueRowStyle()
                    }
                } header: {
                    heading(L10n.history)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .bottomFade()
        .pullDownToClose()
        .scrollIndicators(.hidden)
        // the list's own air above its first heading is more than Apple Music's
        .padding(.top, -Tokens.Spacing.s2)
        }
        .environment(\.colorScheme, .dark)
    }

    /// Shuffle and repeat across the column; «Очистить очередь» is in the
    /// song's «Ещё».
    private func modes(_ audio: AudioPlayer) -> some View {
        HStack(spacing: Tokens.Control.modeGap) {
            PlayerModeCapsule(systemImage: "shuffle", label: L10n.shuffle, on: audio.queue.isShuffled) {
                audio.setShuffle(!audio.queue.isShuffled)
            }
            PlayerModeCapsule(systemImage: audio.queue.repeatMode == .one ? "repeat.1" : "repeat",
                              label: L10n.repeatLabel(audio.queue.repeatMode), on: audio.queue.repeatMode != .off) {
                audio.cycleRepeat()
            }
        }
    }

    /// «Дальше играет» with the album it comes from.
    private func nextHeader(_ audio: AudioPlayer, upcoming: [QueueText.Entry]) -> some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s0_5) {
            heading(L10n.continuePlaying)
            if let album = QueueText.album(now: audio.currentTrack, upcoming: upcoming) {
                Text(L10n.fromAlbum(album))
                    .font(Tokens.Typography.caption)
                    .foregroundStyle(Tokens.Colors.vibrant)
                    .blendMode(.plusLighter)
                    .textCase(nil)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, Tokens.Spacing.s2 + Tokens.Spacing.s0_5)
        .textCase(nil)
        // level with the rows under it
        .listRowInsets(EdgeInsets())
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(Tokens.Typography.subsection)
            .foregroundStyle(Tokens.Colors.onMedia)
            .textCase(nil)
            .accessibilityAddTraits(.isHeader)
            .listRowInsets(EdgeInsets())
    }
}

private extension View {
    /// A queue row on the player's backdrop: no list background or separators.
    func queueRowStyle() -> some View {
        listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: Tokens.Spacing.s0_5, leading: 0, bottom: Tokens.Spacing.s0_5, trailing: 0))
    }
}

/// A song in the queue: cover, title, artist, then the row's tools. With
/// the app, a long press / right click opens the song's menu.
struct QueueRow<Tools: View>: View {
    var track: TrackDTO
    var model: AppModel?
    /// Plays this song now (nil for the one that plays).
    var onTap: (() -> Void)?
    @ViewBuilder var tools: () -> Tools

    /// The context menu's items (none without the app).
    var menuItems: [SongMenuAction] {
        model.map { SongMenuAction.actions(for: $0.shown(track), save: SongSaveState.of(trackId: track.id, center: $0.downloadCenter)) } ?? []
    }

    var body: some View {
        if let model {
            row.contextMenu { SongMenuItems(song: track, model: model) }
        } else {
            row
        }
    }

    private var row: some View {
        ListRow(title: track.title, subtitle: track.artist, compact: true, tone: .media, dense: true,
                accessibilityLabel: L10n.queuePlayAria(track.title, track.artist), action: onTap) {
            Thumbnail(ref: track.cover, size: Tokens.Control.queueCover)
        } accessory: {
            tools()
        }
    }
}

extension QueueRow where Tools == EmptyView {
    init(track: TrackDTO, model: AppModel? = nil) {
        self.init(track: track, model: model, onTap: nil) { EmptyView() }
    }
}
