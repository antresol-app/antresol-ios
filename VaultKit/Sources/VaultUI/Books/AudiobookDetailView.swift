import SwiftUI
import VaultCore

/// The audiobook page's words (web AudiobookDetail.tsx).
enum AudiobookText {
    /// This book in the player: playing or paused, and where.
    struct Live: Equatable {
        var playing: Bool
        var positionMs: Int64
    }

    /// «Слушать» / «Продолжить · осталось 5 ч 12 мин» / «Начать сначала»
    /// / «Пауза» (while it plays).
    static func primaryLabel(_ book: BookDetail, live: Live?) -> String {
        let line = AudiobookTimeline(book: book)
        let total = book.durationMs > 0 ? book.durationMs : line.totalMs
        if let live {
            if live.playing { return L10n.pause }
            return live.positionMs > 0 ? L10n.resumeLeft(left(total - live.positionMs)) : L10n.listen
        }
        switch line.startAction(progress: book.progress) {
        case .listen: return L10n.listen
        case .restart: return L10n.startOver
        case .resume(let remainingMs): return L10n.resumeLeft(left(remainingMs))
        }
    }

    /// «5 ч 12 мин» (at least «1 мин»).
    static func left(_ ms: Int64) -> String {
        L10n.humanMinutes(max(1, Double(ms) / 60_000))
    }

    /// «8 ч 3 мин · 2019».
    static func meta(_ book: BookDetail) -> String {
        let total = book.durationMs > 0 ? book.durationMs : book.files.reduce(0) { $0 + $1.durationMs }
        return [L10n.humanMinutes(Double(total) / 60_000), book.year > 0 ? String(book.year) : ""]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Where a book stands when it is not loaded: the saved position, 0 once heard.
    static func savedMs(_ book: BookDetail) -> Int64 {
        if case .resume = AudiobookTimeline(book: book).startAction(progress: book.progress) {
            return book.progress?.positionMs ?? 0
        }
        return 0
    }
}

/// An audiobook (after Apple Podcasts' show page) on the cover's colour:
/// square cover, title, authors, one play capsule with the progress and «На
/// это устройство» beside it; the description with «Ещё», «Аудиокнига · 2014
/// · 3 ч 28 мин · Читает: …», «Семья» and the chapters. «Хочу послушать» and
/// «Слушать с начала» are in the toolbar.
///
/// `BookDetailView` loads the book and owns «Хочу послушать» (`busy`,
/// `problem`, `onWant`).
struct AudiobookDetailView: View {
    var book: BookDetail
    var model: AppModel
    var family: FamilyModel
    var busy: Bool
    var problem: String?
    var onWant: () -> Void
    @State private var expanded = false

    var body: some View { content(book) }

    /// This book in the player. The clock is read only while it is paused
    /// (the label's «осталось»): a playing book's page, with its chapters, is
    /// not rebuilt at every tick; the current chapter is `audio.chapterIndex`.
    private var live: AudiobookText.Live? {
        let audio = model.audio
        guard audio.content == .audiobook, audio.book?.card.id == book.card.id else { return nil }
        let position = audio.isPlaying ? 0 : Int64(audio.time.rounded(.down)) * 1000
        return AudiobookText.Live(playing: audio.isPlaying, positionMs: position)
    }

    private func content(_ b: BookDetail) -> some View {
        let live = live
        let saved = AudiobookText.savedMs(b)
        // where the listener is; nil while it plays (the chapter says enough)
        let position: Int64? = live.map { $0.playing ? nil : $0.positionMs } ?? saved
        let current: Int?
        if live != nil {
            current = model.audio.chapterIndex
        } else {
            // not loaded: where it was left, when it was
            current = saved > 0 && !b.chapters.isEmpty ? AudiobookTimeline(book: b).chapterIndex(at: saved) : nil
        }
        let finished = b.progress?.finished == true && current == nil
        return ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Spacing.s5) {
                MusicHeader(ref: b.card.poster.isEmpty ? nil : b.card.poster, systemImage: "headphones", artWidth: Tokens.Control.pageArt) { alignment in
                    VStack(alignment: alignment, spacing: Tokens.Spacing.s0_5) {
                        Text(b.card.title)
                            .font(Tokens.Typography.section)
                            .foregroundStyle(Tokens.Colors.onMedia)
                            .accessibilityAddTraits(.isHeader)
                        Text(b.authors.joined(separator: ", "))
                            .font(Tokens.Typography.body)
                            .foregroundStyle(Tokens.Colors.onMedia2)
                    }
                    .multilineTextAlignment(alignment == .center ? .center : .leading)
                    if !b.files.isEmpty { actions(b, live: live) }
                    if let problem {
                        Text(problem).font(Tokens.Typography.caption).foregroundStyle(Tokens.Colors.red)
                    }
                }
                if !b.description.isEmpty { ExpandableText(text: b.description, expanded: $expanded, lines: 2, foldChars: 90, inline: true) }
                // the reader on a line of their own, so the name never breaks off its words
                VStack(alignment: .leading, spacing: Tokens.Spacing.s0_5) {
                    Text(MetaLine.text([L10n.kindAudiobook, AudiobookText.meta(b)]))
                    if !b.narrator.isEmpty { Text(L10n.narrator(b.narrator)) }
                }
                .font(Tokens.Typography.caption)
                .foregroundStyle(Tokens.Colors.onMedia2)
                FamilySection(family: family, model: model, title: b.card.title, kind: .audiobook, chapters: b.chapters,
                              alignment: .leading) { m in
                    model.perform(.playAudio(AudioRequest(.audiobook(bookId: m.itemId, fromMs: m.adopts ? m.positionMs : nil))))
                }
                if !b.chapters.isEmpty {
                    VStack(alignment: .leading, spacing: Tokens.Spacing.s2) {
                        SectionHeader(L10n.chapters)
                        if b.chaptersAuto {
                            Label(L10n.chaptersAuto, systemImage: "sparkles")
                                .font(Tokens.Typography.caption)
                                .foregroundStyle(Tokens.Colors.onMedia2)
                        }
                        LazyVStack(spacing: 0) {
                            ForEach(Array(b.chapters.enumerated()), id: \.offset) { i, c in
                                let left = i == current ? position.map { L10n.timeLeft(L10n.shortDuration(Double(c.endMs - $0) / 1000)) } : nil
                                ChapterRow(title: c.title, number: i + 1, current: i == current, playing: live?.playing == true,
                                           heard: finished || (current.map { i < $0 } ?? false),
                                           action: { playChapter(b, startMs: c.startMs, loaded: live != nil) }) {
                                    Text(left ?? L10n.shortDuration(BookChapterText.length(c)))
                                }
                            }
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(L10n.chapters)
                }
            }
            .frame(maxWidth: Tokens.Control.readableWidth, alignment: .leading)
            .padding(.horizontal, Tokens.Spacing.gutter)
            .padding(.bottom, Tokens.Spacing.s4)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        // the same colours as this book's player
        .background { ArtworkBackdrop(cover: b.card.poster.isEmpty ? nil : b.card.poster).ignoresSafeArea() }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                ToolbarButton(systemImage: b.want ? "checkmark" : "plus", label: L10n.wantToListen, action: onWant)
                    .disabled(busy || model.isOffline)
                    .accessibilityAddTraits(b.want ? .isSelected : [])
            }
            if saved > 0 || (live?.positionMs ?? 0) > 0 || finished {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button(L10n.playFromStart, systemImage: "arrow.counterclockwise") {
                            playChapter(b, startMs: 0, loaded: live != nil)
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .accessibilityLabel(L10n.more)
                    .barItem()
                }
            }
        }
    }

    private func actions(_ b: BookDetail, live: AudiobookText.Live?) -> some View {
        let label = AudiobookText.primaryLabel(b, live: live)
        let line = AudiobookTimeline(book: b)
        let total = b.durationMs > 0 ? b.durationMs : line.totalMs
        // the clock is not followed while it plays: the saved place stands in
        let at = live.map { $0.playing ? AudiobookText.savedMs(b) : $0.positionMs } ?? AudiobookText.savedMs(b)
        let started = at > 0 && total > 0
        let icon = live?.playing == true ? "pause.fill" : (label == L10n.startOver ? "arrow.counterclockwise" : "play.fill")
        return HStack(spacing: Tokens.Spacing.s3) {
            PlayProgressButton(title: started ? L10n.shortDuration(Double(total - at) / 1000) : label, systemImage: icon,
                               fraction: started ? Double(at) / Double(total) : nil, accessibilityLabel: label) {
                listen(b, loaded: live != nil)
            }
            ItemSaveButton(model: model, request: .book(b), plainArrow: true)
        }
    }

    // MARK: actions

    private func listen(_ b: BookDetail, loaded: Bool) {
        if loaded {
            model.audio.togglePlay()
        } else {
            // nil: the player resumes from the newest of the server's and this device's position
            model.perform(.playAudio(AudioRequest(.audiobook(bookId: b.card.id, fromMs: nil))))
        }
    }

    private func playChapter(_ b: BookDetail, startMs: Int64, loaded: Bool) {
        if loaded {
            let audio = model.audio
            Task {
                await audio.seek(to: Double(startMs) / 1000)
                if !audio.isPlaying { audio.resume() }
            }
        } else {
            model.perform(.playAudio(AudioRequest(.audiobook(bookId: b.card.id, fromMs: startMs))))
        }
    }
}
