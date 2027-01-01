import SwiftUI
import VaultCore

/// Episode wording (web EpisodeList.tsx).
enum EpisodeText {
    /// «С1, Э4», or «Спецвыпуск 2» for season 0.
    static func code(_ e: Episode) -> String { L10n.episodeCode(season: e.seasonNo, episode: e.episodeNo) }

    /// «Сезон 2» / «Спецвыпуски».
    static func seasonLabel(_ s: Season) -> String { L10n.seasonLabel(s.number) }

    /// The episode's own title, or «Серия N» when it is only a number.
    static func title(_ e: Episode) -> String { title(e.title, number: e.episodeNo) }

    /// «Сезон 2» / «Спецвыпуски» of a season of the list; in an anime's released view what lies
    /// outside its own seasons says whose it is: «Сезон 2 в TMDB».
    static func seasonLabel(_ g: GuideSeason, released: Bool) -> String {
        released && g.kind == .tmdb && g.number > 0 ? L10n.seasonOnTMDB(g.number) : L10n.seasonLabel(g.number)
    }

    /// The «Вид» segments.
    static func viewLabel(_ view: GuideView) -> String {
        switch view {
        case .released: L10n.viewReleased
        case .tmdb: L10n.viewTMDB
        }
    }

    /// A guide row's title: the library episode's own, else the guide's name. «Серия N» for an
    /// episode with no name counts as the row does (the anime's own numbers in its season).
    static func title(_ g: GuideEpisode) -> String {
        if let numbering = g.numbering { return title(g.episode?.title ?? g.name, number: numbering.number) }
        return g.episode.map(title) ?? title(g.name, number: g.number)
    }

    static func title(_ name: String, number: Int) -> String {
        let t = name.trimmingCharacters(in: .whitespaces)
        if t.isEmpty || isNumberOnly(t) { return L10n.episodeNumber(number) }
        return t
    }

    /// "Episode 3" or the Russian «Серия 3» (any case).
    private static func isNumberOnly(_ t: String) -> Bool {
        let lower = t.lowercased()
        for word in ["episode", L10n.kindEpisode.lowercased()] where lower.hasPrefix(word) {
            let rest = lower.dropFirst(word.count).trimmingCharacters(in: .whitespaces)
            return !rest.isEmpty && rest.allSatisfy(\.isNumber)
        }
        return false
    }

    /// The tile's still: the episode's own picture (`thumb`: its still or a
    /// frame of its video), else its own art, never the series picture it
    /// borrowed.
    static func still(_ e: Episode, series: Card?) -> String? {
        if !e.thumb.isEmpty { return e.thumb }
        if !e.poster.isEmpty && e.poster != series?.poster { return e.poster }
        if !e.backdrop.isEmpty && e.backdrop != series?.backdrop { return e.backdrop }
        return nil
    }

    /// «В медиатеке» / «Нет в медиатеке»: nil when the list has no gaps (or the
    /// episode is still to air: its date says so).
    static func mark(_ entry: GuideEpisode, marks: Bool) -> String? {
        guard marks else { return nil }
        switch entry.state {
        case .inLibrary: return L10n.inLibrary
        case .missing: return L10n.notInLibrary
        case .upcoming: return nil
        }
    }

    /// «Выйдет 20 ноября» of an episode still to air.
    static func airs(_ entry: GuideEpisode) -> String? {
        guard entry.state == .upcoming, let date = EpisodeGuide.date(entry.airDate) else { return nil }
        return L10n.airs(date)
    }

    /// An episode's status words: when it airs, else its length (or the air
    /// date of one the library has no length for) and the library mark.
    static func status(_ entry: GuideEpisode, marks: Bool) -> String {
        if let airs = airs(entry) { return airs }
        var parts: [String] = []
        if let ms = entry.episode?.durationMs, !L10n.humanMinutes(Double(ms) / 60000).isEmpty {
            parts.append(L10n.humanMinutes(Double(ms) / 60000))
        } else if let date = EpisodeGuide.date(entry.airDate) {
            parts.append(Formatters.date(template: "dMMMy").string(from: date))
        }
        if let mark = mark(entry, marks: marks) { parts.append(mark) }
        return parts.joined(separator: " · ")
    }

    /// A tile's picture: the library episode's own, else the guide's still
    /// (what an episode the library lacks, or has not matched yet, has), else nothing.
    static func still(_ entry: GuideEpisode, series: Card?) -> String? {
        if let e = entry.episode, let own = still(e, series: series) { return own }
        return entry.still.isEmpty ? nil : entry.still
    }
}

/// «На это устройство» on the episode tiles of a series page.
struct EpisodeSave {
    /// The state with its progress: only a leaf of its own reads it (`EpisodeSaveStatus`).
    var state: (Episode) -> SaveState
    /// The state without progress (`DownloadCenter.phase(for:)`): what a view hosting a menu reads,
    /// so a download's tick does not rebuild the menu (it flickered open).
    var phase: (Episode) -> SaveState = { _ in .none }
    var applied: (Episode) -> QualityInfo? = { _ in nil }
    /// «Оставить» of a saved episode of a smart series (nil: not offered).
    var keep: (Episode) -> Bool? = { _ in nil }
    /// Saving needs the server (removing does not).
    var disabled = false
    var perform: (Episode, SaveText.Action) -> Void

    static func key(_ ep: Episode) -> DownloadKey { DownloadKey(kind: .episode, id: ep.id) }
}

/// The save state beside an episode card's time: nothing until a save starts, then its
/// ring, its tick or its warning. It reads the progress in its own body: the card and
/// its «…» are not rebuilt by a tick (a menu rebuilt every second flickered open).
private struct EpisodeSaveStatus: View {
    var save: EpisodeSave
    var episode: Episode

    var body: some View {
        let state = save.state(episode)
        if state != .none {
            SaveIcon(state: state)
                .scaleEffect(Tokens.Control.miniGlyphScale)
                .accessibilityHidden(false)
                .accessibilityLabel(SaveText.phase(state))
        }
    }
}

/// What an episode card's «…» does besides saving: open the episode's own page and mark it.
struct EpisodeMenuActions {
    /// «Перейти к серии»; nil: no row.
    var open: ((Episode) -> Void)?
    /// «Отметить просмотренной» / «непросмотренной»; nil: no row.
    var setWatched: ((Episode, Bool) -> Void)?
    /// Marks write to the server.
    var offline = false
}

/// The season's save button, reading the season's progress in its own body: the
/// page's bar around it is not rebuilt by a tick of the download.
private struct SeasonSaveReader: View {
    var save: SeasonSave
    var season: Season

    var body: some View {
        SeasonSaveBar(season: season, progress: save.progress(season), disabled: save.disabled, smart: save.smart,
                      rows: { save.rows() }, media: save.media,
                      download: { save.download(season) }, remove: { save.remove(season) },
                      cancelItem: save.cancelItem, cancelAll: save.cancelAll, setSmart: save.setSmart, audio: save.audio)
    }
}

/// The addons' ways on an episode card: which ways apply to the episode, and
/// what a tap on one does. A tap on a card of an episode the library lacks runs
/// the title's default way; the long-press menu lists the ways to watch (a pick
/// makes one the default) and «Озвучка и качество…».
struct EpisodeWays {
    var entries: (GuideEpisode) -> [WayEntry]
    var run: (WayEntry, GuideEpisode, _ choose: Bool) -> Void
    /// A run is under way somewhere (one at a time): every card waits.
    var locked = false
    /// The way picked for the title last (`WayEntry.id`): what a tap runs; nil: the first to watch.
    var remembered: String?
    /// A row of the long-press menu: the way becomes the title's default and runs at once.
    var pick: (WayEntry, GuideEpisode) -> Void = { _, _ in }
}

extension EpisodeWays {
    /// The ways to watch an aired episode the library lacks, in the addons' order
    /// (none for a library episode, which plays itself, or one still to air).
    static func watching(_ entry: GuideEpisode, in ways: EpisodeWays?) -> [WayEntry] {
        guard entry.state == .missing, let ways else { return [] }
        return ways.entries(entry).filter { $0.way.role == .watch }
    }

    /// The way a tap on an episode the library lacks runs: the title's default, else the first to watch.
    static func primary(_ entry: GuideEpisode, in ways: EpisodeWays?) -> WayEntry? {
        let all = watching(entry, in: ways)
        return all.first { $0.id == ways?.remembered } ?? all.first
    }
}

/// The title's downloads behind the ↓ in the bar: «Скачать сезон N», the saves
/// under way with their own cancel, «Следующие серии автоматически», «Отменить все загрузки».
struct SeasonSave {
    var progress: (Season) -> SeasonProgress
    /// Saving needs the server (cancelling and removing do not).
    var disabled = false
    /// «Следующие серии автоматически»: on or off; nil hides it (a season page).
    var smart: Bool?
    var download: (Season) -> Void
    var remove: (Season) -> Void
    var setSmart: (Bool) -> Void = { _ in }
    /// The title's saves under way (prepared, downloading, queued), read live.
    var rows: () -> [SeasonGroup.Row] = { [] }
    var media: OfflineMedia?
    var cancelItem: (SeasonGroup.Row) -> Void = { _ in }
    var cancelAll: () -> Void = {}
    /// The series' own choice of voice-overs (the ↓ list's «Озвучки»).
    var audio: TitleAudioModel?
}

/// The title's downloads, an icon in the page's navigation bar at the top right where the TV
/// app keeps its download (the system draws the glass): an arrow, a ring while the season
/// downloads, a green tick once it is saved. It is always there (the smart downloads' switch
/// lives behind it) and opens `TitleDownloadsPanel`: a popover on an iPad, a sheet on an
/// iPhone. A leaf composite for snapshots.
struct SeasonSaveBar: View {
    var season: Season
    var progress: SeasonProgress
    var disabled = false
    var smart: Bool?
    var rows: () -> [SeasonGroup.Row] = { [] }
    var media: OfflineMedia?
    var download: () -> Void = {}
    var remove: () -> Void = {}
    var cancelItem: (SeasonGroup.Row) -> Void = { _ in }
    var cancelAll: () -> Void = {}
    var setSmart: (Bool) -> Void = { _ in }
    var audio: TitleAudioModel?

    @State private var open = false

    /// The button's words in each state.
    static func title(_ season: Season, _ progress: SeasonProgress) -> String {
        switch progress.state {
        case .none, .partial: L10n.downloadSeason(season.number)
        case .active: L10n.savedOf(progress.done, progress.total)
        case .done: L10n.seasonOnDevice
        }
    }

    static func systemImage(_ progress: SeasonProgress) -> String {
        switch progress.state {
        case .none, .partial: "arrow.down.circle"
        case .active: "arrow.down"
        case .done: "checkmark.circle.fill"
        }
    }

    var body: some View {
        Button { open = true } label: {
            if progress.state == .active {
                SaveIcon(state: .downloading(progress.fraction))
            } else {
                Image(systemName: Self.systemImage(progress))
                    .foregroundStyle(progress.state == .done ? Tokens.Colors.green : Tokens.Colors.label)
                    .iconGlyph()
            }
        }
        .barItem()
        .accessibilityLabel(L10n.downloadsTitle)
        .accessibilityValue(progress.state == .none ? "" : L10n.savedOf(progress.done, progress.total))
        .accessibilityIdentifier("title-downloads")
        .help(Self.title(season, progress))
        .popover(isPresented: $open) {
            TitleDownloadsPanel(season: season, progress: progress, rows: rows, media: media, disabled: disabled, smart: smart,
                                download: { open = false; download() },
                                remove: { open = false; remove() },
                                cancel: cancelItem,
                                cancelAll: { open = false; cancelAll() },
                                setSmart: setSmart, audio: audio)
                .presentationCompactAdaptation(.sheet)
                // as tall as its rows (the panel measures them), not a mostly empty half
                .halfSheet()
        }
    }
}

/// Seasons and episodes of a series, as in the Apple TV app: the season as a
/// large heading, «Сезон 1 ⌃⌄» a menu when there are several, then the episodes
/// as a carousel of large cards (`EpisodeCarousel`: the still, «СЕРИЯ 3», the
/// title and its story, ▶ with the time left, «…» with the rest, saving among it).
/// The season's download is an icon at the top right of the page's navigation
/// bar and follows the season shown. A tap on a card plays the episode: the
/// library's copy, or the addon's way for one the library lacks. A long press
/// keeps the rest of the addons' ways. With the server's guide the list also
/// holds the aired episodes the library lacks (dimmer, «Нет в медиатеке») and
/// the ones still to air (dimmer, «Выйдет …»).
/// An anime TMDB lists as one long season also comes with its own seasons: a «Вид»
/// switch over the season menu groups the same episodes «Как в релизах» (the
/// default, remembered per title) or «Как в TMDB»; in its own seasons a card's
/// number counts inside the season, TMDB's small beside it.
struct EpisodeList: View {
    /// The guide's seasons, TMDB's.
    var seasons: [GuideSeason]
    /// An anime TMDB lists as one long season: its own seasons over the same episodes. With
    /// any of them in the list, «Вид» offers them («Как в релизах», the default) or TMDB's.
    var animeSeasons: [AnimeSeason] = []
    /// Where the title's chosen view is remembered (nil: not remembered).
    var viewMemory: EpisodeViewMemory?
    var initialSeason: Int?
    var nextId: Int64?
    var seriesArt: Card?
    var save: EpisodeSave?
    var seasonSave: SeasonSave?
    var ways: EpisodeWays?
    var menuActions = EpisodeMenuActions()
    var onPlay: (GuideEpisode) -> Void

    @State private var selected: GuideSeason.ID?
    /// The view the profile picked here; nil: the remembered one, else «Как в релизах».
    @State private var picked: GuideView?

    /// Each row says whether the library has it once some episode is missing.
    /// The library marks tell its episodes from the ones it lacks: with none of them in it there is nothing to tell.
    private var marks: Bool { EpisodeGuide.hasGaps(seasons) && seasons.contains { $0.episodes.contains { $0.episode != nil } } }

    /// What the list shows: the grouping of the view, and the season on screen in it.
    private struct Shown {
        /// The anime's seasons exist over this list: «Вид» is offered.
        var hasViews: Bool
        var view: GuideView
        var seasons: [GuideSeason]
        var current: GuideSeason?
    }

    private var shown: Shown {
        let released = EpisodeGuide.releasedSeasons(seasons, anime: animeSeasons)
        let view = released == nil ? GuideView.tmdb : (picked ?? viewMemory?.view ?? .released)
        let grouped = view == .released ? released ?? seasons : seasons
        let current = grouped.first { $0.id == selected }
            ?? EpisodeGuide.openingSeason(in: grouped, released: view == .released, initialSeason: initialSeason)
        return Shown(hasViews: released != nil, view: view, seasons: grouped, current: current)
    }

    /// «Вид»: the viewer stays on the episode they were at, in the other grouping.
    private func choose(_ view: GuideView, from shown: Shown) {
        let here = shown.current?.episodes.first?.id
        let released = EpisodeGuide.releasedSeasons(seasons, anime: animeSeasons)
        let next = view == .released ? released ?? seasons : seasons
        picked = view
        viewMemory?.remember(view)
        selected = EpisodeGuide.season(containing: here, in: next)?.id
    }

    var body: some View {
        let shown = self.shown
        if let current = shown.current {
            let released = shown.view == .released
            VStack(alignment: .leading, spacing: Tokens.Spacing.s3) {
                if shown.hasViews {
                    SegmentedControl(L10n.episodeView, options: GuideView.allCases, selected: shown.view, layout: .fit,
                                     title: EpisodeText.viewLabel) { choose($0, from: shown) }
                        .padding(.horizontal, Tokens.Spacing.gutter)
                        .accessibilityIdentifier("episode-view")
                }
                Group {
                    if shown.seasons.count > 1 {
                        SeasonMenu(seasons: shown.seasons, current: current.id,
                                   label: { EpisodeText.seasonLabel($0, released: released) }) { selected = $0 }
                    } else {
                        SectionHeader(EpisodeText.seasonLabel(current, released: released))
                    }
                }
                .padding(.horizontal, Tokens.Spacing.gutter)
                EpisodeCarousel(episodes: current.episodes, nextId: nextId, seriesArt: seriesArt, marks: marks, save: save,
                                ways: ways, actions: menuActions, onPlay: onPlay)
                    // each season (and «Вид») is a row of its own, with its own place
                    .id(current.id)
            }
            // the season's download, top right in the bar, for the season on screen
            .toolbar {
                if let seasonSave, let season = current.season {
                    ToolbarItem(placement: .primaryAction) { SeasonSaveReader(save: seasonSave, season: season) }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L10n.episodesAria)
        }
    }
}

/// «Сезон 2 ⌃⌄»: the season picker of a series with several, a large heading
/// (the TV app's) that opens a menu with the current season ticked.
struct SeasonMenu: View {
    var seasons: [GuideSeason]
    var current: GuideSeason.ID
    /// A season's words: «Сезон 2», «Сезон 2 в TMDB», «Спецвыпуски».
    var label: (GuideSeason) -> String
    var select: (GuideSeason.ID) -> Void

    private var currentLabel: String { seasons.first { $0.id == current }.map(label) ?? "" }

    var body: some View {
        Menu {
            Picker(L10n.kindSeason, selection: Binding(get: { current }, set: select)) {
                ForEach(seasons) { Text(label($0)).tag($0.id) }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: Tokens.Spacing.s1) {
                Text(currentLabel)
                    .font(Tokens.Typography.section)
                Image(systemName: "chevron.up.chevron.down")
                    .font(Tokens.Typography.sectionChevron)
                    .foregroundStyle(Tokens.Colors.label2)
            }
            .foregroundStyle(Tokens.Colors.label)
            .frame(minHeight: Tokens.Control.minHit)
            .contentShape(Rectangle())
        }
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        // the ticked season in white, not the accent (the TV app)
        .tint(Tokens.Colors.label)
        .accessibilityLabel(L10n.kindSeason)
        .accessibilityValue(currentLabel)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("season-menu")
    }
}

/// The episodes of a season: a row of large cards that scrolls sideways a card at a
/// time, the next one peeking (the TV app, on a phone and on an iPad alike). The cards
/// are `EpisodeCard`s; a card's still, words and footer are the play, its «…» the rest.
/// A phone's card is 62 % of the width; where the window is wider (iPad, the Mac) it is
/// the TV app's 21.8 %, with its gap (`Tokens.Card.episodeCardWidth`).
/// The row opens at the episode to watch next, once: a reload leaves it where it is.
struct EpisodeCarousel: View {
    var episodes: [GuideEpisode]
    var nextId: Int64?
    var seriesArt: Card?
    var marks = false
    var save: EpisodeSave?
    var ways: EpisodeWays?
    var actions = EpisodeMenuActions()
    var onPlay: (GuideEpisode) -> Void
    @State private var placed = false

    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var regular: Bool { sizeClass == .regular }
    #else
    private var regular: Bool { true }
    #endif

    /// The card the row opens at: the next episode's; nil leaves it at the first card (it is the
    /// next one, or the next one is in another season).
    static func opening(_ episodes: [GuideEpisode], nextId: Int64?) -> GuideEpisode.ID? {
        guard let nextId, let i = episodes.firstIndex(where: { $0.episode?.id == nextId }), i > 0 else { return nil }
        return episodes[i].id
    }

    var body: some View {
        ScrollViewReader { proxy in
            row.onAppear {
                guard !placed else { return }
                placed = true
                if let id = Self.opening(episodes, nextId: nextId) { proxy.scrollTo(id, anchor: .leading) }
            }
        }
    }

    /// Some episode of the row has a story: every card keeps its room, so they are of one height.
    private var stories: Bool { episodes.contains { $0.episode?.overview?.isEmpty == false } }

    private var row: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: Tokens.Card.episodeCardGap(regular: regular)) {
                ForEach(episodes) { entry in
                    EpisodeCarouselCard(entry: entry, isNext: nextId != nil && entry.episode?.id == nextId, seriesArt: seriesArt,
                                        marks: marks, save: save, ways: ways, actions: actions, onPlay: onPlay)
                        .environment(\.episodeStoryRoom, stories)
                        .containerRelativeFrame(.horizontal) { width, _ in
                            Tokens.Card.episodeCardWidth(in: width, regular: regular)
                        }
                        .id(entry.id)
                }
            }
            .scrollTargetLayout()
        }
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.viewAligned)
        .contentMargins(.horizontal, Tokens.Spacing.gutter, for: .scrollContent)
        .scrollClipDisabled()
    }
}

/// One card of the carousel, from the guide's entry (an `EpisodeCard`).
struct EpisodeCarouselCard: View {
    var entry: GuideEpisode
    var isNext: Bool
    var seriesArt: Card?
    var marks = false
    var save: EpisodeSave?
    var ways: EpisodeWays?
    var actions = EpisodeMenuActions()
    var onPlay: (GuideEpisode) -> Void

    private var episode: Episode? { entry.episode }

    /// What the card's tap does: the library's play, or the default way to watch (nil: nothing).
    private var primary: (() -> Void)? {
        if entry.playable { return { onPlay(entry) } }
        if let way = EpisodeWays.primary(entry, in: ways), let ways, !ways.locked { return { ways.run(way, entry, false) } }
        return nil
    }

    /// The footer's words: the time left of one under way, else its length, else
    /// what the row's status line says (when it airs, the library mark).
    static func footer(_ entry: GuideEpisode, marks: Bool) -> String {
        if let ep = entry.episode, let ms = ep.durationMs, ms > 0 {
            let p = ep.progress
            let minutes = Double(ms) / 60000 * (p > 0 && p < 1 && !ep.watched ? 1 - p : 1)
            let text = L10n.humanMinutes(max(minutes, 1))
            if !text.isEmpty { return text }
        }
        let status = EpisodeText.status(entry, marks: marks)
        return status.isEmpty ? L10n.watch : status
    }

    /// ▶ for one to play, ↻ for a watched one, none for one nothing can play yet.
    static func footerSymbol(_ entry: GuideEpisode, playable: Bool) -> String? {
        guard playable else { return nil }
        return entry.watched ? "arrow.counterclockwise" : "play.fill"
    }

    private var badges: [(String, BadgeStyle)] {
        var out: [(String, BadgeStyle)] = []
        if isNext { out.append((L10n.nextUp.uppercased(with: L10n.locale), .filled)) }
        if entry.isNew { out.append((L10n.newEpisode.uppercased(with: L10n.locale), .accent)) }
        return out
    }

    private var dim: Double {
        switch entry.state {
        case .inLibrary: 1
        case .missing: EpisodeWays.primary(entry, in: ways) == nil ? Tokens.Opacity.notInLibrary : 1
        case .upcoming: Tokens.Opacity.disabled
        }
    }

    private var title: String { EpisodeText.title(entry) }
    private var named: String? { title == L10n.episodeNumber(entry.shownNumber) ? nil : title }

    var body: some View {
        let progress = episode.map(\.progress).flatMap { $0 > 0 && $0 < 1 ? $0 : nil }
        EpisodeCard(still: EpisodeText.still(entry, series: seriesArt), number: entry.shownNumber,
                    caption: L10n.episodeNumber(entry.shownNumber).uppercased(with: L10n.locale),
                    captionNote: entry.tmdbNumber.map { "· \($0)" },
                    title: title, overview: episode?.overview, badges: badges,
                    progress: entry.watched ? nil : progress,
                    footer: Self.footer(entry, marks: marks),
                    footerSymbol: Self.footerSymbol(entry, playable: primary != nil),
                    watched: entry.watched, dim: dim,
                    accessibilityLabel: accessibility,
                    menuLabel: L10n.episodeActions,
                    identifier: entry.playable ? "episode-play" : "episode-card",
                    action: primary) {
            if entry.playable, let save, let ep = episode { EpisodeSaveStatus(save: save, episode: ep) }
        } menu: {
            menuItems
        }
        .contextMenu { wayItems }
    }

    /// «…»: saving, the episode's page, the mark, then the addons' ways. The save
    /// rows read the phase (no progress): a download's tick does not rebuild this menu.
    @ViewBuilder private var menuItems: some View {
        if entry.playable, let save, let ep = episode {
            let phase = save.phase(ep)
            Section {
                ForEach(SaveText.actions(phase, keep: save.keep(ep)), id: \.self) { action in
                    Button { save.perform(ep, action) } label: { Label(action.title, systemImage: action.systemImage) }
                        .disabled(save.disabled && action != .remove && action != .cancel)
                }
            } header: {
                if phase != .none { Text(SaveText.phaseLine(phase, applied: save.applied(ep))) }
            }
        }
        if let ep = episode, entry.state == .inLibrary {
            Section {
                if let open = actions.open {
                    Button { open(ep) } label: { Label(L10n.goToEpisode, systemImage: "info.circle") }
                }
                if let setWatched = actions.setWatched {
                    Button { setWatched(ep, !ep.watched) } label: {
                        Label(ep.watched ? L10n.markEpisodeUnwatched : L10n.markEpisodeWatched,
                              systemImage: ep.watched ? "eye.slash" : "checkmark.circle")
                    }
                    .disabled(actions.offline)
                }
            }
        }
        wayItems
    }

    /// The addons' ways (the card's long-press menu).
    @ViewBuilder private var wayItems: some View {
        if let ways {
            let entries = ways.entries(entry)
            if entry.playable {
                if !entries.isEmpty {
                    Section { WayMenuItems(entries: entries, choosing: entries) { way, choose in ways.run(way, entry, choose) } }
                }
            } else {
                let watch = EpisodeWays.watching(entry, in: ways)
                let keep = entries.filter { $0.way.role == .keep }
                WayChoiceItems(ways: watch, current: EpisodeWays.primary(entry, in: ways),
                               pick: { ways.pick($0, entry) }, choose: { ways.run($0, entry, true) })
                if !keep.isEmpty {
                    Section {
                        ForEach(keep) { way in
                            Button { ways.run(way, entry, false) } label: {
                                Label(way.way.label, systemImage: WayIcon.systemImage(way.way.icon, role: way.way.role))
                            }
                        }
                    }
                }
            }
        }
    }

    /// VoiceOver: «Серия 2, Пилот», then the time; or why it does not play.
    private var accessibility: String {
        let base = entry.playable
            ? L10n.episodeAria(entry.shownNumber, title: named, watched: entry.watched)
            : L10n.episodeAbsentAria(entry.shownNumber, title: named, mark: EpisodeText.airs(entry) ?? L10n.notInLibrary)
        let footer = Self.footer(entry, marks: marks)
        return [base, entry.isNew ? L10n.newEpisode.lowercased(with: L10n.locale) : nil, entry.playable ? footer : nil]
            .compactMap { $0 }.joined(separator: ", ")
    }
}
