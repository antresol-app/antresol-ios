import SwiftUI
import VaultCore

/// The book page's words (web BookDetail.tsx).
enum BookText {
    /// «Читать», or «Продолжить · 34%» once started (at least 1 %); a read
    /// book is «Читать» again.
    static func primaryLabel(_ b: BookDetail) -> String {
        guard let p = b.progress, !p.finished, let locator = p.locator, !locator.isEmpty else { return L10n.read }
        return L10n.resumePercent(max(1, Int((p.fraction * 100).rounded())))
    }

    /// `primaryLabel` where it does not fit: «Продолжить».
    static func shortLabel(_ b: BookDetail) -> String {
        primaryLabel(b) == L10n.read ? L10n.read : L10n.resume
    }

    static func markLabel(finished: Bool) -> String { finished ? L10n.markUnread : L10n.markRead }

    /// «Классика · книга 2».
    static func seriesLine(_ b: BookDetail) -> String {
        guard let s = b.series, !s.name.isEmpty else { return "" }
        guard s.index > 0 else { return s.name }
        return L10n.seriesBook(s.name, Formatters.number(maxFraction: 2).string(from: NSNumber(value: s.index)) ?? String(s.index))
    }

    /// «EPUB · 2,4 МБ · русский» for the file the reader opens.
    static func metaLine(_ b: BookDetail) -> String {
        let f = b.files.first { $0.id == b.readFileId } ?? b.files.first
        return [f?.format ?? "", f.map { $0.size > 0 ? L10n.fileSize($0.size) : "" } ?? "", languageName(b.lang)]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// «русский» / "English" for «ru» / «en» (the system's names in the
    /// interface language); the code itself when unknown.
    static func languageName(_ code: String) -> String {
        guard !code.isEmpty else { return "" }
        return L10n.locale.localizedString(forLanguageCode: code) ?? code
    }
}

struct BookDetailActions {
    var onRead: () -> Void = {}
    var onWant: () -> Void = {}
    var onMark: () -> Void = {}
    /// Where the save stands, with no progress in it (`DownloadCenter.phase(for:)`): the «…» menu reads it.
    var saveState: SaveState = .none
    var onDevice: (SaveText.Action) -> Void = { _ in }
}

/// The cover like a printed book: 2:3, a small radius, a shadow; the title
/// on a calm gradient when there is no cover.
struct BookCover: View {
    var ref: String?
    var title: String

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Tokens.Radius.badge, style: .continuous)
        Color.clear
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .overlay { RemoteImage(ref: ref) { CardFallback(title: title, showTitle: true) } }
            .clipShape(shape)
            .overlay(shape.strokeBorder(Tokens.Colors.hairline, lineWidth: Tokens.Stroke.hairline))
            .shadow(color: Tokens.Colors.shadow, radius: Tokens.Spacing.s4, y: Tokens.Spacing.s2)
            .accessibilityHidden(true)
    }
}

/// The top of a book's page (web BookDetail.tsx): the cover (on top on a
/// phone), the series line, title, authors, «PDF · 1,1 КБ · русский», then
/// «Читать» / «Продолжить · 34%», «Хочу прочитать» ↔ «В списке», «Отметить
/// как прочитанное» (online only) and «На это устройство». A leaf composite
/// (snapshot `app-c-book-detail-header`).
struct BookDetailHeader: View {
    var book: BookDetail
    var compact: Bool
    var busy: Bool
    var offline: Bool
    var problem: String?
    var actions: BookDetailActions
    /// «Семья», under the actions (the page's own line).
    var family: AnyView?

    private var finished: Bool { book.progress?.finished ?? false }

    var body: some View {
        BookPageHeader(poster: book.card.poster, title: book.card.title, compact: compact) { info(alignment: $0) }
    }

    /// «…»: saving to the device and the mark, as on a film's page.
    private var more: some View {
        Menu {
            if !book.files.isEmpty {
                SaveMenuItems(state: actions.saveState, perform: actions.onDevice)
            }
            Section {
                Button(action: actions.onMark) {
                    Label(BookText.markLabel(finished: finished), systemImage: finished ? "arrow.counterclockwise" : "checkmark.circle")
                }
            }
        } label: {
            Image(systemName: actions.saveState == .none ? "ellipsis" : SaveText.systemImage(actions.saveState)).iconGlyph()
        }
        .iconButtonStyle()
        .tint(Tokens.Colors.label)
        .menuIndicator(.hidden)
        .accessibilityLabel(L10n.more)
        .accessibilityValue(actions.saveState == .none ? "" : SaveText.phase(actions.saveState))
        .accessibilityIdentifier("book-more")
    }

    private func info(alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: Tokens.Spacing.s4) {
            PageTitleBlock(eyebrow: BookText.seriesLine(book), title: book.card.title, subtitle: book.authors.joined(separator: ", "),
                           lines: [BookText.metaLine(book)], alignment: alignment)
                           MetaLine(parts: [], badges: book.card.badges)
            BookActions(primary: book.readFileId > 0 ? (BookText.primaryLabel(book), BookText.shortLabel(book), actions.onRead) : nil,
                        want: book.want, onWant: actions.onWant) { more }
                .disabled(busy || offline)
            if let problem {
                Text(problem).font(Tokens.Typography.caption).foregroundStyle(Tokens.Colors.red)
                    .multilineTextAlignment(alignment == .center ? .center : .leading)
            }
            family
        }
    }
}

/// A book (web BookDetail.tsx): the header and the description with «Ещё».
/// It loads the book for all three book pages: an audiobook or a comic
/// series (asked for by the route as `page`, or met by id) shows its own.
struct BookDetailView: View {
    var bookId: Int64
    /// «audiobook» or «comic» when the route knows the page; nil: the book's kind decides.
    var page: String?
    @Bindable var model: AppModel
    @State private var loader = PageLoader<BookDetail>()
    /// «Семья»: where the other profiles are in this book, audiobook or series.
    @State private var family = FamilyModel()
    @State private var expanded = false
    @State private var busy = false
    @State private var problem: String?
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var compact: Bool { sizeClass == .compact }

    /// The words and the icon of a failed load, for the page the route asked for.
    private var failure: (title: String, systemImage: String, notFound: String, fallback: String) {
        switch page {
        case "audiobook": (L10n.audiobookOpenFailed, "headphones", L10n.bookNotFound, L10n.bookLoadFailed)
        case "comic": (L10n.seriesOpenFailed, "book", L10n.seriesNotFound, L10n.seriesLoadFailed)
        default: (L10n.bookOpenFailed, "book", L10n.bookNotFound, L10n.bookLoadFailed)
        }
    }

    var body: some View {
        PageStateView(loader: loader, errorTitle: failure.title, systemImage: failure.systemImage, retry: reload) { book in
            switch page ?? book.kind {
            case "audiobook":
                AudiobookDetailView(book: book, model: model, family: family, busy: busy, problem: problem) { Task { await toggleWant() } }
                    .id(book.card.id)
            case "comic":
                ComicSeriesView(book: book, model: model, family: family, compact: compact, busy: busy, problem: problem) { Task { await toggleWant() } }
                    .id(book.card.id)
            default: content(book)
            }
        }
        .task(id: bookId) { await load() }
        .task(id: FamilyModel.key(item: bookId, model: model)) { await family.load(item: bookId, model: model) }
        .reloadOnLibraryChange(model) { await load(quiet: true) }
        .onChange(of: model.progressVersion) { Task { await load(quiet: true) } }
        .inlineTitle()
    }

    private func content(_ b: BookDetail) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Spacing.s8) {
                BookDetailHeader(book: b, compact: compact, busy: busy, offline: model.isOffline, problem: problem,
                                 actions: BookDetailActions(onRead: { model.perform(.read(bookId: b.card.id)) },
                                                            onWant: { Task { await toggleWant() } },
                                                            onMark: { Task { await toggleRead(b) } },
                                                            saveState: model.downloadCenter.phase(for: DownloadRequest.book(b).key),
                                                            onDevice: { model.saveAction($0, request: .book(b)) }),
                                 family: AnyView(FamilySection(family: family, model: model, title: b.card.title, kind: .book,
                                                               alignment: compact ? .center : .leading) { m in
                                     model.perform(.read(bookId: m.itemId))
                                 }))
                if !b.description.isEmpty {
                    ExpandableText(text: b.description, expanded: $expanded)
                }
            }
            .frame(maxWidth: Tokens.Control.readableWidth, alignment: .leading)
            .padding(.horizontal, Tokens.Spacing.gutter)
            .padding(.vertical, Tokens.Spacing.s4)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
    }

    private func toggleWant() async {
        busy = true
        problem = nil
        problem = await loader.toggleWant(model: model)
        busy = false
    }

    private func toggleRead(_ b: BookDetail) async {
        busy = true
        problem = nil
        defer { busy = false }
        do {
            try await model.setRead(bookId: b.card.id, read: !(b.progress?.finished ?? false))
            await load(quiet: true)
        } catch {
            if !model.consume(error) { problem = AppModel.message(for: error, fallback: L10n.markBookFailed) }
        }
    }

    private func reload() { Task { await load() } }

    private func load(quiet: Bool = false) async {
        await loader.load(bookId: bookId, model: model, quiet: quiet, notFound: failure.notFound, fallback: failure.fallback)
    }
}
