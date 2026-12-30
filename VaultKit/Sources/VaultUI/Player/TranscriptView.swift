import SwiftUI
import VaultCore

/// «Расшифровка» in the full player (Apple Podcasts): the chapter's capsule,
/// which opens the chapters, over the text. What is being said is bright and
/// the text follows it; a tap on a paragraph plays from there.
struct PlayerTranscript: View {
    @Bindable var model: AppModel
    var book: BookDetail
    @State private var paragraphs: [TranscriptParagraph]?
    @State private var failed = false
    @State private var current: Int?
    @State private var chaptersOpen = false
    /// The listener is scrolling: the text stays where they put it for a while.
    @State private var browsing = false
    @State private var resume: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How long after a scroll the text starts to follow again.
    static let followAgain: Duration = .seconds(Tokens.Duration.followAgain)

    var body: some View {
        VStack(spacing: Tokens.Spacing.s3) {
            if !chaptersOpen,
               let title = model.audio.chapterIndex.flatMap({ book.chapters.indices.contains($0) ? book.chapters[$0].title : nil }) {
                ChapterCapsule(title: title, action: toggleChapters)
                    .padding(.top, Tokens.Spacing.s2)
            }
            if chaptersOpen {
                ChapterCard(chapters: book.chapters, current: model.audio.chapterIndex, automatic: book.chaptersAuto,
                            playing: model.audio.isPlaying, onClose: toggleChapters, onPlay: { play(Double($0.startMs) / 1000) }) { c in
                    ChapterRemaining(audio: model.audio, endMs: c.endMs)
                }
                .padding(.horizontal, -Tokens.Spacing.s2)
                .padding(.top, Tokens.Spacing.s1)
                Spacer(minLength: 0)
            } else if let paragraphs {
                text(paragraphs)
            } else if failed {
                Spacer()
                Text(L10n.transcriptFailed).font(Tokens.Typography.body).foregroundStyle(Tokens.Colors.onMedia2)
                ActionButton(L10n.retry, systemImage: "arrow.clockwise", size: .compact) { Task { await load() } }
                Spacer()
            } else {
                Spacer()
                ProgressView()
                Spacer()
            }
        }
        .task { await load() }
    }

    private func toggleChapters() {
        Motion.run(.spring(duration: Tokens.Duration.sheet), reduce: reduceMotion) { chaptersOpen.toggle() }
    }

    private func text(_ paragraphs: [TranscriptParagraph]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Tokens.Spacing.s4) {
                    ForEach(paragraphs) { p in
                        VStack(alignment: .leading, spacing: Tokens.Spacing.s4) {
                            if let heading = p.heading {
                                Text(heading)
                                    .font(Tokens.Typography.section)
                                    .foregroundStyle(Tokens.Colors.onMedia)
                                    .accessibilityAddTraits(.isHeader)
                            }
                            Button { play(Double(p.startMs) / 1000) } label: {
                                if p.id == current {
                                    SpokenText(audio: model.audio, paragraph: p)
                                } else {
                                    TranscriptText(paragraph: p, spokenMs: nil)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                        .id(p.id)
                    }
                }
                .padding(.bottom, Tokens.Spacing.s16)
            }
            .scrollIndicators(.hidden)
            .bottomFade()
            .onScrollPhaseChange { _, phase in
                if phase == .interacting { browse() }
            }
            .onChange(of: current) { _, i in
                guard let i, !browsing else { return }
                Motion.run(.easeInOut(duration: Tokens.Duration.scroll), reduce: reduceMotion) { proxy.scrollTo(i, anchor: .top) }
            }
            .onAppear { if let current { proxy.scrollTo(current, anchor: .top) } }
            .background { TranscriptClock(audio: model.audio, paragraphs: paragraphs, current: $current) }
        }
    }

    private func browse() {
        browsing = true
        resume?.cancel()
        resume = Task {
            guard (try? await Task.sleep(for: Self.followAgain)) != nil else { return }
            browsing = false
        }
    }

    private func play(_ seconds: Double) {
        resume?.cancel()
        browsing = false
        let audio = model.audio
        Task {
            await audio.seek(to: seconds)
            if !audio.isPlaying { audio.resume() }
        }
    }

    private func load() async {
        failed = false
        guard let api = model.api else { failed = true; return }
        do {
            let t = try await api.transcript(bookId: book.card.id)
            let built = TranscriptParagraph.build(t.segments, chapters: book.chapters)
            current = TranscriptParagraph.index(at: Int64(model.audio.time * 1000), in: built)
            paragraphs = built
        } catch {
            if !model.consume(error) { failed = true }
        }
    }
}

/// Follows the player's clock for the text: it writes the paragraph only when
/// it changes, so the page is not rebuilt at every tick.
private struct TranscriptClock: View {
    var audio: AudioPlayer
    var paragraphs: [TranscriptParagraph]
    @Binding var current: Int?

    var body: some View {
        let index = TranscriptParagraph.index(at: Int64(audio.time * 1000), in: paragraphs)
        Color.clear
            .onChange(of: index, initial: true) { _, i in current = i }
            .accessibilityHidden(true)
    }
}

/// The paragraph being spoken: it alone follows the clock.
private struct SpokenText: View {
    var audio: AudioPlayer
    var paragraph: TranscriptParagraph

    var body: some View { TranscriptText(paragraph: paragraph, spokenMs: Int64(audio.time * 1000)) }
}
