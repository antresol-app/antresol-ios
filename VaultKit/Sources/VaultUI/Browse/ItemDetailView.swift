import SwiftUI
import VaultCore

/// The metadata line of the item page (web ItemDetail.tsx metaText):
/// «2024 · 2 ч 46 мин · Драма» or «2019 · 2 сезона».
enum DetailText {
    static func meta(_ item: ItemDetail) -> [String] {
        var out: [String] = []
        if let year = item.year { out.append(String(year)) }
        switch item.kind {
        case "series":
            let regular = item.seasons.filter { $0.number > 0 }.count
            if regular > 0 {
                out.append(L10n.seasonsCount(regular))
            } else {
                let n = item.seasons.reduce(0) { $0 + $1.episodes.count }
                if n > 0 { out.append(L10n.episodesCount(n)) }
            }
        case "season":
            let n = item.seasons.reduce(0) { $0 + $1.episodes.count }
            if n > 0 { out.append(L10n.episodesCount(n)) }
        default:
            let minutes = item.runtime.map(Double.init)
                ?? ActionBarState.playbackParts(item.files).reduce(0) { $0 + Double($1.durationMs ?? 0) / 60000 }
            let text = L10n.humanMinutes(minutes)
            if !text.isEmpty { out.append(text) }
        }
        if !item.genres.isEmpty { out.append(item.genres.prefix(2).joined(separator: ", ")) }
        return out
    }

    /// «4K» / «HD» from the files' resolutions.
    static func quality(_ item: ItemDetail) -> String? {
        let r = item.files.compactMap(\.resolution)
        if r.contains("4K") { return "4K" }
        if r.contains(where: { ["1080p", "720p", "1440p"].contains($0) }) { return "HD" }
        return nil
    }

    /// A resolution badge («1080p», «2160p», «4K», «HD», «SD»): the page
    /// shows one quality badge, not «HD» and «1080p» side by side.
    static func isResolution(_ badge: String) -> Bool {
        let b = badge.uppercased()
        if ["4K", "8K", "HD", "SD", "UHD", "FHD"].contains(b) { return true }
        return b.hasSuffix("P") && Int(b.dropLast()) != nil
    }

    /// The age rating, one quality badge (the best file's, «4K» / «HD»),
    /// then the card's other badges (audio languages, subtitles) without
    /// repeats.
    static func badges(_ item: ItemDetail) -> [String] {
        let quality = quality(item) ?? item.card.badges.first(where: isResolution)
        return ([item.rating, quality].compactMap { $0 } + item.card.badges.filter { !isResolution($0) })
            .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
    }
}

/// Numbers the reloads of a page: only the latest one's answer is applied.
struct LoadGeneration {
    private var n = 0

    mutating func next() -> Int {
        n += 1
        return n
    }

    func isCurrent(_ gen: Int) -> Bool { gen == n }
}

/// The item page in the Apple TV style: backdrop, logo or title, meta,
/// overview with «Ещё»/«Свернуть», the action row, seasons and episodes, cast.
struct ItemDetailView: View {
    /// What the page shows: a library item, or a movie or series by its TMDB
    /// id (it may be in the library, or not: the page of a title the library lacks).
    enum Source: Hashable {
        case item(Int64)
        case title(kind: String, tmdbId: Int64)
    }

    var source: Source
    @Bindable var model: AppModel

    init(itemId: Int64, model: AppModel) {
        source = .item(itemId)
        _model = Bindable(model)
    }

    init(title kind: String, tmdbId: Int64, model: AppModel) {
        source = .title(kind: kind, tmdbId: tmdbId)
        _model = Bindable(model)
    }

    /// The library item's id; 0 for a title the library lacks.
    private var itemId: Int64 {
        if case .item(let id) = source { id } else { 0 }
    }

    /// The seasons of a series the library lacks, as TMDB counts them (the
    /// list when the server has no episode guide of it).
    @State private var titleSeasons: [TitleInfo.Season] = []
    /// A kid's page of a title the library lacks: whether and how it may be asked for.
    @State private var kidRequest: RequestState?
    /// Where the addons' «keep» ways stand for this title (the rings).
    @State private var wayStates = WayStateModel()
    @State private var settledStamp = 0
    /// What can start a title the library lacks (the server's offers), asked only while the page is on screen.
    @State private var offers: BestOffer?
    @State private var onScreen = false
    @Environment(\.scenePhase) private var scenePhase

    /// «Семья»: where the other profiles are in this item.
    @State private var family = FamilyModel()
    /// «Вернуться к своей отметке»: a Family member's own mark in this title.
    @State private var ownMark = OwnMarkModel()
    @State private var item: ItemDetail?
    /// A series' own choice of voice-overs (the ↓ list's «Озвучки»), made once its page is here.
    @State private var titleAudio: TitleAudioModel?
    @State private var error: String?
    @State private var notFound = false
    @State private var inWatchlist = false
    @State private var busy = false
    @State private var problem: String?
    @State private var expanded = false
    @State private var related: RelatedRows?
    /// The server's episode guide of a series (nil: none, the library's list shows).
    @State private var guide: TitleEpisodes?
    /// «Трейлер»: the title's trailers, fetched once per page.
    @State private var trailers: [Trailer] = []
    @State private var trailersFor: Int64?
    /// Bumped by each load: restarts (and cancels) the rows' task.
    @State private var relatedStamp = 0
    @State private var loads = LoadGeneration()
    /// What the page's guide was asked for (`guideKey`): once per title, in a task of its own.
    @State private var guideFor: String?
    /// The tile that opened the page: its card shows the page's header until the server answers.
    @Environment(\.zoomTransition) private var zoom
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// iPad and Mac: the copy sits bottom-left like the web's desktop layout.
    private var wide: Bool { sizeClass == .regular }
    #else
    private var wide: Bool { true }
    #endif

    var body: some View {
        Group {
            if let item {
                content(item)
            } else if let error {
                if notFound {
                    EmptyStateView(title: L10n.notFound, message: L10n.itemNotFound, retryTitle: L10n.toHome, systemImage: "info.circle") {
                        model.paths[model.tab] = []
                        model.select(.home)
                    }
                } else {
                    EmptyStateView(title: L10n.loadFailed, message: error, systemImage: "icloud.slash") { Task { await load() } }
                }
            } else if let seed = seed {
                seedContent(seed)
            } else {
                LoadingView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Tokens.Colors.bg)
        .qualitySheet(model: model, page: itemId, enabled: item != nil) { ask, quality, audio in
            if let season = ask.seasonId, let item {
                Task { await model.saveSeason(series: item, seasonId: season, quality: quality, audio: audio) }
            } else {
                Task { await model.saveVideo(itemId: ask.itemId, quality: quality, audio: audio) }
            }
        }
        .alert(model.seasonProblem?.title ?? "", isPresented: seasonProblemShown) {
        } message: {
            Text(model.seasonProblem?.message ?? "")
        }
        .task(id: source) { await load() }
        .task(id: relatedStamp) { await loadRelated() }
        .task(id: relatedStamp) { await loadTrailers() }
        .task(id: relatedStamp) { await loadFirstGuide() }
        .task { await model.ensureWays() }
        .onChange(of: item?.id, initial: true) { makeTitleAudio() }
        .task(id: kidRequest != nil) { if kidRequest != nil { await model.requests.load(api: model.api) } }
        .task(id: FamilyModel.key(item: itemId, model: model)) { if case .item = source { await family.load(item: itemId, model: model) } }
        // a title off the library: where the others stopped in the addons' histories
        .task(id: titleFamilyKey) { if case .title(let kind, let tmdbId) = source { await family.load(title: kind, tmdbId: tmdbId, model: model) } }
        .task(id: OwnMarkModel.key(item: item, model: model)) { if let item { await ownMark.load(item: item, model: model) } }
        .task(id: wayWatchKey) { await watchWays() }
        .onAppear { onScreen = true }
        .onDisappear {
            onScreen = false
            offers?.setVisible(false)
        }
        .onChange(of: offerState, initial: true) { updateOffers() }
        // the step sheet run for this title is a choice by hand
        .onChange(of: model.chooserRun) { _, run in
            guard let run, let item, let subject = waySubject(item), run.target.kind == subject.target.kind,
                  run.target.tmdbId == subject.target.tmdbId else { return }
            offers?.chose(way: run.way)
        }
        // a moment after the page is up the ways' first lists are warmed; leaving the page cancels it
        .task(id: warmKey) { if let item, let subject = waySubject(item) { await model.warmWays(for: subject) } }
        .reloadOnLibraryChange(model) { await load(quiet: true) }
        .onChange(of: model.progressVersion) { Task { await load(quiet: true) } }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        #endif
    }

    /// The rows under the cast: the collection (in release order), then the
    /// similar titles; library titles only, empty rows left out.
    static func relatedShelves(_ rows: RelatedRows?) -> [Shelf] {
        guard let rows else { return [] }
        var out: [Shelf] = []
        if let col = rows.collection, !col.parts.isEmpty {
            out.append(Shelf(id: "collection", title: L10n.collection(col.name), cards: col.parts))
        }
        if !rows.similar.isEmpty { out.append(Shelf(id: "similar", title: L10n.similar, cards: rows.similar)) }
        return out
    }

    /// The page's seasons: a series' from the server's guide when it has
    /// one (every episode, in the library or not), else the library's.
    static func episodeSeasons(_ item: ItemDetail, guide: TitleEpisodes?, counts: [TitleInfo.Season] = [],
                               today: String = EpisodeGuide.today()) -> [GuideSeason] {
        let seasons = item.kind == "series"
            ? EpisodeGuide.seasons(guide: guide, library: item.seasons, today: today)
            : EpisodeGuide.seasons(library: item.seasons)
        // a series the library lacks, without a guide: TMDB's season counts
        return seasons.isEmpty && item.id == 0 && item.kind == "series" ? EpisodeGuide.seasons(counts: counts) : seasons
    }

    /// The anime's own seasons the server's guide puts over a series' episodes (none for any
    /// other page, or without a guide): the list's second view, «Как в релизах».
    static func animeSeasons(_ item: ItemDetail, guide: TitleEpisodes?) -> [AnimeSeason] {
        item.kind == "series" ? guide?.animeSeasons ?? [] : []
    }

    /// Where the page's «Вид» is remembered on this device: per series, by its TMDB id.
    static func viewMemory(_ item: ItemDetail, defaults: UserDefaults) -> EpisodeViewMemory? {
        guard item.kind == "series", let tmdbId = item.tmdbId, tmdbId > 0 else { return nil }
        return EpisodeViewMemory(kind: item.kind, tmdbId: tmdbId, defaults: defaults)
    }

    /// The page of a tapped film or series before the server answers: the
    /// header (art, title, year, badges) from the card. nil for any other card.
    static func seed(from card: Card?) -> ItemDetail? {
        guard let card, card.id > 0, card.kind == "movie" || card.kind == "series" else { return nil }
        return ItemDetail(card: card)
    }

    private var seed: ItemDetail? {
        guard case .item(let id) = source else { return nil }
        return Self.seed(from: zoom?.openedCard(.item(id)))
    }

    static func saveKey(_ item: ItemDetail) -> DownloadKey {
        DownloadRequest.video(item).key
    }

    private var seasonProblemShown: Binding<Bool> {
        Binding(get: { model.seasonProblem != nil && item != nil }, set: { if !$0 { model.seasonProblem = nil } })
    }

    /// «Сохранить офлайн» asks for the copy's quality first.
    private func saveAction(_ action: SaveText.Action, item: ItemDetail) {
        model.videoSaveAction(action, key: Self.saveKey(item), page: itemId, title: item.title)
    }

    /// «Скачать сезон N» and «Следующие серии автоматически» of a series or season page.
    private func seasonSave(_ item: ItemDetail) -> SeasonSave {
        let ref = SeriesRef.of(item)
        let center = model.downloadCenter
        return SeasonSave(progress: { center.season($0.episodes.map(\.id)) },
                          disabled: model.serverUnavailable,
                          smart: item.kind == "series" ? center.isSmart(ref.id) : nil,
                          download: { model.askSeasonQuality(page: itemId, series: item, season: $0) },
                          remove: { center.removeSeason(seriesId: ref.id, season: $0.number, episodes: $0.episodes.map(\.id)) },
                          setSmart: { model.setSmartDownloads($0, series: item) },
                          rows: { center.activeRows(seriesId: ref.id) },
                          media: center.media,
                          cancelItem: { center.cancel($0.entry.key) },
                          cancelAll: { center.cancelAll(seriesId: ref.id) },
                          audio: item.kind == "series" && !model.serverUnavailable ? titleAudio : nil)
    }

    /// The series' voice-over choice for the ↓ list: the series' own picks, else Settings' rule.
    private func makeTitleAudio() {
        guard let item, item.kind == "series" else { titleAudio = nil; return }
        let ref = SeriesRef.of(item)
        let model = model
        titleAudio = TitleAudioModel(picks: model.titleAudio(seriesId: ref.id), mode: { model.downloadAudioMode },
                                     load: { await model.copyOptions(itemId: $0, quality: "auto") },
                                     save: { model.setTitleAudio($0, seriesId: ref.id) })
    }

    /// «На это устройство» of an episode card on the series page.
    private func episodeAction(_ action: SaveText.Action, _ ep: Episode, series: ItemDetail) {
        model.videoSaveAction(action, key: EpisodeSave.key(ep), page: itemId, title: series.title + " · " + EpisodeText.code(ep))
    }

    private func content(_ item: ItemDetail) -> some View {
        let state = ActionBarState(item: item, offline: model.isOffline, own: kidRequest == nil ? ownMark.mark : nil,
                                   ownCurrent: ownMark.current)
        return ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Spacing.s8) {
                header(item)
                // as in the TV app: logo and meta (the header), then the
                // row — the pill, «+» and «…» — then the description
                VStack(alignment: .leading, spacing: Tokens.Spacing.s5) {
                    actions(item, state: state)
                    familyLine(item)
                    // a series: the episode the pill plays and its story (the TV app)
                    if kidRequest == nil, state.showsPlay, let lead = state.episodeLead {
                        LeadText(lead: lead, text: state.episode?.overview ?? "")
                    }
                    overview(item)
                        .frame(maxWidth: Tokens.Control.textWidth, alignment: .leading)
                }
                .padding(.horizontal, Tokens.Spacing.gutter)
                let seasons = Self.episodeSeasons(item, guide: guide, counts: titleSeasons)
                if state.isShow && !seasons.isEmpty {
                    EpisodeList(seasons: seasons, animeSeasons: Self.animeSeasons(item, guide: guide),
                                viewMemory: Self.viewMemory(item, defaults: model.defaults), initialSeason: state.episode?.seasonNo,
                                nextId: (state.episode?.progress ?? 0) > 0 ? state.episode?.id : item.next?.id,
                                seriesArt: item.card,
                                save: EpisodeSave(state: { model.downloadCenter.state(for: EpisodeSave.key($0)) },
                                                  phase: { model.downloadCenter.phase(for: EpisodeSave.key($0)) },
                                                  applied: { model.downloadCenter.appliedQuality(for: EpisodeSave.key($0)) },
                                                  keep: { model.downloadCenter.keep(EpisodeSave.key($0)) },
                                                  disabled: model.serverUnavailable,
                                                  perform: { ep, action in episodeAction(action, ep, series: item) }),
                                seasonSave: seasonSave(item),
                                ways: episodeWays(item),
                                menuActions: EpisodeMenuActions(open: { model.open(.item($0.id)) },
                                                                setWatched: item.id > 0 ? { ep, on in Task { await setEpisodeWatched(ep, on) } } : nil,
                                                                offline: model.isOffline)) { entry in
                        if let id = entry.itemId { model.perform(.playVideo(itemId: id, fileId: nil, fromStart: false)) }
                    }
                }
                if !item.cast.isEmpty { castSection(item.cast) }
                // «Коллекция «…»» and «Похожие» (web RelatedShelves.tsx): the
                // home shelves, hidden while empty
                ForEach(Self.relatedShelves(related)) { shelf in
                    ShelfView(shelf: shelf) { model.open(Route.of($0)) }
                }
            }
            .padding(.bottom, Tokens.Spacing.s10)
        }
        .scrollIndicators(.hidden)
        .ignoresSafeArea(edges: .top)
        #if os(iOS)
        // the page runs under the transparent bar: its pill and «+» went on under the back button
        // and the season's download; the scroll edge keeps them out from under the buttons
        .scrollEdgeEffectStyle(.soft, for: .top)
        #endif
    }

    /// The page's action row; a kid's page of a title the library lacks has «Попросить у родителя» in place of every other action.
    @ViewBuilder private func actions(_ item: ItemDetail, state: ActionBarState) -> some View {
        if let kidRequest {
            RequestControl(model: model, kind: item.kind, state: kidRequest,
                           ask: KidRequestAsk(kind: item.kind, tmdbId: item.tmdbId, title: item.title), large: true)
                .frame(maxWidth: wide ? Tokens.Control.actionRowMaxWidth : Tokens.Control.textWidth, alignment: .leading)
        } else {
            ActionBar(state: state, inWatchlist: inWatchlist, busy: busy, problem: problem ?? ownMark.problem,
                      onPlay: { fromStart in model.perform(.playVideo(itemId: state.playTarget, fileId: nil, fromStart: fromStart)) },
                      onToggleWatchlist: { Task { await toggleWatchlist(item) } },
                      onToggleWatched: { Task { await toggleWatched(item, watched: state.watched) } },
                      saveState: model.downloadCenter.phase(for: Self.saveKey(item)),
                      appliedQuality: model.downloadCenter.appliedQuality(for: Self.saveKey(item)),
                      onSaveAction: { action in saveAction(action, item: item) },
                      trailers: trailers,
                      onTrailer: { model.playTrailer($0) },
                      ways: wayBar(item),
                      onOwnMark: { Task { await ownMark.back(item: item, model: model) } },
                      ownBusy: ownMark.busy,
                      fill: !wide)
                .frame(maxWidth: wide ? nil : Tokens.Control.textWidth, alignment: .leading)
        }
    }

    /// The addons' ways of the page's row, with the title's offers.
    private func wayBar(_ item: ItemDetail) -> WayBar? {
        guard var bar = waySubject(item).flatMap({ model.wayBar(for: $0, states: wayStates) }) else { return nil }
        if offers?.subject != nil { bar.offers = offers }
        return bar
    }

    // MARK: offers

    /// What the page's offers follow: whose they are, the ways that can run them, and whether the page is seen.
    private struct OfferPage: Equatable {
        var subject: OfferSubject?
        var ways: [WayEntry]
        var visible: Bool
    }

    private var offerState: OfferPage {
        let subject = offerSubject
        let ways = subject.map {
            model.ways.ways(kind: $0.target.kind, inLibrary: false, episode: $0.target.isEpisode, role: .watch)
        } ?? []
        return OfferPage(subject: ways.isEmpty ? nil : subject, ways: ways,
                         visible: onScreen && scenePhase == .active && model.video == nil && model.wayPicker == nil)
    }

    /// Offers are asked for the movie, or the show's next episode; not for a title the library has, nor for a kid.
    private var offerSubject: OfferSubject? {
        guard model.me?.isKid == false, !model.serverUnavailable, kidRequest == nil, let item, item.id == 0,
              let subject = waySubject(item), !subject.inLibrary, subject.target.tmdbId > 0 else { return nil }
        guard item.kind == "series" else { return item.kind == "movie" ? OfferSubject(target: subject.target) : nil }
        let episodes = (guide?.episodes ?? []).map {
            OfferRules.Episode(season: $0.season, number: $0.number, airDate: $0.airDate, watched: $0.watched,
                               started: ($0.positionSec ?? 0) > 0)
        }
        guard let next = OfferRules.episode(of: episodes, today: EpisodeGuide.today()) else { return nil }
        return OfferSubject(target: subject.episode(season: next.episode.season, number: next.episode.number).target,
                            seen: next.seen)
    }

    private func updateOffers() {
        let state = offerState
        if offers == nil {
            guard state.subject != nil else { return }
            offers = model.makeOffers { (item?.title ?? "", item.flatMap { $0.card.poster.isEmpty ? nil : $0.card.poster }) }
        }
        offers?.ways = state.ways
        offers?.attach(state.subject)
        offers?.setVisible(state.visible)
    }

    /// «Семья»: under the actions, one quiet line of who else is in this title and where. On the page of a title off the
    /// library: a line for each profile that stopped there, which continues from that place.
    @ViewBuilder private func familyLine(_ item: ItemDetail) -> some View {
        if kidRequest == nil, case .title(let kind, let tmdbId) = source, item.id == 0, let familyKind = FamilyKind(item: kind),
           familyKind == .movie || familyKind == .series {
            TitleFamilyLines(kind: familyKind, family: family, locked: model.wayBusy != nil) { m in continueTitle(from: m, kind: kind, tmdbId: tmdbId, item: item) }
                .frame(maxWidth: Tokens.Control.textWidth, alignment: .leading)
        } else if kidRequest == nil, item.id > 0, let kind = FamilyKind(item: item.kind) {
            FamilySection(family: family, model: model, title: item.title, kind: kind) { m in
                model.perform(.playVideo(itemId: m.itemId, fileId: nil, fromStart: FamilyText.startsFromBeginning(m)))
            }
            .frame(maxWidth: Tokens.Control.textWidth, alignment: .leading)
        }
    }

    /// What restarts the title page's family request (nothing on an item's page).
    private var titleFamilyKey: String {
        if case .title(let kind, let tmdbId) = source { FamilyModel.key(kind: kind, tmdbId: tmdbId, model: model) } else { "" }
    }

    /// «Anna: 0:43 — продолжить отсюда»: the way of the addon that has the place is looked for first (without one nothing
    /// is taken), the addon takes the place as this profile's own, then its way plays the title on from there at once.
    private func continueTitle(from m: FamilyMember, kind: String, tmdbId: Int64, item: ItemDetail) {
        let target = WayTarget(kind: kind, tmdbId: tmdbId)
        guard let entry = model.watchWay(of: m.addonId, for: target) else {
            family.failed(L10n.actionFailed)
            return
        }
        let subject = WaySubject(target: target, title: item.title, inLibrary: false, poster: item.poster.isEmpty ? nil : item.poster)
        Task {
            if await family.takeTitle(m, kind: kind, tmdbId: tmdbId, model: model) {
                model.startWay(entry, subject: subject, choose: false)
            }
        }
    }

    /// A tapped card's page before the server answers: its header, the rest on its way.
    private func seedContent(_ item: ItemDetail) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Spacing.s8) {
                header(item)
                LoadingView(inline: true)
            }
            .padding(.bottom, Tokens.Spacing.s10)
        }
        .scrollIndicators(.hidden)
        .ignoresSafeArea(edges: .top)
    }

    private func header(_ item: ItemDetail) -> some View {
        ZStack(alignment: .bottom) {
            Color.clear
                .overlay {
                    RemoteImage(ref: item.backdrop.isEmpty ? item.poster : item.backdrop) { CardFallback(title: item.title, showTitle: false) }
                }
                .clipped()
                .overlay {
                    BackdropScrim()
                }
                // under the floating sidebar too, as Home's hero
                .ignoresSafeArea(.container, edges: .horizontal)
                // pulled down: the picture grows upward, no edge or gap above it
                .stretchyHeader()
                .accessibilityHidden(true)
            VStack(alignment: wide ? .leading : .center, spacing: Tokens.Spacing.s3) {
                // an episode says which one; a film or a series needs no
                // «MOVIE» over its title art (as in the TV app)
                if item.kind == "episode", !item.subtitle.isEmpty {
                    Text(item.subtitle)
                        .font(Tokens.Typography.eyebrow)
                        .tracking(Tokens.Typography.eyebrowTracking)
                        .foregroundStyle(Tokens.Colors.label2)
                }
                TitleArt(title: item.title, logo: item.logo, font: Tokens.Typography.screenTitle, maxLogoHeight: Tokens.Card.logoHeightPage,
                         alignment: wide ? .leading : .center)
                metaLine(item)
            }
            .multilineTextAlignment(wide ? .leading : .center)
            .frame(maxWidth: .infinity, alignment: wide ? .leading : .center)
            .padding(.horizontal, Tokens.Spacing.gutter)
            .padding(.bottom, Tokens.Spacing.s4)
        }
        .containerRelativeFrame(.vertical) { h, _ in max(Tokens.Card.headerMinHeight, h * Tokens.Card.headerScreenShare) }
    }

    /// As in the TV app: year · length · genres on one line, the badges
    /// (rating, quality, audio and subtitle languages) under it, wrapping
    /// whole badges when they do not fit.
    private func metaLine(_ item: ItemDetail) -> some View {
        let text = MetaLine.text(DetailText.meta(item))
        let badges = DetailText.badges(item)
        return VStack(alignment: wide ? .leading : .center, spacing: Tokens.Spacing.s2) {
            if !text.isEmpty {
                Text(text)
                    .font(Tokens.Typography.meta)
                    .foregroundStyle(Tokens.Colors.label2)
                    .lineLimit(2)
            }
            if !badges.isEmpty {
                ChipFlow(spacing: Tokens.Spacing.s2, centered: !wide) {
                    ForEach(badges, id: \.self) { Badge($0) }
                }
            }
        }
    }

    @ViewBuilder private func overview(_ item: ItemDetail) -> some View {
        if !item.overview.isEmpty { ExpandableText(text: item.overview, expanded: $expanded, lines: 3, foldChars: 140) }
    }

    /// The cast row's people.
    static let castShown = 30

    /// The person a tap opens the page of: none for a kid (or before the profile is known) and without an id.
    static func pageId(_ person: CastMember, isKid: Bool?) -> Int64? {
        isKid == false ? person.id : nil
    }

    private func castCell(_ person: CastMember) -> some View {
        VStack(spacing: Tokens.Spacing.s2) {
            RemoteImage(ref: person.photo) {
                // no photo: a quiet silhouette, as the TV app draws it
                ZStack {
                    Tokens.Colors.bgElevated
                    Image(systemName: "person.fill")
                        .font(Tokens.Typography.heroSymbol)
                        .foregroundStyle(Tokens.Colors.label3)
                        .offset(y: Tokens.Spacing.s3)
                }
            }
            .frame(width: Tokens.Card.castPhoto, height: Tokens.Card.castPhoto)
            .clipShape(Circle())
            Text(person.name).font(Tokens.Typography.captionStrong).foregroundStyle(Tokens.Colors.label).lineLimit(2)
            if let c = person.character {
                Text(c).font(Tokens.Typography.small).foregroundStyle(Tokens.Colors.label2).lineLimit(2)
            }
        }
        .multilineTextAlignment(.center)
        .frame(width: Tokens.Card.castWidth)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func castSection(_ cast: [CastMember]) -> some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s3) {
            SectionHeader(L10n.cast).padding(.horizontal, Tokens.Spacing.gutter)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: Tokens.Spacing.s4) {
                    ForEach(Array(cast.prefix(Self.castShown).enumerated()), id: \.offset) { _, person in
                        if let id = Self.pageId(person, isKid: model.me?.isKid), !model.serverUnavailable {
                            Button { Task { await model.openPerson(id) } } label: { castCell(person) }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(.isLink)
                        } else {
                            castCell(person)
                        }
                    }
                }
                .padding(.horizontal, Tokens.Spacing.gutter)
            }
        }
    }

    // MARK: loading and actions

    private func load(quiet: Bool = false) async {
        guard let api = model.api else { return }
        if !quiet { error = nil }
        let gen = loads.next()
        // a page just opening shows the one kept on this device at once, with its guide; the
        // server's replaces it in place below (the page on screen takes its new guide with it)
        if item == nil, case .item(let id) = source, let reads = api.cachedReads(),
           let kept = try? await reads.item(id: id), loads.isCurrent(gen), item == nil {
            if case .some(let g) = await loadGuide(kept, api: reads) {
                guide = g
                guideFor = Self.guideKey(kept)
            }
            item = kept
            inWatchlist = kept.inWatchlist
            relatedStamp += 1
        }
        do {
            let loaded: ItemDetail
            switch source {
            case .item(let id):
                loaded = try await api.item(id: id)
            case .title(let kind, let tmdbId):
                let info = try await api.title(kind: kind, tmdbId: tmdbId)
                guard loads.isCurrent(gen) else { return }
                // the library has it: its own page is the title's page
                if info.inLibrary, let id = info.libraryItemId, openLibraryPage(id) { return }
                titleSeasons = info.seasons
                kidRequest = info.kidRequest
                loaded = ItemDetail(title: info)
            }
            // a later reload (library or progress changed meanwhile) wins
            guard loads.isCurrent(gen) else { return }
            if item?.id == loaded.id {
                // a page on screen takes its guide with the item: the list does not change under the viewer
                let loadedGuide = await loadGuide(loaded, api: api)
                guard loads.isCurrent(gen) else { return }
                if case .some(let g) = loadedGuide {
                    guide = g
                    guideFor = Self.guideKey(loaded)
                }
            } else {
                // a page just opening shows the item at once; its guide follows (loadFirstGuide)
                guide = nil
                guideFor = nil
            }
            item = loaded
            inWatchlist = loaded.inWatchlist
            model.watchlist.note(loaded.id, loaded.inWatchlist)
            if loaded.kind == "series" { model.downloadCenter.applySmart(seriesId: loaded.id, seasons: loaded.seasons) }
            error = nil
            notFound = false
            model.noteOnline()
            model.warmMediaKey()
            // the rows follow on their own (relatedTask), never holding this
            relatedStamp += 1
        } catch {
            guard loads.isCurrent(gen), !quiet, !model.consume(error) else { return }
            if case .notFound? = error as? APIError { notFound = true } else { notFound = false }
            self.error = AppModel.message(for: error, fallback: L10n.loadFailed)
        }
    }

    /// What a title's guide is asked for: the page asks it once per title.
    static func guideKey(_ item: ItemDetail) -> String { "\(item.kind)|\(item.id)|\(item.tmdbId ?? 0)" }

    /// The guide of a page that has just opened, in a task of its own beside
    /// the rows and trailers (a newer load cancels it): the page does not wait
    /// for it, the library's episodes show meanwhile. A failed request is
    /// asked again at the next load.
    private func loadFirstGuide() async {
        guard let item, let api = model.api, guideFor != Self.guideKey(item) else { return }
        let loaded = await loadGuide(item, api: api)
        guard !Task.isCancelled, case .some(let g) = loaded else { return }
        guide = g
        guideFor = Self.guideKey(item)
    }

    /// The series' guide with the item, so the list does not change under
    /// the viewer: `.some(nil)` when the server has none (or the title is no
    /// series), nil when the request failed (a reload keeps what it showed).
    private func loadGuide(_ item: ItemDetail, api: APIClient) async -> TitleEpisodes?? {
        guard item.kind == "series", let tmdbId = item.tmdbId, tmdbId > 0 else { return .some(nil) }
        do {
            return .some(try await api.seriesEpisodes(tmdbId: tmdbId))
        } catch {
            return nil
        }
    }

    /// After each load of the page, in a task of its own (a newer load
    /// cancels it, so an older answer never lands); a failed refresh keeps
    /// the rows shown, a failed first load leaves them out.
    private func loadRelated() async {
        guard let item else { return }
        guard let api = model.api, item.id > 0, item.kind == "movie" || item.kind == "series" else {
            related = nil
            return
        }
        // the rows kept on this device first, while the page has none
        if related == nil, let kept = try? await api.cachedReads()?.related(id: item.id), !Task.isCancelled, related == nil {
            related = kept.libraryOnly(itemId: item.id)
        }
        let rows = try? await api.related(id: item.id)
        guard !Task.isCancelled, let rows else { return }
        related = rows.libraryOnly(itemId: item.id)
    }

    /// The trailers of a film or series, once per page (the server caches
    /// them for a day): a failure or an older server leaves no button.
    private func loadTrailers() async {
        guard let item, trailersFor != item.id else { return }
        // another title's trailers never stay on this page
        if !trailers.isEmpty { trailers = [] }
        // the web's trailers are a library title's: a title the library lacks has none
        guard let api = model.api, item.id > 0, item.kind == "movie" || item.kind == "series" else {
            trailers = []
            return
        }
        guard let list = try? await api.trailers(id: item.id), !Task.isCancelled else { return }
        trailers = list
        trailersFor = item.id
    }

    /// The page of the library's copy replaces this one (the title came
    /// back as one the library has). False when this page is not on top.
    private func openLibraryPage(_ id: Int64) -> Bool {
        guard var path = model.paths[model.tab], path.last == Route.title(kind: titleKind, tmdbId: titleTmdbId) else { return false }
        path[path.count - 1] = .item(id)
        model.paths[model.tab] = path
        return true
    }

    private var titleKind: String { if case .title(let kind, _) = source { kind } else { "" } }
    private var titleTmdbId: Int64 { if case .title(_, let id) = source { id } else { 0 } }

    // MARK: addon ways

    /// The title as the addons' ways name it: a movie or series with its
    /// TMDB id, in the library or not.
    private func waySubject(_ item: ItemDetail) -> WaySubject? {
        guard item.kind == "movie" || item.kind == "series", let id = item.tmdbId, id > 0 else { return nil }
        return WaySubject(target: WayTarget(kind: item.kind, tmdbId: id), title: item.title, inLibrary: item.id > 0,
                          poster: item.card.poster.isEmpty ? nil : item.card.poster)
    }

    /// The ways of one episode: the context menu of its tile.
    private func episodeWays(_ item: ItemDetail) -> EpisodeWays? {
        guard item.kind == "series", let subject = waySubject(item) else { return nil }
        return EpisodeWays(entries: { entry in
            entry.state == .upcoming ? [] : model.episodeWays(for: subject.episode(season: entry.season, number: entry.number))
        }, run: { way, entry, choose in
            model.startWay(way, subject: subject.episode(season: entry.season, number: entry.number), choose: choose)
        }, locked: model.wayBusy != nil,
        remembered: model.wayDefaults.id(kind: subject.target.kind, tmdbId: subject.target.tmdbId),
        pick: { way, entry in
            model.pickWay(way, subject: subject.episode(season: entry.season, number: entry.number))
        })
    }

    /// What restarts the watch of the rings: another title, the catalog or
    /// a run that changed where a way stands.
    private var wayWatchKey: String {
        "\(source)|\(item?.tmdbId ?? 0)|\(model.ways.version)|\(model.wayStamp)|\(model.serverUnavailable)"
    }

    /// What restarts the warm-up: another title, the page's data arriving, or the catalog.
    private var warmKey: String {
        "\(source)|\(item?.tmdbId ?? 0)|\(item == nil)|\(model.ways.version)|\(model.serverUnavailable)"
    }

    /// Asks where the «keep» ways stand, and again every 5 s while one is active.
    private func watchWays() async {
        guard let item, let subject = waySubject(item), !model.serverUnavailable else { return }
        let keep = model.ways.ways(kind: subject.target.kind, inLibrary: subject.inLibrary, role: .keep)
        guard !keep.isEmpty else { return }
        // a way just started or cancelled may not show yet: a few more rounds
        let fresh = model.wayStamp != settledStamp
        settledStamp = model.wayStamp
        await wayStates.watch(api: model.api, entries: keep, target: subject.target, settle: fresh && model.wayStamp > 0 ? 3 : 0)
    }

    private func toggleWatchlist(_ item: ItemDetail) async {
        guard let api = model.api else { return }
        let next = !inWatchlist
        inWatchlist = next
        model.watchlist.note(item.id, next)
        problem = nil
        do {
            try await api.setWatchlist(id: item.id, on: next)
            model.noteOnline()
        } catch {
            inWatchlist = !next
            model.watchlist.note(item.id, !next)
            if !model.consume(error) { problem = AppModel.message(for: error, fallback: L10n.actionFailed) }
        }
    }

    /// «Отметить просмотренной» on an episode card: the mark, then the page again.
    private func setEpisodeWatched(_ ep: Episode, _ watched: Bool) async {
        problem = nil
        do {
            try await model.setEpisodeWatched(ep.id, watched: watched)
            await load(quiet: true)
        } catch {
            if !model.consume(error) { problem = AppModel.message(for: error, fallback: L10n.markFailed) }
        }
    }

    private func toggleWatched(_ item: ItemDetail, watched: Bool) async {
        busy = true
        problem = nil
        defer { busy = false }
        do {
            try await model.setWatched(item, watched: !watched)
            await load(quiet: true)
        } catch {
            if !model.consume(error) { problem = AppModel.message(for: error, fallback: L10n.markFailed) }
        }
    }
}
