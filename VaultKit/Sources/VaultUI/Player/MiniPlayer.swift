import SwiftUI
import VaultCore

/// What the mini player shows.
struct MiniPlayerState: Equatable {
    var title: String
    /// Music: the artist. A book: the chapter (else the author).
    var subtitle: String
    var cover: String?
    var book: Bool
    var playing: Bool
    /// 0…1; 0 where no progress line is drawn.
    var progress: Double

    /// Nil while nothing is queued. The clock is read only with `clock` (a progress line is drawn): a view
    /// that reads it is drawn again twice a second.
    init?(_ p: AudioPlayer, clock: Bool = true) {
        var progress: Double { clock && p.duration > 0 ? p.time / p.duration : 0 }
        switch p.content {
        case .music?:
            guard let t = p.currentTrack else { return nil }
            self.init(title: t.title, subtitle: t.artist, cover: t.cover, book: false, playing: p.isPlaying,
                      progress: progress)
        case .audiobook?:
            guard let b = p.book else { return nil }
            // the chapter by its index, which moves only when the chapter does (`chapter` reads the clock)
            let chapter = p.chapterIndex.flatMap { b.chapters.indices.contains($0) ? b.chapters[$0].title : nil }
            self.init(title: b.card.title, subtitle: chapter ?? b.authors.joined(separator: ", "),
                      cover: b.card.poster.isEmpty ? nil : b.card.poster, book: true, playing: p.isPlaying,
                      progress: progress)
        case nil:
            return nil
        }
    }

    init(title: String, subtitle: String, cover: String?, book: Bool, playing: Bool, progress: Double) {
        self.title = title
        self.subtitle = subtitle
        self.cover = cover
        self.book = book
        self.playing = playing
        self.progress = min(max(progress.isFinite ? progress : 0, 0), 1)
    }
}

struct MiniPlayerActions {
    var expand: () -> Void = {}
    var togglePlay: () -> Void = {}
    /// Music: «Предыдущий трек». A book: −15 s.
    var back: () -> Void = {}
    /// Music: «Следующий трек». A book: +30 s.
    var forward: () -> Void = {}
}

/// «Сейчас играет» (web MiniPlayer.tsx): a glass capsule above the tab bar
/// while something is queued: cover, title, artist (or the chapter), and
/// the previous / play / next buttons (−15 / +30 for a book), with a thin
/// progress line. A tap on the text opens the full player. A leaf
/// composite (snapshot `app-c-mini-player`).
///
/// In the tab bar's accessory it follows Music: no progress line, the title
/// and artist fade out at the edge instead of an ellipsis, play and next
/// (+30 for a book) above the tab bar, and play alone once the tab bar
/// collapses beside it (`app-c-mini-player-inline`).
struct MiniPlayer: View {
    var state: MiniPlayerState
    var actions: MiniPlayerActions
    /// Draws its own glass capsule. Off inside the tab bar's accessory,
    /// where the system draws the Liquid Glass around it.
    var chrome = true
    /// The accessory collapsed into the tab bar (iPhone, scrolled): the
    /// cover, the title and artist, and play alone (as in Music).
    var inline = false

    var body: some View {
        HStack(spacing: Tokens.Spacing.s3) {
            Button(action: actions.expand) {
                HStack(spacing: Tokens.Spacing.s3) {
                    Thumbnail(ref: state.cover, systemImage: state.book ? "headphones" : "music.note",
                              size: inline ? Tokens.Spacing.s8 : Tokens.Control.thumb)
                    VStack(alignment: .leading, spacing: 0) {
                        line(state.title, font: Tokens.Typography.buttonSmall, color: Tokens.Colors.label)
                        if !state.subtitle.isEmpty {
                            line(state.subtitle, font: Tokens.Typography.caption, color: Tokens.Colors.label2)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.openPlayerAria(state.title, state.subtitle))
            HStack(spacing: 0) {
                if chrome {
                    control(state.book ? "gobackward.15" : "backward.fill", label: state.book ? L10n.skipBack(AudioSkip.back) : L10n.previousTrack,
                            action: actions.back)
                }
                Button(action: actions.togglePlay) {
                    // the symbol follows the tap and morphs (Music), in a fixed box
                    PlayPauseIcon(playing: state.playing, font: Tokens.Typography.pageSubtitle, size: Tokens.Control.minHit,
                                  color: Tokens.Colors.label)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .tapFeedback()
                .accessibilityLabel(state.playing ? L10n.pause : L10n.playAction)
                if !inline {
                    control(state.book ? "goforward.30" : "forward.fill", label: state.book ? L10n.skipForward(AudioSkip.forward) : L10n.nextTrack,
                            action: actions.forward)
                }
            }
        }
        .padding(.leading, chrome ? Tokens.Spacing.s2 : Tokens.Spacing.s3)
        .padding(.trailing, Tokens.Spacing.s1)
        .padding(.vertical, chrome ? Tokens.Spacing.s2 : 0)
        .overlay(alignment: .bottom) {
            if chrome {
                GeometryReader { geo in
                    Capsule().fill(Tokens.Colors.label2)
                        .frame(width: geo.size.width * state.progress, height: Tokens.Control.miniProgressHeight)
                }
                .frame(height: Tokens.Control.miniProgressHeight)
                .padding(.horizontal, Tokens.Spacing.s5)
                .accessibilityHidden(true)
            }
        }
        .modifier(MiniPlayerChrome(on: chrome))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.nowPlaying)
    }

    /// One line: in the accessory it fades out at the edge, as in Music.
    @ViewBuilder private func line(_ text: String, font: Font, color: Color) -> some View {
        if chrome {
            Text(text).font(font).foregroundStyle(color).lineLimit(1)
        } else {
            FadingText(text: text, font: font, color: color)
        }
    }

    private func control(_ systemImage: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(Tokens.Typography.pageSubtitle)
                .modifier(SkipCentring(systemImage: systemImage))
                .foregroundStyle(Tokens.Colors.label)
                .frame(width: Tokens.Control.minHit, height: Tokens.Control.minHit)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// The mini player's own glass (on Mac, on iOS 26.0 and in snapshots).
private struct MiniPlayerChrome: ViewModifier {
    var on: Bool

    func body(content: Content) -> some View {
        if on {
            content.glass(in: Capsule(style: .continuous))
        } else {
            content
        }
    }
}

/// The book skips: −15 s and +30 s (web BOOK_BACK_SEC / BOOK_FORWARD_SEC).
enum AudioSkip {
    static let back = 15
    static let forward = 30
}

/// The mini player wired to the app's audio player, with its own glass:
/// the Mac (and iOS 26.0) put it above the content. On iPhone and iPad
/// MainView puts `MiniPlayerAccessory` into the tab bar instead.
struct MiniPlayerBar: View {
    @Bindable var model: AppModel
    /// Only the toast (the accessory shows the player).
    var toastOnly = false

    var body: some View {
        VStack(spacing: 0) { content }
    }

    @ViewBuilder private var content: some View {
        let audio = model.audio
        // nothing of the player's state is read for the toast alone
        let state = toastOnly ? nil : MiniPlayerState(audio)
        if let text = audio.error ?? audio.toast ?? audio.notice {
            // «Не удалось воспроизвести трек — включаю следующий» (web MiniPlayer toast);
            // a failed «Перемешать» shows here even with nothing loaded
            Toast(text: text)
                .padding(.horizontal, Tokens.Spacing.s3)
                .padding(.bottom, state == nil ? Tokens.Spacing.s2 : Tokens.Spacing.s1)
        }
        if let state {
            MiniPlayer(state: state, actions: .wired(model, state: state))
                .frame(maxWidth: Tokens.Control.textWidth)
                .padding(.horizontal, Tokens.Spacing.s3)
                .padding(.bottom, Tokens.Spacing.s2)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

#if os(iOS)
/// The mini player as the tab bar's bottom accessory (iOS 26, like Music):
/// the system draws the glass and collapses it into the tab bar on scroll.
struct MiniPlayerAccessory: View {
    @Bindable var model: AppModel
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement

    var body: some View {
        // the accessory draws no progress line
        if let state = MiniPlayerState(model.audio, clock: false) {
            MiniPlayer(state: state, actions: .wired(model, state: state), chrome: false, inline: placement == .inline)
                // the full player slides in already in the cover's colours
                .task(id: state.cover) { await ArtworkBackdrop.prime(state.cover, api: model.api) }
                // the accessory has the tab bar's fixed height (as in Music)
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                // at accessibility sizes a long press shows the capped text large
                .accessibilityShowsLargeContentViewer()
        }
    }
}

extension View {
    /// The tab bar's accessory while something is queued (iOS 26.1+);
    /// above the content on iOS 26.0.
    @ViewBuilder func miniPlayerAccessory(model: AppModel) -> some View {
        if #available(iOS 26.1, *) {
            tabViewBottomAccessory(isEnabled: model.audio.hasNowPlaying) {
                MiniPlayerAccessory(model: model)
            }
        } else {
            self
        }
    }
}
#endif

extension MiniPlayerActions {
    @MainActor static func wired(_ model: AppModel, state: MiniPlayerState) -> MiniPlayerActions {
        let audio = model.audio
        return MiniPlayerActions(
            expand: {
                // the library dims fully behind a fresh card
                model.nowPlayingDrag = 0
                model.nowPlayingOpen = true
            },
            togglePlay: { audio.togglePlay() },
            back: { Task { if state.book { await audio.skip(-Double(AudioSkip.back)) } else { await audio.previous() } } },
            forward: { Task { if state.book { await audio.skip(Double(AudioSkip.forward)) } else { await audio.next() } } })
    }
}
