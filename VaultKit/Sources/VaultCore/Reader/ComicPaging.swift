import Foundation

/// The reading direction of a comic: right to left for manga.
public enum ComicDirection: String, Sendable, CaseIterable, Hashable {
    case rtl, ltr
}

/// «Постранично» (the page fits the screen) or «Лента» (one vertical ribbon,
/// for manhwa and webtoons).
public enum ComicMode: String, Sendable, CaseIterable, Hashable {
    case paged, ribbon
}

/// The page logic of the comic reader (web ComicReader.tsx, comicNav.ts):
/// the screens of a volume, page turns that follow the reading direction, the
/// page slider, the saved position and the remembered choices. Pages are
/// 0-based here; the locator is `page:N`, 1-based.
public struct ComicPaging: Sendable, Hashable {
    /// Pages loaded ahead of the screen.
    public static let preload = 3

    public var count: Int
    public var direction: ComicDirection
    /// Two pages side by side («Разворот»): the caller sets it only on a wide
    /// screen; the ribbon always shows one page per screen.
    public var spread: Bool
    public var mode: ComicMode
    /// The first page of the screen on show.
    public var page: Int

    public init(count: Int, direction: ComicDirection = .rtl, spread: Bool = false, mode: ComicMode = .paged, page: Int = 0) {
        self.count = max(0, count)
        self.direction = direction
        self.spread = spread
        self.mode = mode
        self.page = page
    }

    // MARK: screens

    /// Single pages, or the cover alone and then pairs (web screensOf).
    public var screens: [[Int]] {
        guard spread && mode == .paged else { return (0..<count).map { [$0] } }
        var out: [[Int]] = count > 0 ? [[0]] : []
        var i = 1
        while i < count {
            out.append(i + 1 < count ? [i, i + 1] : [i])
            i += 2
        }
        return out
    }

    public var screenIndex: Int {
        max(0, screens.firstIndex { $0.contains(page) } ?? 0)
    }

    /// The pages on screen.
    public var shown: [Int] {
        let s = screens
        return s.isEmpty ? [page] : s[min(screenIndex, s.count - 1)]
    }

    public var lastShown: Int { shown.last ?? page }

    /// The last page is on screen.
    public var atEnd: Bool { count > 0 && lastShown >= count - 1 }

    /// The first page of the screen `delta` screens away; nil past either end.
    public func step(_ delta: Int) -> Int? {
        let s = screens
        guard delta != 0, !s.isEmpty else { return nil }
        let next = screenIndex + delta
        guard next >= 0, next < s.count else { return nil }
        return s[next][0]
    }

    /// The first page of the screen that holds `page` (after a mode or spread change).
    public func snapped(_ page: Int) -> Int {
        let p = min(max(page, 0), max(0, count - 1))
        return screens.first { $0.contains(p) }?.first ?? p
    }

    // MARK: navigation

    /// A tap: the outer thirds turn following the direction (manga: the left
    /// third goes forward), the middle is nil (it shows the panels).
    public func pageFor(tap zone: ReaderTapZone) -> Int? {
        switch zone {
        case .center: nil
        case .left: step(direction == .rtl ? 1 : -1)
        case .right: step(direction == .rtl ? -1 : 1)
        }
    }

    /// ← (-1) or → (+1) on a keyboard: like a tap on that side.
    public func pageFor(arrow: Int) -> Int? {
        arrow < 0 ? pageFor(tap: .left) : arrow > 0 ? pageFor(tap: .right) : nil
    }

    /// A horizontal swipe of `dx` points: towards the reading direction is
    /// forward (manga: the finger moves right).
    public func pageFor(swipe dx: Double) -> Int? {
        guard dx != 0 else { return nil }
        let forward = direction == .rtl ? dx > 0 : dx < 0
        return step(forward ? 1 : -1)
    }

    /// The slider's value for a page, 1…count from left to right: reversed
    /// for manga, so the first page is at the right end.
    public func sliderValue(page: Int) -> Int {
        direction == .rtl ? count - page : page + 1
    }

    /// The page for a slider value: the first page of the screen holding it.
    public func page(sliderValue: Int) -> Int {
        let v = min(max(sliderValue, 1), max(1, count))
        return snapped(direction == .rtl ? count - v : v - 1)
    }

    // MARK: position

    /// `(lastShown + 1) / count` (web ComicReader.tsx:132).
    public func fraction(lastShown: Int) -> Double {
        count > 0 ? Double(lastShown + 1) / Double(count) : 0
    }

    public var fraction: Double { fraction(lastShown: lastShown) }

    /// `page:N` of the screen's first page.
    public var locator: String { Locator.page(page + 1) }

    /// Where a volume opens: the saved `page:N`, clamped; a finished volume
    /// (or no position) opens at the first page, index 0.
    public func startPage(progress: BookProgress?) -> Int {
        guard count > 0, let progress, !progress.finished, let locator = progress.locator,
              let n = Locator.parsePage(locator) else { return 0 }
        return min(n - 1, count - 1)
    }

    /// The pages after the screen to load ahead.
    public var preloadPages: [Int] {
        let from = lastShown + 1
        let to = min(count - 1, lastShown + Self.preload)
        return from <= to ? Array(from...to) : []
    }

    /// «12 / 180», or «12–13 / 180» for a spread.
    public var label: String {
        let s = shown
        if s.count > 1, let first = s.first, let last = s.last { return "\(first + 1)–\(last + 1) / \(count)" }
        return "\(page + 1) / \(count)"
    }

    // MARK: remembered choices (the web's localStorage keys, in the injected defaults)

    public static func directionKey(seriesId: Int64) -> String { "vault.comic.dir.\(seriesId)" }
    public static func modeKey(seriesId: Int64) -> String { "vault.comic.view.\(seriesId)" }
    public static let spreadKey = "vault.comic.spread"

    /// The direction chosen for the series, else the volume's own (manga: right to left).
    public static func initialDirection(seriesId: Int64, volumeDirection: String, defaults: UserDefaults) -> ComicDirection {
        if let saved = defaults.string(forKey: directionKey(seriesId: seriesId)).flatMap(ComicDirection.init(rawValue:)) {
            return saved
        }
        return volumeDirection == "ltr" ? .ltr : .rtl
    }

    public static func remember(_ direction: ComicDirection, seriesId: Int64, defaults: UserDefaults) {
        defaults.set(direction.rawValue, forKey: directionKey(seriesId: seriesId))
    }

    public static func initialMode(seriesId: Int64, defaults: UserDefaults) -> ComicMode {
        defaults.string(forKey: modeKey(seriesId: seriesId)) == ComicMode.ribbon.rawValue ? .ribbon : .paged
    }

    public static func remember(_ mode: ComicMode, seriesId: Int64, defaults: UserDefaults) {
        defaults.set(mode.rawValue, forKey: modeKey(seriesId: seriesId))
    }

    /// «Разворот» chosen (for every series, like the web).
    public static func spreadPreferred(defaults: UserDefaults) -> Bool {
        defaults.string(forKey: spreadKey) == "two"
    }

    public static func rememberSpread(_ two: Bool, defaults: UserDefaults) {
        defaults.set(two ? "two" : "one", forKey: spreadKey)
    }
}
