import SwiftUI
import Testing
import VaultCore
@testable import VaultUI

/// The reader's panels and its «Аа» panel.
@MainActor
@Suite(.serialized) struct ReaderSnapshotTests {
    @Test func readerChrome() throws {
        let state = ReaderChromeState(title: "Крошечная книга", chapter: "Глава первая", fraction: 0.34, note: nil,
                                      theme: .paper, tocEnabled: true, page: 12, pages: 340, chapterLeft: 5, bookmarked: true, menuOpen: true)
        let menu = [ReaderMenuItem(title: L10n.contents, subtitle: state.chapterLeftText, symbol: "list.bullet", action: {}),
                    ReaderMenuItem(title: L10n.searchInBookMenu, symbol: "magnifyingglass", action: {}),
                    ReaderMenuItem(title: L10n.themesAndSettings, symbol: "textformat.size", action: {}),
                    ReaderMenuItem(title: L10n.removeBookmark, symbol: "bookmark.slash", action: {})]
        let view = ZStack {
            // over a solid page of the book's theme
            Color(hex: ReaderPrefs.Theme.paper.background)
            ReaderChrome(state: state, visible: true, menu: menu, actions: .init(), counter: state.pageText) {
                ReaderScrubber(fraction: 0.34, palette: ReaderPalette(.paper), current: state.pageText,
                               label: { ReaderChromeState.percentText($0) }, onScrub: { _ in }, onStep: { _ in })
            }
        }
        .frame(height: 640)
        try SnapshotSupport.snapshot("reader-chrome", view, width: 390)
        #expect(ReaderChromeState.percentText(0.34) == "34\u{00A0}%")
        #expect(ReaderChromeState.percentText(1.2) == "100\u{00A0}%")
        #expect(ReaderChromeState.percentText(nil) == "")
        #expect(state.pageText == "12 из 340")
        #expect(state.chapterLeftText == "Осталось 5 страниц в главе")
        #expect(L10n.chapterPagesLeft(1) == "Осталась 1 страница в главе")
        #expect(L10n.chapterPagesLeft(2) == "Осталось 2 страницы в главе")
        #expect(L10n.chapterPagesLeft(11) == "Осталось 11 страниц в главе")
        #expect(L10n.chapterPagesLeft(21) == "Осталась 21 страница в главе")
        #expect(L10n.chapterPagesLeft(0) == "Последняя страница главы")
    }

    /// The scale opened from the page counter: a bare line over «12 из 340», no capsule.
    @Test func readerScrubber() throws {
        let view = ReaderScrubber(fraction: 0.34, palette: ReaderPalette(.paper), current: "12 из 340",
                                  label: { ReaderChromeState.percentText($0) }, onScrub: { _ in }, onStep: { _ in })
            .frame(width: 258)
            .padding(Tokens.Spacing.s4)
            .background(Color(hex: ReaderPrefs.Theme.paper.background))
        try SnapshotSupport.snapshot("reader-scrubber", view, width: 290)
    }

    @Test func readerSettingsPanel() throws {
        let view = ReaderThemesPanel(prefs: ReaderPrefs(fontScale: 1.2, theme: .paper, font: .georgia), dark: false,
                                     onChange: { _ in }, onCustomize: {}, onClose: {})
            .background(Tokens.Colors.bgElevated)
        try SnapshotSupport.snapshot("reader-settings-panel", view, width: 390)
        #expect(ReaderThemesPanel.sizeText(1.2) == "120\u{00A0}%")
    }

    @Test func readerCustomizePanel() throws {
        let view = ReaderCustomizePanel(prefs: ReaderPrefs(font: .iowan, lineSpacing: .loose, bold: true), showColumns: true,
                                        compact: false) { _ in }
            .background(Tokens.Colors.bgElevated)
        try SnapshotSupport.snapshot("reader-customize-panel", view, width: 390)
    }
}
