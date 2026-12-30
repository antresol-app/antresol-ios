import Foundation
import SwiftUI
import Synchronization
import Testing
import VaultCore
@testable import VaultUI

/// Waits for a condition a background task will make true. Up to `timeout`: long, since a busy Mac
/// takes seconds where an idle one takes milliseconds, and a test that passes never waits it out.
@MainActor @discardableResult
func eventually(_ timeout: Duration = .seconds(15), _ condition: @MainActor () async -> Bool) async -> Bool {
    let end = ContinuousClock.now + timeout
    while await !condition() {
        if ContinuousClock.now > end { return false }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return true
}

private func idleClient() -> APIClient {
    APIClient(resolver: AddressResolver(addresses: [URL(string: "http://ways.test:8420")!], probe: { _ in nil }), token: "t")
}

private nonisolated let alphaWay = AddonWay(id: "w1", label: "Смотреть здесь", icon: .globe, role: .watch, episodes: true)
private nonisolated let alpha = WayEntry(addon: "alpha", way: alphaWay)
private let movie = WaySubject(target: WayTarget(kind: "movie", tmdbId: 603), title: "Матрица", inLibrary: false)

/// The catalog the app keeps for a sign-in.
@MainActor
@Suite struct WayCatalogTests {
    private nonisolated static let info = AppInfo(ways: [alphaWay], search: .init(label: "Найти и смотреть"))

    @Test func asksOnceForOneClientAndAgainForAnother() async {
        let asked = Mutex(0)
        let catalog = WayCatalog()
        catalog.discover = { _ in
            asked.withLock { $0 += 1 }
            return [AddonApp(id: "alpha", info: AppInfo(ways: [alphaWay]))]
        }
        let one = idleClient()
        await catalog.ensure(api: one, enabled: true)
        await catalog.ensure(api: one, enabled: true)
        #expect(asked.withLock { $0 } == 1)
        #expect(catalog.ways(kind: "movie", inLibrary: false).map(\.id) == ["alpha/w1"])
        // another profile or server: what was loaded is not theirs
        await catalog.ensure(api: idleClient(), enabled: true)
        #expect(asked.withLock { $0 } == 2)
    }

    @Test func refreshAsksAgainAndResetForgets() async {
        let asked = Mutex(0)
        let catalog = WayCatalog()
        catalog.discover = { _ in
            asked.withLock { $0 += 1 }
            return [AddonApp(id: "alpha", info: AppInfo(ways: [alphaWay]))]
        }
        let api = idleClient()
        await catalog.ensure(api: api, enabled: true)
        await catalog.refresh(api: api, enabled: true)
        #expect(asked.withLock { $0 } == 2)
        catalog.reset()
        #expect(catalog.catalog.isEmpty)
        await catalog.ensure(api: api, enabled: true)
        #expect(asked.withLock { $0 } == 3)
    }

    @Test func aKidOrNoClientHasNothingAndAsksNothing() async {
        let asked = Mutex(0)
        let catalog = WayCatalog()
        catalog.discover = { _ in
            asked.withLock { $0 += 1 }
            return [AddonApp(id: "alpha", info: Self.info)]
        }
        await catalog.ensure(api: idleClient(), enabled: false)
        await catalog.ensure(api: nil, enabled: true)
        #expect(asked.withLock { $0 } == 0 && catalog.catalog.isEmpty)
        // a profile that had ways and became a kid's loses them
        await catalog.ensure(api: idleClient(), enabled: true)
        #expect(!catalog.catalog.isEmpty)
        await catalog.ensure(api: idleClient(), enabled: false)
        #expect(catalog.catalog.isEmpty)
    }

    @Test func aSilentServerIsNotCachedAsNone() async {
        let answers = Mutex<[[AddonApp]?]>([nil, [AddonApp(id: "alpha", info: Self.info)]])
        let catalog = WayCatalog()
        catalog.discover = { _ in answers.withLock { $0.removeFirst() } }
        let api = idleClient()
        await catalog.ensure(api: api, enabled: true)
        #expect(catalog.catalog.isEmpty)
        // the next screen asks again, and now the server answers
        await catalog.ensure(api: api, enabled: true)
        #expect(catalog.catalog.searches.map(\.addon) == ["alpha"])
    }
}

/// The step-by-step choice.
@MainActor
@Suite struct WayPickerModelTests {
    private func picker(fetch: @escaping WayPickerModel.Fetch, run: @escaping WayPickerModel.Run = { _ in .played }) -> WayPickerModel {
        WayPickerModel(entry: alpha, subject: movie, fetch: fetch, run: run, describe: { ($0 as? APIError)?.message ?? "?" })
    }

    @Test func chainsStepsWithTheChosenRefAndGoesBack() async {
        let calls = Mutex<[WayCall]>([])
        let p = picker { call in
            calls.withLock { $0.append(call) }
            switch call.ref {
            case nil: return WayStep(title: "Источник", rows: [WayRow(ref: "s1", label: "Один", final: false)])
            case "s1": return WayStep(title: "Озвучка", rows: [WayRow(ref: "v1", label: "Дубляж", current: true, final: true)])
            default: return WayStep()
            }
        }
        await p.start()
        #expect(p.title == "Источник" && !p.canGoBack)
        await p.choose(p.current!.rows[0])
        #expect(p.title == "Озвучка" && p.canGoBack && p.steps.count == 2)
        p.back()
        #expect(p.title == "Источник" && !p.canGoBack)
        // the first step has no ref; the next carries the row's; the way and the title go with every call
        #expect(calls.withLock { $0.map(\.ref) } == [nil, "s1"])
        #expect(calls.withLock { $0.allSatisfy { $0.way == "w1" && $0.target == movie.target } })
    }

    @Test func aFinalRowRunsTheWayAndReportsWhatItCameTo() async {
        let ran = Mutex<[String]>([])
        let p = picker(fetch: { _ in WayStep(rows: [WayRow(ref: "f1", label: "1080p")]) }, run: { ref in
            ran.withLock { $0.append(ref) }
            return .done("Загрузка началась")
        })
        await p.start()
        let outcome = await p.choose(p.current!.rows[0])
        #expect(outcome == .done("Загрузка началась") && ran.withLock { $0 } == ["f1"])
        #expect(p.running == nil && p.failure == nil)
    }

    @Test func aFailedRunStaysInTheSheetWithItsWords() async {
        let p = picker(fetch: { _ in WayStep(rows: [WayRow(ref: "f1", label: "1080p")]) }, run: { _ in .failed("Источник недоступен") })
        await p.start()
        await p.choose(p.current!.rows[0])
        #expect(p.failure == "Источник недоступен" && p.current != nil)
    }

    @Test func aStepThatFailsCanBeAskedAgain() async {
        let attempts = Mutex(0)
        let p = picker { _ in
            if attempts.withLock({ $0 += 1; return $0 }) == 1 { throw APIError.server(status: 502, message: "Источник не отвечает") }
            return WayStep(rows: [WayRow(ref: "f1", label: "1080p")])
        }
        await p.start()
        #expect(p.failure == "Источник не отвечает" && p.current == nil && !p.loading)
        await p.retry()
        #expect(p.failure == nil && p.current?.rows.count == 1)
    }

    @Test func aWayThatIsGoneSaysSoOnce() async {
        let gone = Mutex(0)
        let p = picker { _ in throw APIError.notFound("Способ больше недоступен") }
        p.onGone = { gone.withLock { $0 += 1 } }
        await p.start()
        #expect(p.isGone && p.failure == "Способ больше недоступен" && gone.withLock { $0 } == 1)
    }

    @Test func closingTheSheetDropsTheAnswerStillOnItsWay() async {
        let release = AsyncGate()
        let p = picker { call in
            if call.ref == "s1" { await release.wait() }
            return call.ref == nil ? WayStep(title: "Первый", rows: [WayRow(ref: "s1", label: "Дальше", final: false)]) : WayStep(title: "Второй")
        }
        await p.start()
        let row = p.current!.rows[0]
        let next = Task { await p.choose(row) }
        #expect(await eventually { p.loading })
        // closing the sheet while the next list is on its way: the answer lands nowhere
        p.close()
        await release.open()
        _ = await next.value
        #expect(p.steps.count == 1 && p.title == "Первый")
    }

    @Test func emptyStepKeepsItsOwnWords() async {
        let p = picker { _ in WayStep(rows: [], empty: "Ничего не нашлось по этому запросу") }
        await p.start()
        #expect(p.current?.rows.isEmpty == true && p.current?.empty == "Ничего не нашлось по этому запросу")
        // a step without a title is named by the way's own words
        #expect(p.title == "Смотреть здесь")
    }
}

/// A one-shot gate for a test's fake server.
actor AsyncGate {
    private var opened = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if opened { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        opened = true
        waiters.forEach { $0.resume() }
        waiters = []
    }
}

/// The rings of the «keep» ways.
@MainActor
@Suite struct WayStateModelTests {
    private let keep = WayEntry(addon: "alpha", way: AddonWay(id: "w2", label: "Взять", icon: .download, role: .keep, scope: .outside))
    private let target = WayTarget(kind: "movie", tmdbId: 603)

    @Test func pollsEveryFiveSecondsWhileActiveAndStopsWhenIdle() async {
        let answers = Mutex<[WayState]>([WayState(active: true, fraction: 0.2, text: "Скачано 20%", cancel: true),
                                         WayState(active: true, fraction: 0.6, text: "Скачано 60%", cancel: true),
                                         .idle])
        let seen = Mutex<[Double?]>([])
        let slept = Mutex<[Duration]>([])
        let model = WayStateModel(ask: { _, _ in
            let s = answers.withLock { $0.isEmpty ? WayState.idle : $0.removeFirst() }
            seen.withLock { $0.append(s.fraction) }
            return ["w2": s]
        })
        model.sleep = { d in slept.withLock { $0.append(d) } }
        await model.watch(api: nil, entries: [keep], target: target)
        #expect(seen.withLock { $0 } == [0.2, 0.6, nil])
        #expect(slept.withLock { $0 } == [.seconds(5), .seconds(5)])
        #expect(model.look(keep) == nil)
    }

    @Test func theRingReadsWhatTheAddonSaid() async {
        let model = WayStateModel(ask: { _, _ in ["w2": WayState(active: true, fraction: 0.4, text: "Скачано 40%", cancel: true)] })
        await model.refresh(api: nil, entries: [keep], target: target)
        #expect(model.look(keep) == WayProgressLook(WayState(active: true, fraction: 0.4, text: "Скачано 40%", cancel: true)))
        #expect(model.look(keep)?.cancellable == true && model.look(keep)?.text == "Скачано 40%")
    }

    @Test func aWayThatJustStartedMayNotShowYet() async {
        let asked = Mutex(0)
        let model = WayStateModel(ask: { _, _ in
            asked.withLock { $0 += 1 }
            return [:]
        })
        model.sleep = { _ in }
        await model.watch(api: nil, entries: [keep], target: target, settle: 2)
        #expect(asked.withLock { $0 } == 3)
        asked.withLock { $0 = 0 }
        await model.watch(api: nil, entries: [keep], target: target)
        #expect(asked.withLock { $0 } == 1)
    }

    @Test func anAddonThatDoesNotAnswerKeepsItsLastWord() async {
        let fail = Mutex(false)
        let model = WayStateModel(ask: { _, _ in
            if fail.withLock({ $0 }) { throw APIError.offline }
            return ["w2": WayState(active: true, fraction: 0.5)]
        })
        await model.refresh(api: nil, entries: [keep], target: target)
        fail.withLock { $0 = true }
        await model.refresh(api: nil, entries: [keep], target: target)
        #expect(model.look(keep)?.fraction == 0.5)
    }

    @Test func noKeepWaysAskNothing() async {
        let asked = Mutex(0)
        let model = WayStateModel(ask: { _, _ in
            asked.withLock { $0 += 1 }
            return [:]
        })
        await model.watch(api: nil, entries: [], target: target)
        #expect(asked.withLock { $0 } == 0)
    }
}

/// The addons' results in «Поиск».
@MainActor
@Suite struct WaySearchTests {
    private func title(_ id: Int64, _ name: String, kind: String = "movie", library: Int64? = nil) -> WayTitle {
        WayTitle(kind: kind, tmdbId: id, title: name, inLibrary: library != nil, libraryItemId: library)
    }

    @Test func sectionsFollowTheCatalogOrderAndSkipEmptyOrFailedAddons() async {
        let search = SearchModel()
        search.searches = {
            [AddonCatalog.Search(addon: "alpha", label: "Найти и смотреть"), AddonCatalog.Search(addon: "beta", label: "Другой поиск"),
             AddonCatalog.Search(addon: "gamma", label: "Ничего"), AddonCatalog.Search(addon: "delta", label: "Сломан")]
        }
        search.askAddon = { _, addon, _, _ in
            switch addon {
            case "alpha": return WaySearchResult(titles: [WayTitle(kind: "movie", tmdbId: 1, title: "Один")])
            case "beta": return WaySearchResult(titles: [WayTitle(kind: "series", tmdbId: 2, title: "Два")])
            case "gamma": return WaySearchResult()
            default: throw APIError.server(status: 502, message: "нет")
            }
        }
        search.startWays("запрос", api: idleClient())
        #expect(await eventually { search.waySections.count == 2 })
        #expect(search.waySections.map(\.label) == ["Найти и смотреть", "Другой поиск"])
        #expect(search.waySections.map(\.addon) == ["alpha", "beta"])
    }

    @Test func noAddonsThatSearchMeansNoSections() async {
        let search = SearchModel()
        let asked = Mutex(0)
        search.askAddon = { _, _, _, _ in
            asked.withLock { $0 += 1 }
            return WaySearchResult()
        }
        search.startWays("запрос", api: idleClient())
        #expect(search.waySections.isEmpty && asked.withLock { $0 } == 0)
    }

    @Test func aClearedQueryClearsTheSections() async {
        let search = SearchModel()
        search.searches = { [AddonCatalog.Search(addon: "alpha", label: "Найти")] }
        search.askAddon = { _, _, _, _ in WaySearchResult(titles: [WayTitle(kind: "movie", tmdbId: 1, title: "Один")]) }
        search.startWays("запрос", api: idleClient())
        #expect(await eventually { !search.waySections.isEmpty })
        search.query = ""
        search.changed(api: idleClient())
        #expect(search.waySections.isEmpty)
    }

    @Test func scopeKeepsTheKindsItLooksThrough() {
        let sections = [WaySearchSection(addon: "alpha", label: "Найти", titles: [title(1, "Ф"), title(2, "С", kind: "series")])]
        #expect(SearchScope.all.narrow(sections).first?.titles.count == 2)
        #expect(SearchScope.movies.narrow(sections).first?.titles.map(\.title) == ["Ф"])
        #expect(SearchScope.series.narrow(sections).first?.titles.map(\.title) == ["С"])
        #expect(SearchScope.music.narrow(sections).isEmpty && SearchScope.books.narrow(sections).isEmpty)
    }

    @Test func aTitleInTheLibraryOpensItsPageAndAnyOtherTheTitleCard() {
        let inLibrary = title(603, "Матрица", library: 42).card
        let outside = title(604, "Матрица: Перезагрузка").card
        #expect(inLibrary.id == 42 && inLibrary.inLibrary && Route.of(wayCard: inLibrary) == .item(42))
        #expect(outside.id == -604 && !outside.inLibrary && Route.of(wayCard: outside) == .title(kind: "movie", tmdbId: 604))
        // two titles with one TMDB id (a film and a series) are two cards of a shelf
        #expect(title(7, "Ф").card.shelfKey != title(7, "С", kind: "series").card.shelfKey)
    }
}

/// The action row's ways and the trailers.
@MainActor
@Suite struct WayBarTests {
    private let second = WayEntry(addon: "beta", way: AddonWay(id: "b1", label: "Ещё", role: .watch))

    @Test func aBarWithoutWaysIsEmpty() {
        #expect(WayBar(watch: [], keep: []).isEmpty)
    }

    // The main button runs the way the profile picked for the title; one that is gone from the catalog,
    // or none picked, is the first to watch.
    @Test func theMainButtonRunsThePickedWayElseTheFirst() {
        #expect(WayBar(watch: [alpha, second], keep: [], remembered: "beta/b1").current == second)
        #expect(WayBar(watch: [alpha, second], keep: [], remembered: "gone/x").current == alpha)
        #expect(WayBar(watch: [alpha, second], keep: []).current == alpha)
        #expect(WayBar(watch: [], keep: []).current == nil)
    }

    // «Озвучка и качество…» says which way it is for only where several ways exist.
    @Test func theChoiceRowNamesItsWayOnlyAmongSeveral() {
        #expect(WayMenuItems.chooseLabel(alpha, among: 1) == L10n.wayAudioQuality)
        #expect(WayMenuItems.chooseLabel(alpha, among: 2) == L10n.wayAudioQuality + " · " + alpha.way.label)
        #expect(L10n.wayAudioQuality == "Озвучка и качество…")
    }

    @Test func aTapChoosesForAKeepWayAndRunsAtOnceForAWatchWay() {
        let keep = WayEntry(addon: "alpha", way: AddonWay(id: "w2", label: "Взять", icon: .download, role: .keep, scope: .outside))
        let seen = Mutex<[String]>([])
        let bar = WayBar(watch: [alpha], keep: [keep], run: { entry, choose in seen.withLock { $0.append("\(entry.id):\(choose)") } })
        bar.tap(alpha)
        bar.tap(keep)
        #expect(seen.withLock { $0 } == ["alpha/w1:false", "alpha/w2:true"])
    }

    #if os(macOS)
    /// The action row of a title the library lacks (the split «Смотреть ▾», «+», «Трейлер», a «keep» ring) as the
    /// layout sizes it for `width` points: it never needs more (no overflow on an iPhone SE, 320 pt less the
    /// page's margins), and gives the round buttons a second line where one line is too tight.
    private func rowSize(width: CGFloat) -> CGSize {
        let item = ItemDetail(title: TitleInfo(tmdbId: 603, kind: "movie", title: "Матрица", year: 1999))
        let keep = WayEntry(addon: "alpha", way: AddonWay(id: "w2", label: "Взять", icon: .download, role: .keep, scope: .outside))
        let bar = WayBar(watch: [alpha, second], keep: [keep])
        let row = ActionBar(state: ActionBarState(item: item, offline: false), inWatchlist: false,
                            trailers: [Trailer(name: "T", key: "k")], ways: bar)
            .environment(\.flatGlass, true)
        return NSHostingController(rootView: row).sizeThatFits(in: CGSize(width: width, height: 2000))
    }

    @Test func theActionRowFitsAnIPhoneSEAndAWidePhone() {
        let margins = 2 * Tokens.Spacing.gutter
        let narrow = rowSize(width: 320 - margins)
        #expect(narrow.width <= 320 - margins, "the row needs \(narrow.width) pt in \(320 - margins)")
        let wide = rowSize(width: 430 - margins)
        #expect(wide.width <= 430 - margins)
        // a row that fits stays one line; a narrow one wraps its round buttons under the main button
        #expect(narrow.height >= wide.height)
    }
    #endif

    @Test func iconsFallBackToPlayAndKeepToDownload() {
        #expect(WayIcon.systemImage(.play, role: .watch) == "play.fill" && WayIcon.systemImage(.play, role: .keep) == "arrow.down.circle")
        #expect(WayIcon.systemImage(.globe, role: .watch) == "globe" && WayIcon.systemImage(.list, role: .watch) == "list.bullet")
    }

    @Test func aTitleTheLibraryLacksHasNoMoreMenuAndNoPlay() {
        let item = ItemDetail(title: TitleInfo(tmdbId: 603, kind: "movie", title: "Матрица", year: 1999))
        let state = ActionBarState(item: item, offline: false)
        #expect(!state.showsMore && !state.showsPlay && !state.showsWatchlist && !state.showsToDevice)
        #expect(item.id == 0 && item.tmdbId == 603 && item.card.inLibrary == false)
    }

    @Test func theTrailersAreTheBestFew() {
        let all = (1...5).map { Trailer(name: "T\($0)", key: "k\($0)") }
        #expect(ActionBar.shownTrailers(all).map(\.key) == ["k1", "k2", "k3"])
        #expect(ActionBar.shownTrailers(Array(all.prefix(2))).count == 2 && ActionBar.shownTrailers([]).isEmpty)
    }

    @Test func aSeriesTheLibraryLacksListsTheGuideOrTheSeasonCounts() {
        let item = ItemDetail(title: TitleInfo(tmdbId: 1396, kind: "series", title: "Сериал"))
        let counts = [TitleInfo.Season(number: 1, episodes: 3), TitleInfo.Season(number: 2, episodes: 2)]
        let fromCounts = ItemDetailView.episodeSeasons(item, guide: nil, counts: counts, today: "2026-11-20")
        #expect(fromCounts.map(\.number) == [1, 2] && fromCounts.map(\.episodes.count) == [3, 2])
        #expect(fromCounts.flatMap(\.episodes).allSatisfy { !$0.playable })
        let guide = TitleEpisodes(episodes: [.init(season: 1, number: 1, name: "Пилот", airDate: "2008-01-20"),
                                             .init(season: 1, number: 2, name: "Скоро", airDate: "2027-01-01")])
        let fromGuide = ItemDetailView.episodeSeasons(item, guide: guide, counts: counts, today: "2026-11-20")
        #expect(fromGuide.flatMap(\.episodes).map(\.state) == [.missing, .upcoming])
        // a library series ignores the counts
        let library = ItemDetail(card: Card(id: 5, kind: "series", title: "С"))
        #expect(ItemDetailView.episodeSeasons(library, guide: nil, counts: counts, today: "2026-11-20").isEmpty)
    }
}

/// The way each title's main button runs.
@MainActor
@Suite struct WayDefaultsTests {
    private func store() -> WayDefaults { WayDefaults(defaults: UserDefaults(suiteName: UUID().uuidString)!) }

    @Test func aPickIsPerTitleAndTheLastOneWins() {
        let d = store()
        #expect(d.id(kind: "movie", tmdbId: 1) == nil)
        d.remember("alpha/w1", kind: "movie", tmdbId: 1)
        d.remember("beta/b1", kind: "series", tmdbId: 1)
        #expect(d.id(kind: "movie", tmdbId: 1) == "alpha/w1" && d.id(kind: "series", tmdbId: 1) == "beta/b1")
        d.remember("beta/b1", kind: "movie", tmdbId: 1)
        #expect(d.id(kind: "movie", tmdbId: 1) == "beta/b1" && d.picks.count == 2)
        // 1 is not 11
        #expect(d.id(kind: "movie", tmdbId: 11) == nil)
    }

    @Test func onlyTheNewestPicksAreKept() {
        let d = store()
        for n in 1...(WayDefaults.limit + 5) { d.remember("a/w", kind: "movie", tmdbId: Int64(n)) }
        #expect(d.picks.count == WayDefaults.limit)
        #expect(d.id(kind: "movie", tmdbId: 1) == nil && d.id(kind: "movie", tmdbId: Int64(WayDefaults.limit + 5)) == "a/w")
    }

    @Test func picksSurviveALaunch() {
        let suite = UserDefaults(suiteName: UUID().uuidString)!
        WayDefaults(defaults: suite).remember("a/w", kind: "movie", tmdbId: 9)
        #expect(WayDefaults(defaults: suite).id(kind: "movie", tmdbId: 9) == "a/w")
    }
}
