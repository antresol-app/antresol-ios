import SwiftUI
import VaultCore

/// What «Сейчас играет» shows.
struct NowPlayingState: Equatable {
    var title: String
    /// Music: the artist. A book: the author.
    var subtitle: String
    /// A book: the chapter («Глава 4 из 6», or its own title), above the title.
    var caption = ""
    /// A book: where its chapters after the first start on the timeline (0...1).
    var cuts: [Double] = []
    var cover: String?
    var book: Bool
    var playing: Bool
    var waiting = false
    /// The whole length. The position is not part of the state: only the
    /// scrubber reads the clock (`NowPlayingActions.time`), so the page is not
    /// rebuilt twice a second.
    var duration: Double
    var lossless = false
    /// Music: the queue takes the cover's place («Очередь» is on).
    var queueOpen = false
    /// Music: the song is in «Избранное» (the star beside the title); nil hides it.
    var starred: Bool?
}

extension NowPlayingState {
    /// Nil while nothing is queued.
    init?(_ p: AudioPlayer, queueOpen: Bool = false) {
        switch p.content {
        case .music?:
            guard let t = p.currentTrack else { return nil }
            self.init(title: t.title, subtitle: t.artist, cover: t.cover, book: false, playing: p.isPlaying, waiting: p.waiting,
                      duration: p.duration, lossless: t.lossless && !p.currentIsLossy, queueOpen: queueOpen)
        case .audiobook?:
            guard let b = p.book else { return nil }
            let chapters = p.timeline?.chapters ?? []
            let index = p.chapterIndex
            let chapter = index.flatMap { chapters.indices.contains($0) ? chapters[$0] : nil }
            let caption = chapter.map { BookChapterText.caption($0.title, number: (index ?? 0) + 1, of: chapters.count) } ?? ""
            let total = p.duration * 1000
            self.init(title: b.card.title, subtitle: b.authors.joined(separator: ", "), caption: caption,
                      cuts: total > 0 ? chapters.dropFirst().map { Double($0.startMs) / total } : [],
                      cover: b.card.poster.isEmpty ? nil : b.card.poster, book: true, playing: p.isPlaying, waiting: p.waiting,
                      duration: p.duration)
        case nil:
            return nil
        }
    }
}

struct NowPlayingActions {
    var close: () -> Void = {}
    var togglePlay: () -> Void = {}
    var previous: () -> Void = {}
    var next: () -> Void = {}
    var back: () -> Void = {}
    var forward: () -> Void = {}
    /// A book's chapter skips: VoiceOver's actions on «Играть».
    var previousChapter: () -> Void = {}
    var nextChapter: () -> Void = {}
    var seek: (Double) -> Void = { _ in }
    /// The scrubber is held (true) or let go (false).
    var scrubbing: (Bool) -> Void = { _ in }
    /// A drag in the top area (grabber, cover, title): its translation so far.
    var dragChanged: (CGSize) -> Void = { _ in }
    /// The drag ended: translation and where it would come to rest.
    var dragEnded: (CGSize, CGSize) -> Void = { _, _ in }
    /// The drag is over, ended or taken by the system (Notification
    /// Center, a call): a cancelled drag never calls `dragEnded`.
    var dragFinished: () -> Void = {}
    /// The star beside the title.
    var toggleStar: () -> Void = {}
    /// The position in seconds, read by the scrubber alone (see `NowPlayingScrubber`).
    var time: () -> Double = { 0 }
    /// A book: the chapter at a second of it, for the held scrubber's callout.
    var chapterTitle: ((Double) -> String?)? = nil
}

/// The panel's timeline: the one view that follows the clock, so the cover,
/// title and buttons around it are not rebuilt at every tick.
private struct NowPlayingScrubber: View {
    var actions: NowPlayingActions
    var duration: Double
    var cuts: [Double]
    /// A book's whole timeline is lit; a song's track stays quiet (Apple Music).
    var book: Bool

    var body: some View {
        Scrubber(time: actions.time(), total: duration, reachableEnd: 0, thick: true, cuts: cuts, quiet: !book,
                 chapterTitle: actions.chapterTitle,
                 onSeek: actions.seek, onScrubbing: actions.scrubbing)
    }
}

/// The backdrop behind the full player: the palette's `ArtworkBackdrop`
/// (web NowPlaying.tsx `.bg` + `.shade`).
struct NowPlayingBackground: View {
    var cover: String?
    /// The card's top corners while it is dragged down (0 when docked).
    var corner: CGFloat = 0
    /// The safe area above the player at rest. The card reaches that far up
    /// by its own measure: once the finger moves it, `ignoresSafeArea` has
    /// nothing left to bleed into and the card's top would drop under the content.
    var top: CGFloat = 0
    /// The music player's one tone, deeper under its queue.
    var calm = false
    var deep = false

    var body: some View {
        ArtworkBackdrop(cover: cover, calm: calm, deep: deep)
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: corner, topTrailingRadius: corner, style: .continuous))
            .padding(.top, -top)
            .ignoresSafeArea(edges: top > 0 ? [.bottom, .horizontal] : .all)
    }
}

/// The deck of «Сейчас играет»: cover (smaller while paused, as in Apple
/// Music), title and artist, the timeline and the buttons. Music:
/// «Предыдущий трек», «Играть»/«Пауза», «Следующий трек». A book (Apple
/// Podcasts): the chapter above the title, the timeline cut into chapters,
/// speed, −15, play, +30 and the sleep timer. `tools` is the bottom row,
/// `swap` takes the cover's place (the queue, lyrics, chapters): the cover
/// then moves into a small header. A leaf composite (snapshots
/// `app-c-now-playing-panel`, `app-c-now-playing-book-panel`).
struct NowPlayingPanel<Tools: View, Swap: View>: View {
    var state: NowPlayingState
    var actions: NowPlayingActions
    var showsBackground = true
    var swap: Swap?
    /// The «Ещё» beside the title (and the star of a song).
    var more: AnyView?
    /// A book: «Скорость» and «Таймер сна» at the ends of the transport.
    var speed: AnyView?
    var sleep: AnyView?
    /// iPad and Mac (Apple Music): the column is centred on the screen and
    /// the bottom row goes to the screen's corners (NowPlayingView draws
    /// it), the grabber stays at the top.
    var cornerTools = false
    @ViewBuilder var tools: () -> Tools
    /// A swipe is under way; resets on its own when the system cancels it.
    @GestureState private var swiping = false
    /// The cover moves between its place and the small header.
    @Namespace private var art

    var body: some View {
        VStack(spacing: 0) {
            if cornerTools { Spacer(minLength: Tokens.Spacing.s10) }
            VStack(spacing: 0) {
                if !cornerTools { topBar }
                // a song's cover is wider than the column under it (Apple Music)
                if swap == nil {
                    cover
                        .padding(.horizontal, state.book || cornerTools ? 0 : -Tokens.Spacing.s2)
                        .padding(.bottom, state.book || cornerTools ? 0 : Tokens.Spacing.s3)
                }
            }
            .contentShape(Rectangle())
            .simultaneousGesture(swipe)
            if let swap {
                HStack(spacing: Tokens.Spacing.s3) {
                    smallCover
                    metaText(inHeader: true)
                }
                .padding(.top, state.book ? Tokens.Spacing.s2 : Tokens.Spacing.s4)
                .contentShape(Rectangle())
                .simultaneousGesture(swipe)
                swap.frame(maxHeight: .infinity)
                    .padding(.top, Tokens.Spacing.s2)
                    .transition(.opacity.combined(with: .offset(y: Tokens.Spacing.s10)))
            } else {
                // the whole top area drags (not the scrubber, volume or buttons below)
                // below the cover in priority: the cover takes its full width first
                if !cornerTools {
                    Color.clear.frame(height: 0).frame(maxHeight: .infinity)
                        .layoutPriority(-1)
                        .contentShape(Rectangle())
                        .simultaneousGesture(swipe)
                }
                metaText(inHeader: false)
                    .padding(.top, Tokens.Spacing.s4)
                    .contentShape(Rectangle())
                    .simultaneousGesture(swipe)
                    .transition(.opacity)
            }
            NowPlayingScrubber(actions: actions, duration: state.duration, cuts: state.cuts, book: state.book)
                .overlay(alignment: .bottom) {
                    // between the times, as Apple Music shows its quality mark
                    if state.lossless { PlayerQualityMark(text: "Lossless") }
                }
                .padding(.top, state.book ? Tokens.Spacing.s1 : Tokens.Spacing.s3 + Tokens.Spacing.s0_5)
            // a book has Podcasts' air around its transport
            controls.padding(.top, state.book ? Tokens.Spacing.s10 : Tokens.Spacing.s3)
            SystemVolumeSlider(quiet: !state.book)
                .frame(maxWidth: Tokens.Control.panelWidth)
                .padding(.top, state.book ? Tokens.Spacing.s8 + Tokens.Spacing.s1 : Tokens.Spacing.s4 + Tokens.Spacing.s0_5)
            if cornerTools {
                Spacer(minLength: Tokens.Spacing.s16)
            } else {
                tools()
                    .frame(maxWidth: .infinity)
                    .padding(.top, state.book ? -Tokens.Spacing.s1 : Tokens.Spacing.s2)
            }
        }
        .overlay(alignment: .top) {
            // VoiceOver reaches the grabber first, as at the top of the phone's column
            if cornerTools { topBar.simultaneousGesture(swipe).accessibilitySortPriority(1) }
        }
        .padding(.horizontal, Tokens.Spacing.s8)
        .padding(.bottom, state.book ? Tokens.Spacing.s5 : Tokens.Spacing.s2 + Tokens.Spacing.s0_5)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if showsBackground { NowPlayingBackground(cover: state.cover, calm: !state.book, deep: state.queueOpen) }
        }
        .environment(\.colorScheme, .dark)
        .environment(\.vibrantMedia, !state.book)
        // with the tools in the corners NowPlayingView draws them outside
        // the panel and makes the container around both
        .modifier(NowPlayingContainer(on: !cornerTools, close: actions.close))
        .onChange(of: swiping) { _, on in if !on { actions.dragFinished() } }
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .updating($swiping) { _, on, _ in on = true }
            .onChanged { actions.dragChanged($0.translation) }
            .onEnded { actions.dragEnded($0.translation, $0.predictedEndTranslation) }
    }

    /// The grabber alone (Apple Music): a tap or a swipe down collapses.
    /// VoiceOver also has the escape gesture on the whole panel; the Mac
    /// has Esc and ⌘W.
    private var topBar: some View {
        Button(action: actions.close) {
            Capsule().fill(Tokens.Colors.onMedia3).frame(width: Tokens.Spacing.s16 - Tokens.Spacing.s1, height: Tokens.Spacing.s1)
                .frame(width: Tokens.Control.minHit * 2, height: Tokens.Control.grabberRow)
                // the touch reaches past the thin row
                .contentShape(Rectangle().inset(by: -Tokens.Spacing.s3))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(NowPlayingDismiss.label)
        .keyboardShortcut(.cancelAction)
    }

    private var coverArt: some View {
        RemoteImage(ref: state.cover) {
            ZStack {
                Tokens.Colors.bgElevated
                Image(systemName: state.book ? "headphones" : "music.note")
                    .font(Tokens.Typography.heroSymbol)
                    .imageScale(.large)
                    .foregroundStyle(Tokens.Colors.label3)
            }
        }
    }

    private var cover: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay { coverArt }
            .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous))
            .matchedGeometryEffect(id: "cover", in: art)
            // a paused song's smaller cover lies flat (Apple Music)
            .shadow(color: state.book || state.playing ? Tokens.Colors.shadow : .clear, radius: Tokens.Spacing.s8, y: Tokens.Spacing.s4)
            .frame(maxWidth: Tokens.Control.artworkMax, maxHeight: Tokens.Control.artworkMax)
            .scaleEffect(state.playing ? 1 : Tokens.Control.pausedCover)
            .motion(.spring(duration: Tokens.Duration.cover, bounce: 0.25), value: state.playing)
            .accessibilityHidden(true)
    }

    private var smallCover: some View {
        let size = state.book ? Tokens.Control.smallCover : Tokens.Control.musicHeaderCover
        return Color.clear
            .overlay { coverArt }
            .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.thumb, style: .continuous))
            .matchedGeometryEffect(id: "cover", in: art)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    /// The title block. In a book's small header a long title is cut at the
    /// end (a crawl there showed only its tail); a song's crawls (Apple Music).
    private func metaText(inHeader: Bool) -> some View {
        // a song's crawling title runs up to the star
        HStack(alignment: .center, spacing: state.book ? Tokens.Spacing.s3 : 0) {
            VStack(alignment: .leading, spacing: state.book ? Tokens.Spacing.s0_5 : 0) {
                if !inHeader && !state.caption.isEmpty {
                    Text(state.caption).font(Tokens.Typography.meta).foregroundStyle(Tokens.Colors.onMedia2).lineLimit(1)
                }
                let titleFont = (inHeader ? Tokens.Typography.subsection : Tokens.Typography.pageSubtitle.weight(.semibold))
                if inHeader && state.book {
                    Text(state.title).font(titleFont).foregroundStyle(Tokens.Colors.onMedia).lineLimit(1)
                } else {
                    MarqueeText(text: state.title, font: titleFont, color: Tokens.Colors.onMedia,
                                bleed: state.book || inHeader ? 0 : Tokens.Spacing.s6)
                }
                if !state.subtitle.isEmpty {
                    let font = state.book ? Tokens.Typography.body : (inHeader ? Tokens.Typography.meta : Tokens.Typography.pageSubtitle)
                    if inHeader && state.book {
                        Text(state.subtitle).font(font).foregroundStyle(Tokens.Colors.onMedia2).lineLimit(1)
                    } else {
                        MarqueeText(text: state.subtitle, font: font, color: state.book ? Tokens.Colors.onMedia2 : Tokens.Colors.vibrant,
                                    bleed: state.book || inHeader ? 0 : Tokens.Spacing.s6)
                            .blendMode(state.book ? .normal : .plusLighter)
                    }
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: NowPlayingTrailing.spacing) {
                if let on = state.starred {
                    // Apple Music's star beside the title (also in «Ещё»)
                    Button(action: actions.toggleStar) {
                        Image(systemName: on ? "star.fill" : "star")
                            .font(Tokens.Typography.pageSubtitle)
                            .foregroundStyle(Tokens.Colors.onMedia)
                            // the favourite's soft glow (Apple Music)
                            .shadow(color: on ? Tokens.Colors.onMedia3 : .clear, radius: Tokens.Spacing.s2)
                            .nowPlayingGlyphBox()
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(.plain)
                    .tapFeedback()
                    .accessibilityLabel(on ? L10n.removeFromFavorites : L10n.addToFavorites)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
                if let more { more }
            }
            .fixedSize()
            // the plain «…» reaches past the column's edge (Apple Podcasts and Music)
            .padding(.trailing, state.book ? -Tokens.Spacing.s1 : -(Tokens.Spacing.s1 + Tokens.Spacing.s0_5))
            .offset(y: inHeader ? 0 : (state.book ? Tokens.Spacing.s0_5 : -Tokens.Spacing.s0_5))
        }
    }

    @ViewBuilder private var controls: some View {
        HStack(spacing: 0) {
            if state.book {
                // the ends sit where Apple Podcasts has them
                if let speed { speed.offset(x: -Tokens.Spacing.s1) }
                Spacer(minLength: 0)
                HStack(spacing: Tokens.Spacing.s8 + Tokens.Spacing.s1) {
                    button("gobackward.15", L10n.skipBack(AudioSkip.back), size: Tokens.Typography.bookSkip, action: actions.back)
                    playButton
                    button("goforward.30", L10n.skipForward(AudioSkip.forward), size: Tokens.Typography.bookSkip, action: actions.forward)
                }
                Spacer(minLength: 0)
                // offsets, not padding: the transport between them stays centred
                if let sleep { sleep.offset(x: Tokens.Spacing.s3) }
            } else {
                // Apple Music: previous, play, next; shuffle and repeat live in «Очередь»
                Spacer()
                button("backward.fill", L10n.previousTrack, size: Tokens.Typography.transportSkip, action: actions.previous)
                Spacer()
                playButton
                Spacer()
                button("forward.fill", L10n.nextTrack, size: Tokens.Typography.transportSkip, action: actions.next)
                Spacer()
            }
        }
        .frame(maxWidth: Tokens.Control.panelWidth)
    }

    private var playButton: some View {
        Button(action: actions.togglePlay) {
            // the symbol follows the tap (isPlaying) and morphs; a stall
            // shorter than the spinner's delay shows nothing
            PlayPauseIcon(playing: state.playing, waiting: state.waiting,
                          font: state.book ? Tokens.Typography.bookPlay : Tokens.Typography.transportPlay,
                          size: state.book ? Tokens.Control.bookPlayBox : Tokens.Control.playBox, spinnerSize: .regular)
                // Apple Music's pause stands taller than its play
                .scaleEffect(!state.book && state.playing ? Tokens.Control.pauseScale : 1)
                .motion(.snappy(duration: Tokens.Duration.quick), value: state.playing)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tapFeedback()
        .accessibilityLabel(state.playing ? L10n.pause : L10n.playAction)
        .accessibilityActions {
            if state.book {
                Button(L10n.previousChapter, action: actions.previousChapter)
                Button(L10n.nextChapter, action: actions.nextChapter)
            }
        }
    }

    private func button(_ systemImage: String, _ label: String, size: Font, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(size)
                .modifier(SkipCentring(systemImage: systemImage))
                .foregroundStyle(Tokens.Colors.onMedia)
                .frame(minWidth: Tokens.Control.minHit, minHeight: Tokens.Control.minHit)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

extension NowPlayingPanel where Swap == EmptyView {
    init(state: NowPlayingState, actions: NowPlayingActions, showsBackground: Bool = true, more: AnyView? = nil,
         speed: AnyView? = nil, sleep: AnyView? = nil, cornerTools: Bool = false, @ViewBuilder tools: @escaping () -> Tools) {
        self.init(state: state, actions: actions, showsBackground: showsBackground, swap: nil, more: more, speed: speed, sleep: sleep,
                  cornerTools: cornerTools, tools: tools)
    }
}

/// The music player's bottom row (Apple Music): «Текст песни», AirPlay and
/// «Очередь». The song's «Ещё» sits beside the title (`SongMoreButton`);
/// `menuItems` are its items. Lyrics are dimmed when the song has none.
///
/// Equatable on what it shows: a drag of the card and the star rebuild the page
/// around it, with new closures each time.
struct NowPlayingMusicTools<Route: View>: View, Equatable {
    var song: TrackDTO?
    var model: AppModel?
    var queueOpen: Bool
    var onQueue: () -> Void
    var lyricsOpen = false
    var onLyrics: (() -> Void)?
    /// iPad and Mac (Apple Music): AirPlay in the left corner, lyrics and
    /// the queue in the right one.
    var corners = false
    @ViewBuilder var route: () -> Route

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.song == b.song && a.queueOpen == b.queueOpen && a.lyricsOpen == b.lyricsOpen && a.corners == b.corners && a.model === b.model
    }

    /// The «Ещё» items for the song that plays (none with nothing loaded).
    var menuItems: [SongMenuAction] {
        guard let song else { return [] }
        return SongMenuAction.actions(for: model?.shown(song) ?? song,
                                      save: model.map { SongSaveState.of(trackId: song.id, center: $0.downloadCenter) })
    }

    var body: some View {
        if corners {
            HStack(spacing: Tokens.Spacing.s4) {
                route()
                Spacer()
                lyricsToggle
                PlayerToolButton(systemImage: "list.bullet", label: L10n.queue, on: queueOpen, action: onQueue)
            }
        } else {
            // three equal slots, a little wider than the column (Apple Music)
            HStack(spacing: 0) {
                lyricsToggle.frame(maxWidth: .infinity)
                route().opacity(Tokens.Opacity.quietGlyph).frame(maxWidth: .infinity)
                PlayerToolButton(systemImage: "list.bullet", label: L10n.queue, on: queueOpen, action: onQueue)
                    .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, -(Tokens.Spacing.s1 + Tokens.Spacing.s0_5))
        }
    }

    private var lyricsToggle: some View {
        PlayerToolButton(systemImage: "quote.bubble", label: L10n.lyrics, on: lyricsOpen, action: onLyrics ?? {})
            .disabled(onLyrics == nil || song?.hasLyrics != true)
    }
}

/// «Ещё» of the song that plays, beside its star. Equatable on the song:
/// a menu re-built while open (the page around it changed) flickers.
struct SongMoreButton: View, Equatable {
    var song: TrackDTO
    var model: AppModel?

    nonisolated static func == (a: Self, b: Self) -> Bool { a.song == b.song && a.model === b.model }

    var body: some View {
        if let model {
            Menu {
                NowPlayingSongMenu(song: song, model: model)
            } label: {
                Self.label
            }
            // the quick actions stay on top even when the menu opens upwards
            .menuOrder(.fixed)
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .frame(width: NowPlayingTrailing.size, height: NowPlayingTrailing.size)
            .fixedSize()
            .accessibilityIdentifier("now-playing-more")
        } else {
            Self.label
        }
    }

    static var label: some View { NowPlayingMoreLabel(large: true) }
}

/// «Ещё» of the audiobook that plays: its page and the device save.
struct BookMoreButton: View, Equatable {
    var book: BookDetail
    var model: AppModel
    /// «Закладки» here when the bottom row has «Расшифровка» instead.
    var bookmarks: (() -> Void)?

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.book.card.id == b.book.card.id && a.book.transcript == b.book.transcript && a.model === b.model
    }

    var body: some View {
        Menu {
            BookMoreItems(book: book, model: model, bookmarks: bookmarks)
        } label: {
            NowPlayingMoreLabel()
        }
        .menuOrder(.fixed)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .frame(width: NowPlayingTrailing.size, height: NowPlayingTrailing.size)
        .fixedSize()
        .accessibilityIdentifier("now-playing-more")
    }
}

private struct BookMoreItems: View {
    var book: BookDetail
    var model: AppModel
    var bookmarks: (() -> Void)?

    var body: some View {
        let request = DownloadRequest.book(book)
        let state = model.downloadCenter.phase(for: request.key)
        if let bookmarks { Button(L10n.bookmarks, systemImage: "bookmark", action: bookmarks) }
        Button(L10n.goToBook, systemImage: "book") { model.openFromPlayer(.audiobook(book.card.id)) }
        ForEach(SaveText.actions(state, keep: nil), id: \.title) { action in
            Button(action.title, systemImage: action.systemImage) { model.saveAction(action, request: request) }
                .disabled(action == .save && model.serverUnavailable)
        }
    }
}

/// «Сейчас играет»'s «…», in Apple Music's order: two quick actions on top
/// («В избранное», «В плейлист»; no «Поделиться»: the app has no link to
/// share), the queue, «Перейти к альбому» and «Перейти к артисту» with the
/// names under them, the sound and the queue's clearing, then the device save.
struct NowPlayingSongMenu: View {
    var song: TrackDTO
    var model: AppModel

    var body: some View {
        let song = model.shown(song)
        let offline = model.serverUnavailable
        let actions = SongMenuAction.actions(for: song, save: SongSaveState.of(trackId: song.id, center: model.downloadCenter))
        ControlGroup {
            Button { run(.star(song.starred)) } label: {
                Label(song.starred ? L10n.removeFromFavorites : L10n.addToFavorites, systemImage: song.starred ? "star.slash.fill" : "star")
            }
            .disabled(SongMenuAction.star(song.starred).disabled(offline: offline))
            Button { run(.addToPlaylist) } label: { Label(L10n.toPlaylist, systemImage: SongMenuAction.addToPlaylist.systemImage) }
                .disabled(SongMenuAction.addToPlaylist.disabled(offline: offline))
        }
        Section { items(actions.filter { [.playNext, .append].contains($0) }, offline: offline) }
        Section {
            if actions.contains(.album) {
                Button { run(.album) } label: {
                    Text(L10n.goToAlbum)
                    Text(Self.menuLine(song.album))
                    Image(systemName: SongMenuAction.album.systemImage)
                }
            }
            if actions.contains(.artist) {
                Button { run(.artist) } label: {
                    Text(L10n.goToArtist)
                    Text(Self.menuLine(song.artist))
                    Image(systemName: SongMenuAction.artist.systemImage)
                }
            }
        }
        Section {
            LevelingMenu(player: model.audio)
            if model.queueOpen && !QueueText.upcoming(model.audio).isEmpty {
                Button(L10n.clearQueue, systemImage: "trash", role: .destructive) { model.audio.clearUpcoming() }
            }
        }
        Section { items(actions.filter { [.save, .cancelSave, .removeSaved].contains($0) }, offline: offline) }
    }

    /// A name under a menu item holds one line (Apple Music cuts it): the
    /// system menu wraps whatever it is given, whatever the line limit.
    static func menuLine(_ name: String, limit: Int = 22) -> String {
        guard name.count > limit else { return name }
        return name.prefix(limit - 1).trimmingCharacters(in: .whitespaces) + "\u{2026}"
    }

    private func items(_ actions: [SongMenuAction], offline: Bool) -> some View {
        ForEach(actions, id: \.self) { action in
            Button { run(action) } label: { Label(action.title, systemImage: action.systemImage) }
                .disabled(action.disabled(offline: offline))
        }
    }

    private func run(_ action: SongMenuAction) {
        let song = model.shown(song)
        let model = model
        Task {
            if let message = await action.perform(song: song, model: model) {
                model.audio.showError(message)
            }
        }
    }
}

extension NowPlayingMusicTools where Route == EmptyView {
    init(song: TrackDTO?, model: AppModel?, queueOpen: Bool, onQueue: @escaping () -> Void) {
        self.init(song: song, model: model, queueOpen: queueOpen, onQueue: onQueue) { EmptyView() }
    }
}

/// Collapsing «Сейчас играет» like Apple Music: a tap on the grabber, or a downward swipe that goes far or fast enough.
enum NowPlayingDismiss {
    static var label: String { L10n.collapse }
    /// A released swipe: the card and the library behind it move together.
    static let settle = Animation.easeOut(duration: Tokens.Duration.brisk)
    /// Points down that collapse on release.
    static let distance: CGFloat = 120
    /// Where the swipe would come to rest (its speed) that also collapses.
    static let predicted: CGFloat = 320

    /// The direction is decided by the drag's first movement: one that starts
    /// sideways never collapses, even if it turns down later.
    static func starts(_ firstTranslation: CGSize) -> Bool {
        follows(firstTranslation)
    }

    /// The swipe counts only while it goes down more than sideways (the
    /// scrubber and the controls keep their horizontal drags).
    static func follows(_ translation: CGSize) -> Bool {
        translation.height > 0 && translation.height * 1.5 > abs(translation.width)
    }

    /// How far the screen follows the finger (never up).
    static func offset(_ translation: CGSize) -> CGFloat {
        follows(translation) ? translation.height : 0
    }

    /// On release: collapse, or spring back.
    static func closes(translation: CGSize, predictedEnd: CGSize) -> Bool {
        guard follows(translation) else { return false }
        return translation.height >= distance || predictedEnd.height >= predicted
    }
}

/// The lyrics of the song that plays. Its own view: it follows the song, the
/// page around it does not.
private struct NowPlayingLyrics: View {
    var model: AppModel

    var body: some View {
        LyricsView(trackId: model.audio.currentTrack?.id ?? 0, api: model.api, clock: { model.audio.time },
                   onSeek: { t in Task { await model.audio.seek(to: t) } },
                   canAdjust: model.canAdjustLyrics)
    }
}

/// «Сейчас играет» over everything (web NowPlaying.tsx), opened from the
/// mini player. iPhone: one column where the queue takes the cover's
/// place; iPad and Mac: the queue in a second column.
struct NowPlayingView: View {
    @Bindable var model: AppModel
    /// The AirPlay glyph is UIKit's and ignores Dynamic Type: it grows with
    /// the tool glyphs beside it (title3), as far as their 44-pt frames allow.
    @ScaledMetric(relativeTo: .title3) private var routeScale: CGFloat = 1
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var wide: Bool { sizeClass == .regular }
    #else
    private let wide = true
    #endif
    /// The swipe down that is collapsing the screen.
    @State private var drag: CGFloat = 0
    /// This drag started downward (nil before its first movement).
    @State private var dragDown: Bool?
    /// The screen's height: a released swipe carries the card past it.
    @State private var height: CGFloat = 0
    /// The scrubber is held.
    @State private var scrubbing = false
    /// «Текст песни» takes the cover's place (or the second column).
    @State private var lyricsOpen = false
    /// A book: its chapters take the cover's place.
    @State private var chaptersOpen = false
    /// A book with a transcript: its text takes the cover's place.
    @State private var transcriptOpen = false
    @State private var bookmarksOpen = false
    /// The card has finished sliding in.
    @State private var settled = false
    /// The status bar's height, read while the card is docked.
    @State private var topInset: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let audio = model.audio
        Group {
            if var state = NowPlayingState(audio, queueOpen: model.queueOpen && audio.content == .music) {
                let _ = state.starred = audio.content == .music ? audio.currentTrack.map { model.shown($0).starred } : nil
                content(state)
                    .offset(y: drag)
            } else {
                Tokens.Colors.stage.onAppear { model.nowPlayingOpen = false }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { if drag == 0 { topInset = $0 } }
        // every opening starts docked: a drag the system cancelled (or a
        // close by the grabber) must not leave the card part way down
        .onAppear { resetDrag() }
        .task {
            guard (try? await Task.sleep(for: .seconds(Tokens.Duration.cover))) != nil else { return }
            settled = true
        }
        .onDisappear { settled = false }
        .onChange(of: scenePhase) { _, phase in if phase != .active { resetDrag() } }
        .preferredColorScheme(.dark)
        .tint(Tokens.Colors.onMedia)
        .environment(\.apiClient, model.api)
        .onChange(of: audio.content) { _, c in if c == nil { model.nowPlayingOpen = false } }
        // the queue's copy of the song may be old: «Ещё» shows its star now
        .task(id: audio.content == .music ? audio.currentTrack?.id : nil) {
            if audio.content == .music, let id = audio.currentTrack?.id { await model.refreshStar(of: id) }
        }
        .addToPlaylistSheet(model: model, host: .nowPlaying)
        .modifier(AudiobookBookmarksSheetHost(model: model, open: $bookmarksOpen))
    }

    /// The card rounds to the device's corners as soon as it is pulled down.
    /// Square once it fills the screen (Apple Podcasts and Music), round
    /// while it slides in and while it is dragged down.
    private var corner: CGFloat { (settled ? min(drag / Tokens.Spacing.s4, 1) : 1) * Tokens.Radius.device }

    /// Lyrics of the song that plays (music only; the queue wins).
    private var showsLyrics: Bool {
        lyricsOpen && model.audio.content == .music && !model.queueOpen
    }

    private var showsChapters: Bool { chaptersOpen && model.audio.content == .audiobook }

    private var hasTranscript: Bool { model.audio.content == .audiobook && model.audio.book?.transcript == "ready" }

    private var showsTranscript: Bool { transcriptOpen && hasTranscript }

    /// What takes the cover's place (or the second column); nil: the cover.
    private func swapped(_ state: NowPlayingState) -> AnyView? {
        if state.queueOpen { return AnyView(QueueView(model: model, hideNow: !wide)) }
        if showsLyrics { return AnyView(NowPlayingLyrics(model: model)) }
        if showsChapters { return AnyView(PlayerChapterList(model: model)) }
        if showsTranscript, let book = model.audio.book { return AnyView(PlayerTranscript(model: model, book: book).id(book.card.id)) }
        return nil
    }

    /// Opening or closing a page: the cover moves, the page fades in.
    private func animate(_ change: () -> Void) {
        Motion.run(.spring(duration: Tokens.Duration.sheet), reduce: reduceMotion, change)
    }

    @ViewBuilder private func content(_ state: NowPlayingState) -> some View {
        let page = swapped(state)
        if wide, let page {
            HStack(spacing: 0) {
                panel(state, swap: nil).frame(maxWidth: Tokens.Control.sidePanelWidth)
                page
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Tokens.Spacing.s8)
                    .padding(.trailing, Tokens.Spacing.s6)
            }
            .background { NowPlayingBackground(cover: state.cover, corner: corner, top: topInset, calm: !state.book, deep: state.queueOpen) }
        } else {
            panel(state, swap: page, cornerTools: wide)
                .frame(maxWidth: wide ? Tokens.Control.sheetWidth : .infinity)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .bottom) {
                    if wide {
                        tools(state, corners: true)
                            .padding(.horizontal, Tokens.Spacing.s8)
                            .padding(.bottom, Tokens.Spacing.s6)
                    }
                }
                // the corner tools inside «Сейчас играет» with the panel
                .modifier(NowPlayingContainer(on: wide, close: { model.nowPlayingOpen = false }))
                // the colours run under the status bar (Apple Podcasts)
                .background { NowPlayingBackground(cover: state.cover, corner: corner, top: topInset, calm: !state.book, deep: state.queueOpen) }
        }
    }

    /// A swipe down in the top area collapses the player; a short one springs back.
    private func dragChanged(_ t: CGSize) {
        if dragDown == nil { dragDown = NowPlayingDismiss.starts(t) }
        drag = dragDown == true && !scrubbing ? max(t.height, 0) : 0
        model.nowPlayingDrag = min(drag / Tokens.Control.playerDismissTravel, 1)
    }

    /// Docked, the library dimmed fully behind.
    private func resetDrag() {
        dragDown = nil
        drag = 0
        model.nowPlayingDrag = 0
    }

    /// A drag that ended without `dragEnded` (the system took the touch:
    /// Notification Center, Control Center, a call) springs back. It used
    /// to leave the card where the finger was, half way down the screen,
    /// with the library behind it undimmed (`nowPlayingDrag` stayed 1).
    private func dragFinished() {
        Task { @MainActor in
            guard dragDown != nil else { return } // dragEnded ran
            dragDown = nil
            Motion.run(NowPlayingDismiss.settle, reduce: reduceMotion) {
                drag = 0
                model.nowPlayingDrag = 0
                model.nowPlayingSettle += 1
            }
        }
    }

    private func dragEnded(_ t: CGSize, _ predicted: CGSize) {
        let down = dragDown == true && !scrubbing
        dragDown = nil
        if down, NowPlayingDismiss.closes(translation: t, predictedEnd: predicted) {
            // as in Music, the card goes on down from where the finger left
            // it while the library comes forward; then the cover closes
            // without a second slide (the system one restarted from the top)
            withAnimation(reduceMotion ? nil : NowPlayingDismiss.settle) {
                drag = max(height, drag) + Tokens.Spacing.s8
                model.nowPlayingDrag = 1
                model.nowPlayingSettle += 1
            } completion: {
                var closing = Transaction()
                closing.disablesAnimations = true
                withTransaction(closing) {
                    model.nowPlayingOpen = false
                    model.nowPlayingDrag = 0
                }
            }
        } else {
            Motion.run(NowPlayingDismiss.settle, reduce: reduceMotion) {
                drag = 0
                model.nowPlayingDrag = 0
                model.nowPlayingSettle += 1
            }
        }
    }

    /// AirPlay, speakers first (music and audiobooks): iOS routes the audio
    /// session, the Mac the engine's player.
    private var routeButton: some View {
        RoutePickerView(player: model.audio.routePlayer, style: .audio)
            .frame(width: Tokens.Control.minHit, height: Tokens.Control.minHit)
            // the system draws it smaller than the glyphs beside it
            .scaleEffect(min(routeScale * Tokens.Control.routeGlyphScale, 1.4))
    }

    /// The bottom row: music «Текст песни», AirPlay, «Очередь»; a book
    /// «Расшифровка» (else «Закладки», which then moves into «Ещё»), AirPlay
    /// and «Главы». `corners`: AirPlay on the left, the
    /// rest on the right (iPad and Mac).
    @ViewBuilder private func tools(_ state: NowPlayingState, corners: Bool) -> some View {
        let audio = model.audio
        if state.book {
            let chapters = PlayerToolButton(systemImage: "list.bullet", label: L10n.chapters, on: showsChapters) {
                animate {
                    transcriptOpen = false
                    chaptersOpen.toggle()
                }
            }
            .disabled(audio.timeline?.chapters.isEmpty != false)
            let leading = Group {
                if hasTranscript {
                    PlayerToolButton(systemImage: "quote.bubble", label: L10n.transcript, on: showsTranscript) {
                        animate {
                            chaptersOpen = false
                            transcriptOpen.toggle()
                        }
                    }
                } else {
                    PlayerToolButton(systemImage: "bookmark", label: L10n.bookmarks) { bookmarksOpen = true }
                }
            }
            if corners {
                HStack(spacing: Tokens.Spacing.s4) {
                    routeButton
                    Spacer()
                    leading
                    chapters
                }
            } else {
                HStack(spacing: 0) {
                    leading.frame(maxWidth: .infinity)
                    routeButton.frame(maxWidth: .infinity)
                    chapters.frame(maxWidth: .infinity)
                }
            }
        } else {
            NowPlayingMusicTools(song: audio.currentTrack, model: model, queueOpen: model.queueOpen,
                                 onQueue: {
                                     animate {
                                         lyricsOpen = false
                                         model.queueOpen.toggle()
                                     }
                                 },
                                 lyricsOpen: showsLyrics,
                                 onLyrics: {
                                     animate {
                                         model.queueOpen = false
                                         lyricsOpen.toggle()
                                     }
                                 },
                                 corners: corners) {
                routeButton
            }
            .equatable()
        }
    }

    private func panel(_ state: NowPlayingState, swap: AnyView?, cornerTools: Bool = false) -> some View {
        let audio = model.audio
        let actions = NowPlayingActions(
            close: { model.nowPlayingOpen = false },
            togglePlay: { audio.togglePlay() },
            previous: { Task { await audio.previous() } },
            next: { Task { await audio.next() } },
            back: { Task { await audio.skip(-Double(AudioSkip.back)) } },
            forward: { Task { await audio.skip(Double(AudioSkip.forward)) } },
            previousChapter: { Task { await audio.previousChapter() } },
            nextChapter: { Task { await audio.nextChapter() } },
            seek: { t in Task { await audio.seek(to: t) } },
            scrubbing: { on in
                scrubbing = on
                if on { drag = 0 }
            },
            dragChanged: dragChanged,
            dragEnded: dragEnded,
            dragFinished: dragFinished,
            toggleStar: {
                guard let song = audio.currentTrack.map({ model.shown($0) }) else { return }
                Task {
                    if let message = await SongMenuAction.star(song.starred).perform(song: song, model: model) {
                        audio.showError(message)
                    }
                }
            },
            time: { audio.time },
            chapterTitle: audio.content == .audiobook
                ? { BookChapterText.scrubTitle(audio.timeline?.chapters ?? [], at: $0) } : nil)
        let close = CloseNowPlaying { model.nowPlayingOpen = false }
        let more: AnyView? = switch audio.content {
        case .music?: audio.currentTrack.map { AnyView(SongMoreButton(song: $0, model: model).equatable()) }
        case .audiobook?: audio.book.map { book in
            AnyView(BookMoreButton(book: book, model: model, bookmarks: book.transcript == "ready" ? { bookmarksOpen = true } : nil).equatable())
        }
        case nil: nil
        }
        return NowPlayingPanel(state: state, actions: actions, showsBackground: false,
                               swap: swap.map { AnyView($0.environment(\.closeNowPlaying, close)) }, more: more,
                               speed: state.book ? AnyView(SpeedMenu(model: model)) : nil,
                               sleep: state.book ? AnyView(SleepMenu(player: audio)) : nil,
                               cornerTools: cornerTools && swap == nil) {
            tools(state, corners: false)
        }
        .overlay(alignment: .top) {
            if let text = audio.error ?? audio.toast ?? audio.notice {
                Toast(text: text)
                    .padding(.top, Tokens.Spacing.s12)
            }
        }
    }
}

/// «Сейчас играет» as one VoiceOver container with the escape gesture.
private struct NowPlayingContainer: ViewModifier {
    var on: Bool
    var close: () -> Void

    func body(content: Content) -> some View {
        if on {
            content
                .accessibilityElement(children: .contain)
                .accessibilityLabel(L10n.nowPlaying)
                .accessibilityAction(.escape, close)
        } else {
            content
        }
    }
}

