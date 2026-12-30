import Foundation
import Testing
@testable import VaultCore

@Suite struct ComicPagingTests {
    @Test func comicFractionAndReopen() {
        let p = ComicPaging(count: 10, direction: .ltr)
        // the fraction counts the last page on screen (web ComicReader.tsx:132)
        #expect(p.fraction(lastShown: 4) == 0.5)
        #expect(p.fraction(lastShown: 9) == 1)
        // a finished volume reopens at its first page («1 / 10», index 0)
        #expect(p.startPage(progress: BookProgress(fraction: 1, locator: "page:10", finished: true)) == 0)
        #expect(p.startPage(progress: BookProgress(fraction: 0.5, locator: "page:5")) == 4)
        #expect(p.startPage(progress: BookProgress(fraction: 0.5, locator: "page:50")) == 9)
        #expect(p.startPage(progress: BookProgress(fraction: 0.5, locator: "epubcfi(/6/2!/4)")) == 0)
        #expect(p.startPage(progress: nil) == 0)
        var q = p
        q.page = 4
        #expect(q.locator == "page:5")
        #expect(q.fraction == 0.5)
        #expect(q.label == "5 / 10")
    }

    @Test func comicTapRtl() {
        var p = ComicPaging(count: 10, direction: .rtl, page: 3)
        // manga: the left third goes forward
        #expect(p.pageFor(tap: .left) == 4)
        #expect(p.pageFor(tap: .right) == 2)
        #expect(p.pageFor(tap: .center) == nil)
        // ← goes forward too; a swipe to the right (finger moves right) is forward
        #expect(p.pageFor(arrow: -1) == 4)
        #expect(p.pageFor(arrow: 1) == 2)
        #expect(p.pageFor(swipe: 80) == 4)
        #expect(p.pageFor(swipe: -80) == 2)
        p.direction = .ltr
        #expect(p.pageFor(tap: .right) == 4)
        #expect(p.pageFor(tap: .left) == 2)
        #expect(p.pageFor(arrow: 1) == 4)
        #expect(p.pageFor(swipe: -80) == 4)
        // nothing beyond the ends
        p.page = 9
        #expect(p.pageFor(tap: .right) == nil)
        #expect(p.atEnd)
        p.page = 0
        #expect(p.pageFor(tap: .left) == nil)
        #expect(!p.atEnd)
    }

    @Test func comicSpreadScreens() {
        var p = ComicPaging(count: 5, direction: .rtl, spread: true)
        // the cover alone, then pairs (web screensOf)
        #expect(p.screens == [[0], [1, 2], [3, 4]])
        #expect(p.step(1) == 1)
        p.page = 1
        #expect(p.shown == [1, 2])
        #expect(p.lastShown == 2)
        #expect(p.label == "2–3 / 5")
        #expect(p.fraction == 0.6)
        #expect(p.step(1) == 3)
        #expect(p.step(-1) == 0)
        // a page inside a spread snaps to the spread's first page
        #expect(p.page(sliderValue: p.sliderValue(page: 2)) == 1)
        // the ribbon and one-page mode show one page per screen
        p.mode = .ribbon
        #expect(p.screens.count == 5)
        p.mode = .paged
        p.spread = false
        #expect(p.screens == [[0], [1], [2], [3], [4]])
    }

    @Test func comicSliderReversed() {
        let rtl = ComicPaging(count: 10, direction: .rtl)
        // the slider runs right to left for manga: the first page is at the right end
        #expect(rtl.sliderValue(page: 0) == 10)
        #expect(rtl.sliderValue(page: 9) == 1)
        #expect(rtl.page(sliderValue: 10) == 0)
        #expect(rtl.page(sliderValue: 7) == 3)
        let ltr = ComicPaging(count: 10, direction: .ltr)
        #expect(ltr.sliderValue(page: 0) == 1)
        #expect(ltr.sliderValue(page: 9) == 10)
        #expect(ltr.page(sliderValue: 4) == 3)
        // out of range values are clamped
        #expect(ltr.page(sliderValue: 0) == 0)
        #expect(ltr.page(sliderValue: 99) == 9)
    }

    @Test func comicDirectionRemembered() {
        let d = UserDefaults(suiteName: UUID().uuidString)!
        // nothing chosen: the volume's own direction, manga by default
        #expect(ComicPaging.initialDirection(seriesId: 16, volumeDirection: "ltr", defaults: d) == .ltr)
        #expect(ComicPaging.initialDirection(seriesId: 16, volumeDirection: "rtl", defaults: d) == .rtl)
        #expect(ComicPaging.initialDirection(seriesId: 16, volumeDirection: "", defaults: d) == .rtl)
        ComicPaging.remember(.ltr, seriesId: 16, defaults: d)
        #expect(d.string(forKey: "vault.comic.dir.16") == "ltr") // gitleaks:allow
        #expect(ComicPaging.initialDirection(seriesId: 16, volumeDirection: "rtl", defaults: d) == .ltr)
        // per series
        #expect(ComicPaging.initialDirection(seriesId: 17, volumeDirection: "rtl", defaults: d) == .rtl)
        // the mode and the spread are remembered the web's way too
        #expect(ComicPaging.initialMode(seriesId: 16, defaults: d) == .paged)
        ComicPaging.remember(.ribbon, seriesId: 16, defaults: d)
        #expect(d.string(forKey: "vault.comic.view.16") == "ribbon")
        #expect(ComicPaging.initialMode(seriesId: 16, defaults: d) == .ribbon)
        #expect(!ComicPaging.spreadPreferred(defaults: d))
        ComicPaging.rememberSpread(true, defaults: d)
        #expect(d.string(forKey: "vault.comic.spread") == "two")
        #expect(ComicPaging.spreadPreferred(defaults: d))
    }

    @Test func comicPreloadsThreeAhead() {
        var p = ComicPaging(count: 10, direction: .rtl, page: 2)
        #expect(p.preloadPages == [3, 4, 5])
        p.page = 8
        #expect(p.preloadPages == [9])
        p.spread = true
        p.page = 1
        // after the last page on screen
        #expect(p.preloadPages == [3, 4, 5])
    }
}
