import SwiftUI
import VaultCore

/// What one addon found in search: the heading it names, its titles and its cards.
struct WaySearchSection: Identifiable, Equatable {
    var addon: String
    var label: String
    var titles: [WayTitle]
    var cards: [SearchCard] = []

    var id: String { addon }
}

/// «Поиск» in the library: the query, debounced by 300 ms.
@MainActor @Observable
final class SearchModel {
    static let debounce: Duration = .milliseconds(300)

    /// An addon's cards are shown on iPhone and iPad only.
    static var cardsSupported: Bool {
        #if os(iOS)
        true
        #else
        false
        #endif
    }

    var query = ""
    /// What the search looks through: the section it was opened from, or everything.
    var scope: SearchScope = .all
    /// Recent queries (on the device), newest first.
    var recent = RecentSearches.load()
    /// The library's genres: the tiles before typing.
    let genres = LibraryGenres()
    private(set) var result: SearchResult?
    /// The query `result` answers.
    private(set) var answered = ""
    private(set) var error: String?
    /// What the profile's addons found, one section per addon that found
    /// something, after the library's own results.
    private(set) var waySections: [WaySearchSection] = []
    /// An addon is still searching.
    private(set) var waysPending = false
    /// A page with nothing on it may still get something: the library has not
    /// answered what is typed, or an addon is still searching. Not «nothing
    /// found» yet.
    var stillSearching: Bool { waysPending || answered != typed }
    /// The query as it is asked.
    private var typed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Whether the addons' cards are kept (`cardsSupported`; tests set it).
    var showsCards = SearchModel.cardsSupported
    /// Where the cards of `waySections` stand.
    let cards = CardStateModel()
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var wayTask: Task<Void, Never>?
    /// The query the addons were last asked for.
    @ObservationIgnored private var wayQuery = ""
    /// The kind they were asked it with (the scope's `addonKind`).
    @ObservationIgnored private var wayKind: String?
    /// The query and kind `waySections` were found for (`wayKey`): another
    /// one's titles stay on screen until the new answers.
    @ObservationIgnored private var shownKey = ""
    /// What the kid's request search found for `askedQuery`, by kind.
    private(set) var asks: [RequestSearchKind: AskAnswer] = [:]
    private(set) var askedQuery = ""
    @ObservationIgnored private var askTasks: [RequestSearchKind: Task<Void, Never>] = [:]
    /// Whether this profile asks a parent for what the library lacks (a kid, requests open).
    @ObservationIgnored var asking: () -> Bool = { false }
    /// Asks the server for one kind (tests swap in a fake).
    @ObservationIgnored var askSearch: @Sendable (APIClient, String, RequestSearchKind) async throws -> [KidCandidate] = {
        try await $0.requestSearch($1, kind: $2)
    }
    /// The addons that search (the app model's catalog says).
    @ObservationIgnored var searches: () -> [AddonCatalog.Search] = { [] }
    /// Asks one addon (tests swap in a fake).
    @ObservationIgnored var askAddon: @Sendable (APIClient, String, String, String?) async throws -> WaySearchResult = {
        try await $0.waySearch(addon: $1, query: $2, kind: $3)
    }

    /// What an addon's answer is kept by: the query and the kind it was asked with.
    private static func wayKey(_ q: String, _ kind: String?) -> String { "\(kind ?? "")|\(q)" }

    /// Called on every change of `query`: waits 300 ms of quiet, then asks the server.
    func changed(api: APIClient?, debounce: Duration = SearchModel.debounce) {
        task?.cancel()
        let q = typed
        guard !q.isEmpty, let api else {
            result = nil
            answered = ""
            error = nil
            forgetWayQuery()
            waySections = []
            clearAsks()
            return
        }
        if q != wayQuery { forgetWayQuery() }
        task = Task {
            try? await Task.sleep(for: debounce)
            guard !Task.isCancelled else { return }
            await run(q, api: api)
        }
    }

    /// Called with a failed search (true = the app handled it) and on success.
    @ObservationIgnored var onError: (Error) -> Bool = { _ in false }
    @ObservationIgnored var onOnline: () -> Void = {}

    /// The library changed: ask the answered query again, quietly (a
    /// failure keeps what is on screen). Not while another query is on its
    /// way: that one is asked anyway, and must not be dropped.
    func refresh(api: APIClient?) {
        guard let api, !answered.isEmpty, answered == typed, error == nil else { return }
        let q = answered
        task?.cancel()
        task = Task {
            guard let r = try? await api.search(q), !Task.isCancelled, answered == q else { return }
            result = r
        }
    }

    func run(_ q: String, api: APIClient) async {
        startWays(q, api: api)
        startAsks(q, api: api)
        // «Повторить» and a query set before the page appeared are not `task`, which
        // the next query cancels: an answer for words no longer typed is dropped
        do {
            let r = try await api.search(q)
            guard !Task.isCancelled, q == typed else { return }
            result = r
            answered = q
            error = nil
            onOnline()
        } catch {
            guard !Task.isCancelled, !onError(error), q == typed else { return }
            self.error = AppModel.message(for: error, fallback: L10n.searchFailed)
        }
    }

    /// Asks every addon that searches for the query at once; each one's
    /// section appears when it answers, in the catalog's order. An addon
    /// that fails or finds nothing has no section, and no word is said.
    /// Asked again for the same query, what is on screen stays until the new
    /// answer of its addon replaces it; a question that fails leaves it.
    /// The addons are asked for the kinds of the current scope.
    func startWays(_ q: String, api: APIClient) {
        wayTask?.cancel()
        let kind = scope.addonKind
        if q != wayQuery || kind != wayKind { forgetWayQuery() }
        let key = Self.wayKey(q, kind)
        let kept = key == shownKey ? waySections : []
        wayQuery = q
        wayKind = kind
        let searches = searches()
        guard !searches.isEmpty else {
            waySections = []
            cards.clear()
            waysPending = false
            return
        }
        waysPending = true
        let ask = askAddon
        wayTask = Task { [weak self] in
            var found = Dictionary(uniqueKeysWithValues: kept.map { ($0.addon, WaySearchResult(titles: $0.titles, cards: $0.cards)) })
            await withTaskGroup(of: (String, WaySearchResult?).self) { group in
                for s in searches {
                    group.addTask { (s.addon, try? await ask(api, s.addon, q, kind)) }
                }
                for await (addon, answer) in group {
                    guard !Task.isCancelled, let self else { return }
                    if let answer { found[addon] = answer }
                    self.show(found, of: searches, for: key)
                }
            }
            guard !Task.isCancelled else { return }
            self?.waysPending = false
        }
    }

    /// The profile's addons changed (learnt after the query was typed, or
    /// asked for anew): the last asked query is asked of them again, with
    /// the current scope's kind.
    func waysChanged(api: APIClient?) {
        guard let api, !wayQuery.isEmpty else { return }
        startWays(wayQuery, api: api)
    }

    private func show(_ found: [String: WaySearchResult], of searches: [AddonCatalog.Search], for key: String) {
        shownKey = key
        waySections = searches.compactMap { s in
            guard let answer = found[s.addon] else { return nil }
            let section = WaySearchSection(addon: s.addon, label: s.label, titles: answer.titles, cards: showsCards ? answer.cards : [])
            return section.titles.isEmpty && section.cards.isEmpty ? nil : section
        }
        cards.seed(waySections)
    }

    /// Another query or kind: what was asked of the addons for the last one
    /// stops, and its cards go at once (its titles stay until the new answers).
    private func forgetWayQuery() {
        wayTask?.cancel()
        wayQuery = ""
        wayKind = nil
        waysPending = false
        cards.clear()
        guard waySections.contains(where: { !$0.cards.isEmpty }) else { return }
        waySections = waySections.compactMap { section in
            var section = section
            section.cards = []
            return section.titles.isEmpty ? nil : section
        }
    }

    // MARK: «Попросить»

    /// One kind's answer of the request search.
    enum AskAnswer: Equatable {
        case loading
        case ready([KidCandidate])
        case failed
    }

    /// The «Попросить» section as the current scope shows it.
    struct AskSection: Equatable {
        var items: [KidCandidate] = []
        var loading = false
        var failed = false

        /// Whether the section has anything to say: titles, a wait, or a failure.
        var visible: Bool { loading || failed || !items.isEmpty }
    }

    /// The request-search kinds a scope looks through: movies and series are one (`video`).
    static func askKinds(for scope: SearchScope) -> [RequestSearchKind] {
        switch scope {
        case .all, .movies, .series: [.video]
        case .music: [.music]
        case .books: [.book, .audiobook, .comic]
        }
    }

    /// The section for `scope`: the titles of its kinds, narrowed to films or shows where it says so.
    func askSection(_ scope: SearchScope) -> AskSection {
        guard asking(), !askedQuery.isEmpty else { return AskSection() }
        var section = AskSection()
        var failed = 0
        let kinds = Self.askKinds(for: scope)
        for kind in kinds {
            switch asks[kind] {
            case .ready(let items)?: section.items += items
            case .failed?: failed += 1
            case .loading?, nil: section.loading = true
            }
        }
        if scope == .movies { section.items = section.items.filter { $0.kind == "movie" } }
        if scope == .series { section.items = section.items.filter { $0.kind == "series" } }
        section.failed = failed == kinds.count
        return section
    }

    /// Asks for the kinds `scope` needs (the ones not yet asked for `q`).
    func startAsks(_ q: String, api: APIClient) {
        guard asking() else { return clearAsks() }
        if q != askedQuery {
            askTasks.values.forEach { $0.cancel() }
            askTasks = [:]
            asks = [:]
            askedQuery = q
        }
        let ask = askSearch
        for kind in Self.askKinds(for: scope) where asks[kind] == nil {
            asks[kind] = .loading
            askTasks[kind] = Task { [weak self] in
                let answer: AskAnswer
                do {
                    answer = .ready(try await ask(api, q, kind))
                } catch {
                    guard !Task.isCancelled else { return }
                    // a closed or refused search is no news for the kid: the section stays quiet
                    if case APIError.forbidden? = error as? APIError { answer = .ready([]) } else { answer = .failed }
                }
                guard !Task.isCancelled, let self, self.askedQuery == q else { return }
                self.asks[kind] = answer
            }
        }
    }

    /// The scope changed: the kinds it adds are asked for the same query,
    /// and the addons are asked it again when the scope's kind is another
    /// (the old scope's cards go at once, the titles stay until the answers).
    func scopeChanged(api: APIClient?) {
        guard let api else { return }
        if !wayQuery.isEmpty, scope.addonKind != wayKind { startWays(wayQuery, api: api) }
        if !askedQuery.isEmpty { startAsks(askedQuery, api: api) }
    }

    private func clearAsks() {
        askTasks.values.forEach { $0.cancel() }
        askTasks = [:]
        asks = [:]
        askedQuery = ""
    }

    /// The query was submitted: it goes first in «Недавние».
    func submitted() {
        recent = RecentSearches.adding(query, to: recent)
        RecentSearches.save(recent)
    }

    /// Card sections in page order, headings from web/src/pages/Search.tsx
    /// (songs sit between albums and books).
    static func sections(_ r: SearchResult) -> [(id: String, title: String, cards: [Card])] {
        [("library", L10n.sectionLibrary, r.library), ("artists", L10n.sectionArtists, r.artists), ("albums", L10n.sectionAlbums, r.albums),
         ("books", L10n.tabBooks, r.books), ("audiobooks", L10n.sectionAudiobooks, r.audiobooks), ("comics", L10n.sectionComics, r.comics)]
            .filter { !$0.2.isEmpty }
    }
}

/// The «Поиск» tab: the system search field («Фильмы, музыка и книги»;
/// MainView puts it on the TabView, so on iPhone the Search tab turns into
/// it), then shelves per section and the songs: the user's own library only.
struct SearchView: View {
    @Bindable var model: AppModel
    @Bindable var search: SearchModel
    @Environment(\.scenePhase) private var scenePhase
    /// The `wayStamp` the cards were last watched at.
    @State private var settledStamp = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Spacing.s8) {
                content
            }
            .padding(.vertical, Tokens.Spacing.s4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Tokens.Colors.bg)
        .navigationTitle(L10n.tabSearch)
        .onChange(of: search.query) {
            search.changed(api: model.api)
        }
        .onChange(of: search.scope) { search.scopeChanged(api: model.api) }
        .onChange(of: model.ways.version) { search.waysChanged(api: model.api) }
        // runs while the page is on screen: leaving it cancels the watch, coming back asks at once
        .task(id: cardWatch) { await watchCards() }
        .task { await search.genres.load(api: model.api) }
        .reloadOnLibraryChange(model) { await search.genres.load(api: model.api, force: true) }
        .task {
            search.searches = { [weak model = self.model] in model?.ways.searches ?? [] }
            search.asking = { [weak model = self.model] in model?.canRequest ?? false }
            await model.ensureWays()
        }
        .task {
            search.onError = { [weak model = self.model] in model?.consume($0) ?? false }
            search.onOnline = { [weak model = self.model] in model?.noteOnline() }
            // a query set before the view appeared (demo mode)
            if search.result == nil && !search.query.isEmpty, let api = model.api {
                await search.run(search.query.trimmingCharacters(in: .whitespacesAndNewlines), api: api)
            }
        }
    }

    /// What restarts the watch of the cards: other cards or another state in
    /// the search's answer, a transfer begun or cancelled, the server lost or
    /// found, the app sent away or brought back.
    private struct CardWatch: Equatable {
        var cards: [SearchCardKey]
        var answered: [WayState?]
        var stamp: Int
        var unavailable: Bool
        var away: Bool
    }

    private var cardWatch: CardWatch {
        CardWatch(cards: search.waySections.flatMap { s in s.cards.map { SearchCardKey(addon: s.addon, ref: $0.ref) } },
                  answered: search.waySections.flatMap { $0.cards.map(\.state) },
                  stamp: model.wayStamp, unavailable: model.serverUnavailable, away: scenePhase == .background)
    }

    private func watchCards() async {
        guard !model.serverUnavailable, scenePhase != .background else { return }
        // a transfer just started or cancelled may not show yet: a few more rounds
        let fresh = model.wayStamp != settledStamp
        settledStamp = model.wayStamp
        await search.cards.watch(api: model.api, sections: search.waySections, settle: fresh && model.wayStamp > 0 ? 3 : 0)
    }

    @ViewBuilder private var content: some View {
        let q = search.query.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty {
            SearchBrowseView(scope: $search.scope, query: $search.query, recent: $search.recent,
                             tiles: search.genres.loaded ? search.genres.tiles : nil) { model.open($0) }
        } else if let error = search.error {
            EmptyStateView(title: L10n.searchFailed, message: error, systemImage: "icloud.slash") {
                if let api = model.api { Task { await search.run(q, api: api) } }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, Tokens.Spacing.s10)
        } else if let raw = search.result {
            let result = search.scope.narrow(raw)
            let found = search.scope.narrow(search.waySections)
            let asks = search.askSection(search.scope)
            if result.isEmpty && found.isEmpty && !asks.visible {
                if search.stillSearching {
                    LoadingView(inline: true)
                        .padding(.top, Tokens.Spacing.s10)
                } else {
                    EmptyStateView(systemImage: "magnifyingglass", title: L10n.searchNothing, message: L10n.searchNothingHint)
                        .padding(.top, Tokens.Spacing.s10)
                }
            } else {
                let sections = SearchModel.sections(result)
                // the library's own sections and, after them, what the addons found
                if let top = sections.first?.cards.first {
                    ShelfView(shelf: Shelf(id: "top", title: L10n.searchTop, cards: [top])) { model.open(Route.of($0)) }
                }
                ForEach(sections.filter { ["library", "artists", "albums"].contains($0.id) }, id: \.id) { s in
                    ShelfView(shelf: Shelf(id: s.id, title: s.title, cards: s.cards)) { model.open(Route.of($0)) }
                }
                if !result.songs.isEmpty { songs(result.songs) }
                ForEach(sections.filter { ["books", "audiobooks", "comics"].contains($0.id) }, id: \.id) { s in
                    ShelfView(shelf: Shelf(id: s.id, title: s.title, cards: s.cards)) { model.open(Route.of($0)) }
                }
                // after the library's results: what the addons found, under the heading each names
                ForEach(found) { section in
                    if !section.titles.isEmpty {
                        ShelfView(shelf: Shelf(id: "way-" + section.addon, title: section.label, cards: section.titles.map(\.card))) {
                            model.open(Route.of(wayCard: $0))
                        }
                    }
                    if !section.cards.isEmpty {
                        // one heading per addon: the shelf of its titles already has it
                        SearchCardsSection(model: model, cards: search.cards, section: section, heading: section.titles.isEmpty)
                    }
                }
                // a kid: what the library lacks, to ask a parent for
                if asks.visible { RequestSearchSection(model: model, answer: asks) }
            }
        } else {
            LoadingView(inline: true)
                .padding(.top, Tokens.Spacing.s10)
        }
    }

    private func songs(_ songs: [TrackDTO]) -> some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s3) {
            SectionHeader(L10n.sectionSongs)
            ForEach(songs) { t in
                SearchSongRow(song: t, model: model)
            }
        }
        .padding(.horizontal, Tokens.Spacing.gutter)
    }
}

/// An addon's cards in «Поиск», under its heading unless a shelf above them carries it:
/// one across on a phone, more where there is room.
struct SearchCardsSection: View {
    var model: AppModel
    var cards: CardStateModel
    var section: WaySearchSection
    var heading: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s3) {
            if heading { SectionHeader(section.label) }
            LazyVGrid(columns: Tokens.Card.columns(Tokens.Card.actionWidth), alignment: .leading, spacing: Tokens.Spacing.s4) {
                ForEach(section.cards) { card in
                    SearchCardView(title: card.title, detail: card.detail, poster: card.poster, art: .init(card.art),
                                   actionLabel: card.label, look: cards.look(addon: section.addon, card: card),
                                   onAction: { model.openCard(card, addon: section.addon) },
                                   onCancel: { model.cancelCard(card, addon: section.addon) },
                                   onOpen: { model.open(.of(libraryItem: $0, kind: $1)) })
                }
            }
            .disabled(model.serverUnavailable)
        }
        .padding(.horizontal, Tokens.Spacing.gutter)
    }
}

extension View {
    /// The search field takes what is typed or pasted as it is: an address is
    /// neither capitalised nor corrected.
    func searchTextAsTyped() -> some View {
        #if os(iOS)
        autocorrectionDisabled()
            .textInputAutocapitalization(.never)
        #else
        autocorrectionDisabled()
        #endif
    }
}

/// A song found by «Поиск»: a tap opens its album; «Ещё» and a long press /
/// right click open the song's menu (the row as in web Search.tsx).
struct SearchSongRow: View {
    var song: TrackDTO
    var model: AppModel

    /// The «Ещё» items.
    var menuItems: [SongMenuAction] {
        SongMenuAction.actions(for: model.shown(song), save: SongSaveState.of(trackId: song.id, center: model.downloadCenter))
    }

    var body: some View {
        // one implementation of a song row: the album opens on a tap (web search)
        TrackRow(track: song, number: 0, variant: .songs(.both), albumArtist: "", current: false, playing: false,
                 onPlay: { model.open(.album(song.albumId)) }) {
            SongMenu(song: song, model: model)
        }
        .contextMenu { SongMenuItems(song: song, model: model) }
    }
}
