import SwiftUI
import VaultCore

/// The words of a chapter on the player and the book's page.
enum BookChapterText {
    /// A title that only numbers the chapter («Глава 4», "Chapter 4").
    static func isNumber(_ title: String) -> Bool {
        title.hasPrefix(L10n.chapterOfPrefix) && Int(title.dropFirst(L10n.chapterOfPrefix.count)) != nil
    }

    /// Above the book's title: the chapter's own title, or «Глава 4 из 6».
    static func caption(_ title: String, number: Int, of count: Int) -> String {
        isNumber(title) || title.isEmpty ? L10n.chapterOf(number, of: count) : title
    }

    /// Under the finger at `seconds` of the book: the chapter's title, «Часть
    /// 2» for one without; nil when the book has no chapters.
    static func scrubTitle(_ chapters: [BookChapter], at seconds: Double) -> String? {
        let line = AudiobookTimeline(parts: [], chapters: chapters)
        guard let i = line.chapterIndex(at: Int64(max(0, seconds) * 1000)) else { return nil }
        return chapters[i].title.isEmpty ? L10n.partNumber(i + 1) : chapters[i].title
    }

    static func length(_ chapter: BookChapter) -> Double { Double(max(0, chapter.endMs - chapter.startMs)) / 1000 }
}

/// «Главы» in the full player (Apple Podcasts): every chapter with its
/// length, heard ones dimmed and checked, the current one with what is left.
/// A tap plays from there.
struct PlayerChapterList: View {
    @Bindable var model: AppModel

    var body: some View {
        let audio = model.audio
        let chapters = audio.timeline?.chapters ?? []
        let current = audio.chapterIndex
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    Text(L10n.chapters)
                        .font(Tokens.Typography.section)
                        .foregroundStyle(Tokens.Colors.onMedia)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.bottom, Tokens.Spacing.s2)
                    if audio.book?.chaptersAuto == true {
                        Label(L10n.chaptersAuto, systemImage: "sparkles")
                            .font(Tokens.Typography.caption)
                            .foregroundStyle(Tokens.Colors.onMedia2)
                            .padding(.bottom, Tokens.Spacing.s2)
                    }
                    ForEach(Array(chapters.enumerated()), id: \.offset) { i, c in
                        row(c, current: i == current, heard: current.map { i < $0 } ?? false)
                            .id(i)
                    }
                }
                .padding(.bottom, Tokens.Spacing.s8)
            }
            .scrollIndicators(.hidden)
            // near the start the list opens at its top, with its heading
            .onAppear { if let current, current > 3 { proxy.scrollTo(current, anchor: .center) } }
        }
        .bottomFade()
    }

    private func row(_ c: BookChapter, current: Bool, heard: Bool) -> some View {
        ChapterRow(title: c.title, number: nil, current: current, playing: model.audio.isPlaying, heard: heard, action: { play(c) }) {
            if current {
                ChapterRemaining(audio: model.audio, endMs: c.endMs, words: true)
            } else {
                Text(L10n.shortDuration(BookChapterText.length(c)))
            }
        }
    }

    private func play(_ c: BookChapter) {
        let audio = model.audio
        Task {
            await audio.seek(to: Double(c.startMs) / 1000)
            if !audio.isPlaying { audio.resume() }
        }
    }
}

/// What is left of the chapter that plays: «осталось 15 мин», or «−2:04» in
/// the transcript's card. Its own view: it follows the clock, the list does not.
struct ChapterRemaining: View {
    var audio: AudioPlayer
    var endMs: Int64
    var words = false

    var body: some View {
        let seconds = max(0, Double(endMs) / 1000 - audio.time)
        Text(words ? L10n.timeLeft(L10n.shortDuration(seconds)) : "\u{2212}" + L10n.clock(seconds))
            .monospacedDigit()
    }
}
