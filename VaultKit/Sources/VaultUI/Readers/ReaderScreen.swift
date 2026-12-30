import SwiftUI
import VaultCore
import VaultReaderWeb

/// The full-screen reader (music keeps playing). EPUB, FB2, MOBI and AZW3
/// open in foliate, PDF in PDFKit on the night page, comic volumes in the
/// page viewer; DJVU offers the web page instead.
struct ReaderScreen: View {
    @Bindable var reader: ReaderModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    /// A phone-width window: the bundle's own rule (max-width 699px) for
    /// ragged text and one column.
    @State private var compact = false
    /// The «Темы и настройки» panel's height (its sheet's detent).
    @State private var settingsHeight = Tokens.Control.readerSettingsHeight
    /// The Mac window is full screen (no window buttons to keep clear of).
    @State private var isFullScreen = false
    /// How far the failure's ✕ starts to clear an iPad window's controls.
    @State private var windowControls: CGFloat = 0

    private var theme: ReaderPrefs.Theme { reader.pageTheme }
    private var page: Color { reader.engine == .comic ? Tokens.Colors.stage : Color(hex: theme.background) }

    var body: some View {
        ZStack {
            page.ignoresSafeArea()
            content
                // VoiceOver: the shell hides while reading; this brings it and the menu back
                .accessibilityAction(named: L10n.showMenu) {
                    reader.showChrome()
                    reader.menuOpen = true
                }
            if reader.panels != .none {
                shell
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width < Tokens.Reader.wideWidth } action: { compact = $0 }
        .onAppear {
            reader.systemDark = SystemAppearance.isDark
            reader.keepsChrome = voiceOver
        }
        .onChange(of: voiceOver) { _, on in reader.keepsChrome = on }
        #if os(macOS)
        .onReceive(DistributedNotificationCenter.default().publisher(for: SystemAppearance.changed)) { _ in
            reader.systemDark = SystemAppearance.isDark
        }
        // Esc: the menu first, then the book (sheets close themselves)
        .onExitCommand { if !reader.escape() { reader.close() } }
        #endif
        .tracksMacFullScreen($isFullScreen)
        .onKeyPress(.escape) { reader.escape() ? .handled : .ignored }
        // VoiceOver's escape (two-finger Z): the menu, then the book
        .accessibilityAction(.escape) { if !reader.escape() { reader.close() } }
        .sheet(item: $reader.sheet) { sheet in
            sheetView(sheet)
                .preferredColorScheme(.dark)
                .tint(Tokens.Colors.accent)
        }
        .task {
            if reader.book == nil { await reader.load() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { reader.flushProgress() }
            // Dark Mode is switched from Control Center or Settings, which
            // passes through inactive: re-read it on the way back
            if phase == .active { reader.systemDark = SystemAppearance.isDark }
        }
        #if os(iOS)
        // the status bar reads on the page's colour (dark text on «Оригинал» and «Бумага»)
        .preferredColorScheme(ReaderPalette(reader.chromeTheme).scheme)
        .statusBarHidden(!reader.chromeVisible)
        .persistentSystemOverlays(reader.chromeVisible ? .automatic : .hidden)
        #endif
    }


    @ViewBuilder private var content: some View {
        switch reader.status {
        case .unsupported(let info):
            message(title: info.title, text: info.text)
        case .failed(let text):
            message(title: reader.failureTitle, text: text, retry: reader.canRetry)
        case .loading, .ready:
            switch reader.engine {
            case .pdf?:
                pdf
            case .comic?:
                if let comic = reader.comic {
                    ComicReaderView(reader: reader, comic: comic)
                } else {
                    LoadingView(label: L10n.openingVolume, captionAfter: .seconds(1))
                }
            case .foliate?, nil:
                foliate
            }
        }
    }

    @ViewBuilder private var pdf: some View {
        ZStack {
            if let file = reader.pdfFile {
                PDFReaderView(url: file.url, startPage: { reader.pdfStartPage(total: $0) },
                              onOpened: { reader.pdfOpened(total: $0) },
                              onFailed: { reader.pdfFailed() },
                              onShown: { reader.pdfShown(page: $0, total: $1, atEnd: $2) },
                              onTap: { reader.toggleChrome() },
                              onControl: { reader.pdfControl = $0 })
                    .ignoresSafeArea()
            }
            if reader.status == .loading {
                if let p = reader.downloadProgress, p > 0 {
                    ProgressView(value: p)
                        .tint(Tokens.Colors.accent)
                        .frame(maxWidth: Tokens.Control.progressWidth)
                        .accessibilityLabel(L10n.openingDocument)
                        .accessibilityValue(ReaderChromeState.percentText(p))
                } else {
                    LoadingView(label: L10n.openingDocument, captionAfter: .seconds(1))
                }
            }
        }
    }

    @ViewBuilder private var foliate: some View {
            ZStack {
                if reader.book != nil {
                    EpubReaderView(source: reader.services.source, background: page, language: L10n.interfaceLanguage,
                                   onMessage: { reader.handle($0) },
                                   onBookError: { reader.bookFailed($0) },
                                   onExternalLink: { openURL($0) },
                                   onControl: { reader.control = $0 })
                        .ignoresSafeArea()
                }
                if reader.status == .loading {
                    LoadingView(label: L10n.openingBook, captionAfter: .seconds(1), color: Color(hex: theme.foreground))
                }
            }
            .overlay { textMenu }
    }

    /// «Выделить» / «Заметка» over the selected text or a tapped highlight:
    /// above it, or below when it is near the top.
    @ViewBuilder private var textMenu: some View {
        if let menu = reader.textMenu {
            GeometryReader { geo in
                let r = menu.rect
                let above = r.y > Tokens.Control.textMenuAbove
                let y = above ? r.y - Tokens.Spacing.s8 : r.y + r.height + Tokens.Spacing.s8
                let edge = Tokens.Control.textMenuInset
                let x = min(max(r.x + r.width / 2, edge), max(edge, geo.size.width - edge))
                TextMenuBar(current: { if case .highlight(let a, _) = menu { return a.highlightColor } else { return nil } }(),
                            removable: { if case .highlight = menu { return true } else { return false } }(),
                            onColor: { reader.highlight($0) },
                            onNote: { reader.noteFromMenu() },
                            onRemove: { if case .highlight(let a, _) = menu { reader.removeAnnotation(a) } })
                    .position(x: x, y: y)
            }
            .ignoresSafeArea()
        }
    }

    /// The error and «not here» screens: the message, ✕ to leave, and
    /// «Повторить» when it can help.
    private func message(title: String, text: String, retry: Bool = false) -> some View {
        VStack(spacing: Tokens.Spacing.s3) {
            Image(systemName: "book")
                .font(Tokens.Typography.heroSymbol)
                .foregroundStyle(Tokens.Colors.label2)
            Text(title)
                .font(Tokens.Typography.section)
            Text(text)
                .font(Tokens.Typography.body)
                .foregroundStyle(Tokens.Colors.label2)
                .multilineTextAlignment(.center)
            if retry {
                ActionButton(L10n.retry, role: .primary, size: .compact) { reader.retry() }
                    .padding(.top, Tokens.Spacing.s2)
            }
        }
        .foregroundStyle(Tokens.Colors.label)
        .padding(Tokens.Spacing.s6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // the book's ✕ where the reader's chrome has it
        .overlay(alignment: .topLeading) {
            HStack(spacing: 0) {
                IconButton(systemImage: "xmark", label: L10n.close, size: .compact) { reader.close() }
                Spacer(minLength: 0)
            }
            .clearsWindowControls($windowControls)
            .padding(Tokens.Spacing.s4)
            .padding(.top, MacTitlebar.clearance(fullScreen: isFullScreen))
        }
        .background(Tokens.Colors.bg.ignoresSafeArea())
    }

    // MARK: shell

    private var shell: some View {
        let comic = reader.engine == .comic ? reader.comic : nil
        let state = reader.chromeState
        let actions = ReaderChromeActions(
            onClose: { reader.close() }, onMenu: { reader.menuOpen.toggle() },
            onDismissMenu: { reader.menuOpen = false },
            onStep: { $0 > 0 ? reader.next() : reader.previous() },
            onNextVolume: comic.flatMap { c in c.showsNext && c.paging.mode == .paged ? { reader.openNextVolume() } : nil },
            onScrubberOpen: { reader.showChrome() })
        return ReaderChrome(state: state, visible: reader.chromeVisible, menu: menuItems, actions: actions,
                            counter: comic?.paging.label ?? state.pageText,
                            overPicture: reader.engine == .pdf || reader.engine == .comic) {
            if let comic {
                ComicProgress(paging: comic.paging, onSlide: { comic.slide(to: $0); reader.showChrome() },
                              onHold: { reader.scrubberHeld = $0 })
            } else {
                ReaderScrubber(fraction: reader.scrubberFraction, palette: ReaderPalette(reader.chromeTheme), current: state.pageText,
                               label: { reader.scrubLabel($0) }, onScrub: { reader.scrub(to: $0) },
                               onStep: { $0 > 0 ? reader.next() : reader.previous() },
                               onHold: { reader.scrubberHeld = $0 })
            }
        }
        // ✕ under a Mac window's own buttons
        .padding(.top, MacTitlebar.clearance(fullScreen: isFullScreen))
    }

    /// The menu: «Содержание», «Поиск в книге», «Темы и настройки» and the
    /// bookmark for books; a PDF swaps the themes for its zoom; a comic has
    /// «Вид», its bookmarks and «Следующий том ›».
    private var menuItems: [ReaderMenuItem] {
        func open(_ sheet: ReaderModel.Sheet) -> () -> Void { { reader.sheet = sheet } }
        let bookmark = ReaderMenuItem(title: reader.isBookmarked ? L10n.removeBookmark : L10n.addBookmark,
                                      symbol: reader.isBookmarked ? "bookmark.slash" : "bookmark",
                                      enabled: reader.currentLocator != nil, action: { reader.toggleBookmark() })
        let contents = ReaderMenuItem(title: L10n.contents, subtitle: reader.chromeState.chapterLeftText, symbol: "list.bullet",
                                      enabled: !reader.toc.isEmpty || !reader.annotations.isEmpty, action: open(.toc))
        switch reader.engine {
        case .pdf?:
            return [contents,
                    ReaderMenuItem(title: L10n.searchInDocument, symbol: "magnifyingglass", action: open(.search)),
                    ReaderMenuItem(title: L10n.zoomIn, symbol: "plus.magnifyingglass", action: { reader.pdfControl?.zoomIn() }),
                    ReaderMenuItem(title: L10n.zoomOut, symbol: "minus.magnifyingglass", action: { reader.pdfControl?.zoomOut() }),
                    ReaderMenuItem(title: L10n.fitWidth, symbol: "arrow.left.and.right", action: { reader.pdfControl?.fitWidth() }),
                    bookmark]
        case .comic?:
            var items = [ReaderMenuItem(title: L10n.comicView, symbol: "slider.horizontal.3", action: open(.comicView))]
            if !reader.bookmarks.items.isEmpty {
                items.append(ReaderMenuItem(title: L10n.bookmarks, symbol: "bookmark.circle", action: open(.toc)))
            }
            if let next = reader.book?.nextId, next > 0 {
                items.append(ReaderMenuItem(title: L10n.nextVolumeTitle, symbol: "chevron.forward.2", action: { reader.openNextVolume() }))
            }
            return items + [bookmark]
        default:
            return [contents,
                    ReaderMenuItem(title: L10n.searchInBookMenu, symbol: "magnifyingglass", action: open(.search)),
                    ReaderMenuItem(title: L10n.themesAndSettings, symbol: "textformat.size", action: open(.settings)),
                    bookmark]
        }
    }

    @ViewBuilder private func sheetView(_ sheet: ReaderModel.Sheet) -> some View {
        switch sheet {
        case .toc:
            TocSheet(toc: reader.toc, chapter: reader.chapter, bookmarks: reader.bookmarks.items,
                     onPick: { reader.go(to: $0) }, onPickBookmark: { reader.go(toBookmark: $0) },
                     onRemoveBookmark: { reader.removeBookmark($0) },
                     highlights: reader.engine == .foliate ? reader.highlights : nil,
                     onPickHighlight: { reader.go(toAnnotation: $0) },
                     onEditNote: { reader.editNote($0) },
                     onRemoveHighlight: { reader.removeAnnotation($0) },
                     failed: reader.failedAnnotations,
                     onClose: { reader.sheet = nil })
        case .note:
            if let draft = reader.noteDraft {
                NoteSheet(excerpt: draft.excerpt, note: draft.note, color: draft.color,
                          onSave: { reader.saveNote($0, color: $1) }, onCancel: { reader.cancelNote() })
            }
        case .search:
            BookSearchSheet(reader: reader)
        case .settings:
            ReaderSettingsSheet(reader: reader, compact: compact, onHeight: { settingsHeight = $0 })
                #if os(iOS)
                // fitted to the themes panel (no empty half on iPad); «Настроить» can grow it
                .presentationDetents([.height(settingsHeight), .large])
                #else
                .frame(width: Tokens.Control.popoverWidth, height: Tokens.Control.popoverHeight)
                #endif
        case .comicView:
            if let comic = reader.comic {
                ScrollView {
                    ComicViewPanel(mode: comic.paging.mode, direction: comic.paging.direction, spread: comic.spreadPreferred,
                                   showSpread: comic.wide,
                                   onMode: { comic.setMode($0); reader.sheet = nil },
                                   onDirection: { comic.setDirection($0); reader.sheet = nil },
                                   onSpread: { comic.setSpread($0); reader.sheet = nil })
                        .padding(Tokens.Spacing.s5)
                }
                #if os(iOS)
                .presentationDetents([.medium, .large])
                #else
                .frame(width: Tokens.Control.sheetMinWidth, height: Tokens.Control.sheetMinHeight)
                .background(Tokens.Colors.bgElevated)
                #endif
            }
        }
    }
}

/// The system's appearance. The app is always dark (`preferredColorScheme`),
/// so the reader asks the scene (iOS) or the system setting (macOS): a light
/// or dark «Оригинал» follows it, like Books.
enum SystemAppearance {
    @MainActor static var isDark: Bool {
        #if os(iOS)
        // the screen's traits are the system's; the scene's and the window's carry the app's dark override
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return false }
        return scene.screen.traitCollection.userInterfaceStyle == .dark
        #else
        return UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
        #endif
    }

    #if os(macOS)
    /// Posted when the system appearance changes. iOS has no such signal the
    /// app's dark override lets through (UIScreen is not trait-observable),
    /// so the reader re-reads it when the app becomes active again.
    static let changed = Notification.Name("AppleInterfaceThemeChangedNotification")
    #endif
}
