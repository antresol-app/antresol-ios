import SwiftUI
import VaultCore

/// A programme picked in the guide (its details sheet).
struct PickedProgram: Identifiable, Equatable {
    var channel: Channel
    var program: ChannelProgram
    var id: String { "\(channel.id)/\(program.id)" }
}

/// What an empty «ТВ» says: a kid cannot add channels, nor films for them.
enum TVHomeText {
    static func emptyMessage(isKid: Bool) -> String { isKid ? L10n.tvEmptyKid : L10n.tvEmptyHint }
}

/// «ТВ» (Apple TV's Live, TiviMate): «Каналы | Телегид» and the filters
/// «Избранное · Все каналы · <категории>» on top (the web's first level: the
/// server's AI topics, sources, playlists' groups; one row that scrolls); then
/// the list in the server's order (favourites first when the profile wants
/// them so) — a row per channel with its number, its logo (or initials), what
/// is on with its progress, the programme's still when it has one — or the guide grid. A row
/// opens the channel live; a swipe or the context menu stars it; the last
/// channel is tinted.
struct TVHomeView: View {
    @Bindable var model: AppModel
    @State private var tv = TVModel()
    @State private var picked: PickedProgram?
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var compact: Bool { sizeClass == .compact }
    /// As `ChannelNumber`'s column: the rows' separators start past it.
    @ScaledMetric(relativeTo: .body) private var numberColumn = Tokens.Control.channelNumberWidth

    var body: some View {
        Group {
            if let channels = tv.channels, !channels.isEmpty {
                switch tv.view {
                case .channels: list
                case .guide: guide
                }
            } else if tv.channels != nil {
                // the plain title: with no channels there is no list or guide to choose
                EmptyTabPage(tab: L10n.tabTV, systemImage: "play.tv", title: L10n.tvEmpty,
                             message: TVHomeText.emptyMessage(isKid: model.me?.isKid ?? false)) { await load(quiet: true) }
            } else if let error = tv.error {
                EmptyStateView(title: L10n.tvLoadFailed, message: error, systemImage: "icloud.slash") {
                    Task { await load() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                LoadingView()
            }
        }
        .background(Tokens.Colors.bg)
        // the bar has no background of its own on any tab (MainView): none to paint over the large
        // «ТВ» (an empty band where the title belongs), none to draw a hairline under the buttons
        .navigationTitle(L10n.tabTV)
        .task {
            #if DEBUG
            if model.demo?.route == "tv-guide" { tv.view = .guide }
            #endif
            // «ТВ» opened: the server refreshes the external sources marked «при открытии»
            if let api = model.api { Task { try? await api.channelsOpened() } }
            // now while the tab shows, then when a programme on air ends (cancelled when the tab goes)
            await load(quiet: tv.channels != nil)
            while !Task.isCancelled {
                try? await Task.sleep(for: tv.refreshDelay())
                guard !Task.isCancelled else { return }
                await load(quiet: true)
            }
        }
        .reloadOnLibraryChange(model) { await load(quiet: true) }
        // back from the player: the last channel and the stars it changed
        .onChange(of: model.live == nil) { _, closed in if closed { Task { await load(quiet: true) } } }
        .onChange(of: model.lastTunedChannel) { _, id in if let id { tv.tunedIn(id) } }
        // «Избранные каналы первыми» may have flipped in «Просмотр»
        .onChange(of: model.settingsOpen) { _, open in if !open { Task { await load(quiet: true) } } }
        .sheet(item: $picked) { p in
            ProgramDetailSheet(channel: p.channel, program: p.program,
                               favorite: tv.isFavorite(p.channel.id),
                               onWatch: { picked = nil; watch(p.channel) },
                               onFavorite: { on in favorite(p.channel.id, on) },
                               onClose: { picked = nil })
        }
        .alert(L10n.tvFavoriteFailed, isPresented: Binding(get: { tv.favoriteError != nil }, set: { if !$0 { tv.favoriteError = nil } })) {
        } message: {
            Text(tv.favoriteError ?? "")
        }
    }

    // MARK: header

    /// «ТВ ⌄»: «Каналы» or «Телегид» from the title (no segmented control).
    private var title: some View {
        TabTitleMenu(title: L10n.tabTV, options: TVView.allCases, selection: $tv.view) { $0.title }
    }

    /// One row of filters: «Избранное · Все каналы · <категории>».
    private var filters: some View {
        FilterChips(label: L10n.tvFilters, options: tv.filters, selected: tv.filter, title: tv.title) { tv.filter = $0 }
            .padding(.bottom, Tokens.Spacing.s2)
    }

    // MARK: «Каналы»

    private var list: some View {
        List {
            // «ТВ ⌄» scrolls away with the page; the filters are the list's pinned header,
            // under the bar's buttons on the page's own background while the channels scroll
            title
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Tokens.Colors.bg)
            Section {
                if tv.shown.isEmpty {
                    EmptyStateView(systemImage: "star", title: L10n.tvNoFavorites, message: L10n.tvNoFavoritesHint, fill: false)
                        .frame(maxWidth: .infinity)
                        .padding(.top, Tokens.Spacing.s8)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Tokens.Colors.bg)
                }
                ForEach(tv.shown) { channel in
                    row(channel)
                        .id(channel.id)
                }
            } header: {
                filters
                    .listRowInsets(EdgeInsets())
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Tokens.Colors.bg)
                    .textCase(nil)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .contentMargins(.bottom, Tokens.Spacing.s10, for: .scrollContent)
        .refreshable { await load(quiet: true) }
    }

    private func row(_ channel: Channel) -> some View {
        let isLast = channel.id == tv.lastChannel
        return Button { watch(channel) } label: {
            // the progress bars move between the refreshes: each row has its clock, the list has none
            NowClock(every: 15) { now in
                ChannelListRow(channel: channel, now: now, isLast: isLast, wide: !compact)
            }
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: Tokens.Spacing.s2, leading: Tokens.Spacing.gutter - Tokens.Spacing.s2,
                                  bottom: Tokens.Spacing.s2, trailing: Tokens.Spacing.gutter))
        .listRowBackground(isLast ? Tokens.Colors.fill4 : Tokens.Colors.bg)
        .listRowSeparatorTint(Tokens.Colors.separator)
        .alignmentGuide(.listRowSeparatorLeading) { d in d[.leading] + numberColumn + Tokens.Spacing.s3 }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            favoriteButton(channel)
                .tint(Tokens.Colors.orange)
        }
        .contextMenu {
            Button { watch(channel) } label: { Label(L10n.tvWatchChannel, systemImage: "play.fill") }
            favoriteButton(channel)
        }
    }

    private func favoriteButton(_ channel: Channel) -> some View {
        Button { favorite(channel.id, !channel.favorite) } label: {
            Label(channel.favorite ? L10n.tvRemoveFavorite : L10n.tvAddFavorite,
                  systemImage: channel.favorite ? "star.slash" : "star")
        }
    }


    // MARK: «Телегид»

    private var guide: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s3) {
            title
            filters
            GuideGrid(guide: tv.guide, filter: tv.filter, exclusive: tv.exclusive, lastChannel: tv.lastChannel, compact: compact,
                      onPick: { picked = $0 },
                      onWatch: { watch($0) },
                      onFavorite: { id, on in favorite(id, on) },
                      api: model.api, channels: tv.channels ?? [])
                // past this the grid stops being a grid; the list beside it takes every size
                .dynamicTypeSize(...Tokens.Control.guideTypeLimit)
        }
    }

    // MARK: actions

    private func watch(_ picked: Channel) {
        // a guide row has no stream: the list's channel has (an external one plays it)
        let channel = tv.channels?.first { $0.id == picked.id } ?? picked
        let list = tv.shown.contains { $0.id == channel.id } ? tv.shown : (tv.channels ?? [channel])
        let filter = tv.shown.contains { $0.id == channel.id } ? tv.filter : .all
        tv.tunedIn(channel.id)
        model.perform(.watchChannel(channel, among: list, filter: filter))
    }

    private func favorite(_ id: Int64, _ on: Bool) {
        guard let api = model.api else { return }
        Task { await tv.setFavorite(id, on, api: api) }
    }

    private func load(quiet: Bool = false) async {
        guard let api = model.api else { return }
        await tv.load(api: api, quiet: quiet, onError: { model.consume($0) }, onOnline: { model.noteOnline() })
    }
}
