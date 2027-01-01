#if DEBUG
import SwiftUI
import VaultCore

/// The whole component palette on one screen (demo route `components`,
/// snapshot `app-c-components`): tokens, buttons, rows, surfaces, glass.
/// Every screen takes its parts from here; review the palette, not the screens.
/// `ComponentsCatalogContent` is what a snapshot renders; `ComponentsCatalogLive`
/// holds the parts that need a live screen (scrolling, a navigation stack, a
/// spinner, a menu): the route shows both.
struct ComponentsCatalog: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Spacing.s8) {
                ComponentsCatalogContent()
                ComponentsCatalogRows()
                ComponentsCatalogLive()
            }
            .padding(.horizontal, Tokens.Spacing.gutter)
            .padding(.vertical, Tokens.Spacing.s4)
        }
        .scrollIndicators(.hidden)
        .background(Tokens.Colors.bg)
    }
}

struct ComponentsCatalogContent: View {
    private static let colors: [(String, Color)] = [
        ("bg", Tokens.Colors.bg), ("bgRaised", Tokens.Colors.bgRaised), ("bgElevated", Tokens.Colors.bgElevated),
        ("fill3", Tokens.Colors.fill3), ("label", Tokens.Colors.label), ("label2", Tokens.Colors.label2),
        ("label3", Tokens.Colors.label3), ("accent", Tokens.Colors.accent), ("red", Tokens.Colors.red),
        ("green", Tokens.Colors.green), ("orange", Tokens.Colors.orange), ("scrim", Tokens.Colors.scrim),
    ]

    private static let type: [(String, Font)] = [
        ("eyebrow", Tokens.Typography.eyebrow), ("pageTitle", Tokens.Typography.pageTitle),
        ("pageSubtitle", Tokens.Typography.pageSubtitle), ("section", Tokens.Typography.section),
        ("subsection", Tokens.Typography.subsection), ("body", Tokens.Typography.body), ("meta", Tokens.Typography.meta),
        ("button", Tokens.Typography.button), ("caption", Tokens.Typography.caption), ("badge", Tokens.Typography.badge),
    ]

    private static let track = TrackDTO(id: 1, title: "Fixture Track", artist: "Fixture Artist", artistId: 1, albumId: 1,
                                        album: "Fixture Album", durationMs: 71_000, fileId: 1)

    private static let sendTargets = [
        SendTarget(deviceKey: "k1", name: "Living Room", profile: .init(id: 1, name: "Family"), lastSeen: .distantPast),
        SendTarget(deviceKey: "k2", name: "Bedroom", profile: .init(id: 2, name: "Kids"), lastSeen: .distantPast),
    ]

    private static let togetherMembers = [
        TogetherMember(id: 1, name: "Mom", avatar: "grad-1", status: "joined"),
        TogetherMember(id: 2, name: "Sasha", avatar: "grad-2", status: "joined"),
        TogetherMember(id: 3, name: "Dad", avatar: "grad-3", status: "invited"),
    ]

    /// A full room: on a narrow width the capsule shows three faces and «+N».
    private static let togetherCrowd = togetherMembers + [
        TogetherMember(id: 4, name: "Liza", avatar: "grad-4", status: "joined"),
        TogetherMember(id: 5, name: "Kostya", avatar: "grad-1", status: "joined"),
        TogetherMember(id: 6, name: "Granny", avatar: "grad-2", status: "joined"),
    ]

    private static let togetherPeople = [
        TogetherPerson(id: 2, name: "Sasha", avatar: "grad-2"),
        TogetherPerson(id: 3, name: "Dad", avatar: "grad-3"),
        TogetherPerson(id: 4, name: "Liza", avatar: "grad-4"),
        TogetherPerson(id: 5, name: "Kostya", avatar: "grad-1", isKid: true, ok: false, reason: "a 16+ film is not for him"),
    ]

    private static let paragraph = TranscriptParagraph(id: 0, heading: nil, segments: [
        TranscriptSegment(startMs: 0, endMs: 900, text: "What is being said is bright."),
        TranscriptSegment(startMs: 2_000, endMs: 3_000, text: "What comes next is dim."),
    ])

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s8) {
            Text(verbatim: "Vault · components").font(Tokens.Typography.screenTitle).foregroundStyle(Tokens.Colors.label)

            group("Colors") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: Tokens.Card.swatchGrid), spacing: Tokens.Spacing.s2)], spacing: Tokens.Spacing.s2) {
                    ForEach(Self.colors, id: \.0) { name, color in
                        VStack(spacing: Tokens.Spacing.s1) {
                            RoundedRectangle(cornerRadius: Tokens.Radius.cardSmall, style: .continuous)
                                .fill(color)
                                .frame(height: Tokens.Spacing.s10)
                                .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.cardSmall, style: .continuous)
                                    .strokeBorder(Tokens.Colors.hairline, lineWidth: Tokens.Stroke.hairline))
                            Text(verbatim: name).font(Tokens.Typography.badge).foregroundStyle(Tokens.Colors.label2)
                        }
                    }
                }
            }

            group("Typography") {
                VStack(alignment: .leading, spacing: Tokens.Spacing.s1) {
                    ForEach(Self.type, id: \.0) { name, font in
                        HStack(alignment: .firstTextBaseline) {
                            Text(L10n.listen).font(font).foregroundStyle(Tokens.Colors.label)
                            Spacer()
                            Text(verbatim: name).font(Tokens.Typography.badge).foregroundStyle(Tokens.Colors.label3)
                        }
                    }
                }
            }

            group("Spacing (4 pt grid)") {
                HStack(alignment: .bottom, spacing: Tokens.Spacing.s2) {
                    ForEach([Tokens.Spacing.s1, Tokens.Spacing.s2, Tokens.Spacing.s3, Tokens.Spacing.s4, Tokens.Spacing.s5,
                             Tokens.Spacing.s6, Tokens.Spacing.s8, Tokens.Spacing.s10], id: \.self) { v in
                        VStack(spacing: Tokens.Spacing.s1) {
                            Rectangle().fill(Tokens.Colors.accent).frame(width: v, height: v)
                            Text(verbatim: "\(Int(v))").font(Tokens.Typography.badge).foregroundStyle(Tokens.Colors.label2)
                        }
                    }
                }
            }

            group("Page header") {
                VStack(spacing: Tokens.Spacing.s4) {
                    PageTitleBlock(eyebrow: "Album", title: "Fixture Album", subtitle: "Fixture Artist", subtitleAction: {},
                                   lines: [MetaLine.text(["Rock", "2020", "Lossless"])])
                    ListenShuffleButtons(disabled: false, onListen: {}, onShuffle: {})
                }
                .frame(maxWidth: .infinity)
            }

            group("Buttons") {
                VStack(alignment: .leading, spacing: Tokens.Spacing.s3) {
                    ActionButton(L10n.watch, systemImage: "play.fill", role: .primary, fill: true) {}
                    ActionRow {
                        ActionButton(L10n.wantToRead, systemImage: "plus") {}
                        IconButton(systemImage: "arrow.down.circle", label: L10n.saveToDevice) {}
                        IconButton(systemImage: "ellipsis", label: L10n.more) {}
                    }
                    ActionRow {
                        ActionButton(L10n.cancel, size: .compact) {}
                        ActionButton(L10n.signIn, role: .accent, size: .compact) {}
                        ActionButton(L10n.retry, size: .compact) {}.disabled(true)
                    }
                    // a title page's row: one line in the pill, or two; the circles are as tall
                    PlayRow {
                        ActionButton(L10n.watch, systemImage: "play.fill", role: .primary, fill: true) {}
                    } circles: {
                        IconButton(systemImage: "plus", label: L10n.wantToWatch) {}
                        IconButton(systemImage: "ellipsis", label: L10n.more) {}
                    }
                    HStack(spacing: Tokens.Spacing.s2) {
                        ShuffleAllButton {}
                        ChipButton(L10n.genres) {}
                        SpeedLabel(rate: 1.25, tone: .page)
                    }
                    HStack(spacing: Tokens.Spacing.s3) {
                        SaveButton(state: .none, style: .icon, size: .compact, kind: .album)
                        SaveButton(state: .preparing(0.2), style: .icon, size: .compact, kind: .album)
                        SaveButton(state: .done, style: .icon, size: .compact, kind: .album)
                        SaveButton(state: .failed(.noSpace), style: .icon, size: .compact, kind: .album)
                        IconButton(systemImage: "ellipsis", label: L10n.more, size: .compact) {}
                    }
                    // the toolbar's downloads count (in the bar it sits in the system glass)
                    HStack(spacing: Tokens.Spacing.s3) {
                        DownloadsBadge(count: 1) {}
                        DownloadsBadge(count: 12) {}
                    }
                    HStack(spacing: Tokens.Spacing.s4) {
                        TextLink(L10n.howToSetUpServer) {}
                        TextLink(L10n.privacyPolicy) {}
                    }
                }
            }

            group("Over video (mediaButtonStyle, 44 pt)") {
                HStack(spacing: Tokens.Spacing.s3) {
                    Button {} label: { Image(systemName: "xmark").iconGlyph() }
                        .mediaButtonStyle(.circle)
                        .accessibilityLabel(L10n.closePlayer)
                    Button {} label: { Image(systemName: "ellipsis").iconGlyph() }
                        .mediaButtonStyle(.circle)
                        .accessibilityLabel(L10n.more)
                    // a symbol with an optical offset (PiP, subtitles) comes through this one
                    MediaCircleButton(systemImage: "pip.enter", label: L10n.pictureInPicture) {}
                    MediaCircleButton(systemImage: "captions.bubble", label: L10n.tvAudioAndSubtitles) {}
                    MediaCircleButton(systemImage: "shareplay", label: L10n.togetherTitle) {}
                    Button(L10n.upNext) {}
                        .mediaButtonStyle(.capsule)
                }
                .padding(Tokens.Spacing.s3)
                .background(Tokens.Colors.stage)
                // the film player's timeline (ThinBar, not thick): idle and held
                VStack(spacing: Tokens.Spacing.s3) {
                    ThinBar(fraction: 0.4, held: false, onChange: { _ in }, onEnd: { _ in })
                    ThinBar(fraction: 0.4, held: true, onChange: { _ in }, onEnd: { _ in })
                }
                .frame(height: Tokens.Control.minHit * 2)
                .padding(Tokens.Spacing.s3)
                .background(Tokens.Colors.stage)
                // the system slider with end symbols and a mark at every stop (the balance card's)
                TickedSlider(value: .constant(TogetherBalance.defaultValue), label: L10n.togetherBalanceSlider,
                             minimumSymbol: "film", maximumSymbol: "person.2.wave.2", step: TogetherBalanceCard.step,
                             valueLabel: { L10n.percent(Int(($0 * 100).rounded())) })
                    .padding(Tokens.Spacing.s3)
                    .background(Tokens.Colors.stage)
            }

            group(L10n.continueOnTV) {
                VStack(alignment: .leading, spacing: Tokens.Spacing.s3) {
                    HStack(spacing: Tokens.Spacing.s3) {
                        SendToTVIcon()
                        Button {} label: { SendToTVIcon() }
                            .mediaButtonStyle(.circle)
                            .accessibilityLabel(L10n.continueOnTV)
                    }
                    .padding(Tokens.Spacing.s3)
                    .background(Tokens.Colors.stage)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(L10n.sendToTitle)
                            .font(Tokens.Typography.subsection)
                            .foregroundStyle(Tokens.Colors.label)
                            .padding(.horizontal, Tokens.Spacing.s4)
                            .padding(.top, Tokens.Spacing.s3)
                        SendToTVList(targets: Self.sendTargets) { _ in }
                    }
                    .surface()
                    SendToTVToast(notice: .init(text: L10n.sentTo(Self.sendTargets[0].name), isError: false))
                }
            }

            group(L10n.togetherTitle) {
                VStack(alignment: .leading, spacing: Tokens.Spacing.s3) {
                    VStack(spacing: Tokens.Spacing.s3) {
                        // «Звук» open: the balance card under the capsule, as wide as it (TickedSlider: the system slider)
                        TogetherCapsule(members: Self.togetherMembers, speaking: [2], micOn: true, micDenied: false, offline: false, soundOpen: true,
                                        balance: .constant(TogetherBalance.defaultValue), onSound: {}, onMic: {}, onReact: {}, onLeave: {})
                        TogetherCapsule(members: Self.togetherMembers, speaking: [], micOn: false, micDenied: true, offline: true, voiceReady: false,
                                        onSound: {}, onMic: {}, onReact: {}, onLeave: {})
                        TogetherCapsule(members: Self.togetherCrowd, speaking: [6], micOn: true, micDenied: false, offline: true,
                                        onSound: {}, onMic: {}, onReact: {}, onLeave: {})
                        TogetherReactionPicker(emojis: TogetherProtocol.reactions) { _ in }
                        TogetherNote(text: L10n.togetherSpeaking(Self.togetherMembers[1].name), member: Self.togetherMembers[1], speaking: true)
                        TogetherNote(text: L10n.togetherCaptionPause(Self.togetherMembers[2].name), member: Self.togetherMembers[2])
                        TogetherFloatingReactions(items: [.init(id: 1, emoji: TogetherProtocol.reactions[0], name: "Sasha"),
                                                          .init(id: 2, emoji: TogetherProtocol.reactions[1], name: "Dad")])
                    }
                    .frame(maxWidth: .infinity)
                    .padding(Tokens.Spacing.s3)
                    .background(Tokens.Colors.stage)
                    TogetherWaitCard(names: [Self.togetherMembers[2].name],
                                     rows: [.init(member: Self.togetherMembers[0], state: .ready),
                                            .init(member: Self.togetherMembers[1], state: .buffering),
                                            .init(member: Self.togetherMembers[2], state: .expected)],
                                     canStartWithout: true, onStartWithout: {})
                        .frame(maxWidth: .infinity)
                        .padding(Tokens.Spacing.s3)
                        .background(Tokens.Colors.stage)
                    TogetherBanner(from: TogetherProfile(id: 1, name: "Mom", avatar: "grad-1"), title: "Fixture Film",
                                   onWatch: {}, onLater: {})
                    TogetherInviteContent(title: "Fixture Film", place: L10n.togetherFrom(L10n.clock(4_360)),
                                          phase: .people(Self.togetherPeople), selection: [2, 3], explained: 5, error: nil,
                                          onTap: { _ in }, onRetry: {})
                        .surface()
                    TogetherInviteButton(count: 2, busy: false, action: {})
                }
            }

            group("Sheets (fittedSheet)") {
                FittedSheetSample(targets: Self.sendTargets)
            }

            group("Selectors (SegmentedControl)") {
                VStack(alignment: .leading, spacing: Tokens.Spacing.s3) {
                    SegmentedControl(L10n.sortLabel, options: ItemSort.allCases, selected: .recent,
                                     title: { BrowseGridModel.sortLabel($0, compact: true) }) { _ in }
                    SegmentedControl(L10n.kindSeason, options: [1, 2], selected: 2, layout: .fit, title: { L10n.kindSeason + " \($0)" }) { _ in }
                    SegmentedControl(L10n.episodeView, options: GuideView.allCases, selected: .released, layout: .fit,
                                     title: EpisodeText.viewLabel) { _ in }
                }
            }

            group("Rows") {
                VStack(spacing: 0) {
                    TrackRow(track: Self.track, number: 1, variant: .album, albumArtist: "Fixture Artist", current: false, playing: false,
                             onPlay: {}) { SongMenuLabel() }
                    TrackRow(track: Self.track, number: 2, variant: .album, albumArtist: "Fixture Artist", current: true, playing: false,
                             onPlay: {}) { SongMenuLabel() }
                    TrackRow(track: Self.track, number: 3, variant: .songs(.both), albumArtist: "", current: false, playing: false,
                             onPlay: {}) { SongMenuLabel() }
                }
            }

            group("Headers, meta, badges") {
                VStack(alignment: .leading, spacing: Tokens.Spacing.s3) {
                    SectionHeader(L10n.popularSongs)
                    SectionHeader(L10n.kindSeason + " 1", detail: L10n.episodesCount(2))
                    SectionHeader(L10n.disc(2), style: .subsection)
                    MetaLine(parts: ["2020", L10n.humanMinutes(106), "Drama"], badges: ["12+", "HD"])
                    HStack(spacing: Tokens.Spacing.s2) {
                        Badge("Lossless")
                        Badge(L10n.nextUp.uppercased(), style: .filled)
                        Badge(L10n.newEpisode.uppercased(), style: .accent)
                        Badge.live
                    }
                    Badge(L10n.heroNew, style: .scrim)
                    ProgressBar(value: 0.4).frame(maxWidth: Tokens.Control.progressWidth)
                }
            }

            group("Surfaces") {
                VStack(alignment: .leading, spacing: Tokens.Spacing.s3) {
                    SurfaceGroup {
                        MenuRow(title: L10n.qualityAuto, checked: true) {}
                        RowSeparator().padding(.leading, Tokens.Spacing.s4)
                        MenuRow(title: L10n.qualityOriginal, detail: L10n.qualityOriginalDetail) {}
                        RowSeparator().padding(.leading, Tokens.Spacing.s4)
                        MenuRow(title: L10n.removeFromDevice, systemImage: "trash", destructive: true) {}
                    }
                    // on a sheet that is itself elevated (the reader's settings): a faint fill
                    InsetGroup {
                        MenuRow(title: L10n.qualityAuto, checked: true) {}
                        RowSeparator().padding(.leading, Tokens.Spacing.s4)
                        MenuRow(title: L10n.qualityOriginal) {}
                    }
                    // a text field's look (a live TextField does not render in snapshots)
                    Text(verbatim: "http://192.168.1.10:8420").frame(maxWidth: .infinity, alignment: .leading).inputField()
                }
            }

            group("Account menu (a native Menu)") {
                // the avatar's menu: the toolbar button (a native Menu opens only to a
                // tap), and its first row's avatar image (MenuAvatar) as the menu draws it
                HStack(spacing: Tokens.Spacing.s4) {
                    Menu {
                        Section {
                            AccountMenuHeader(name: "Alexandra", role: L10n.roleAdmin,
                                              avatar: MenuAvatar.image(name: "Alexandra", avatar: "grad-3", scale: 2)) {}
                        }
                        Section {
                            Button(L10n.downloadsTitle, systemImage: "arrow.down.circle") {}
                            Button(L10n.settings, systemImage: "gearshape") {}
                        }
                        Section { Button(L10n.switchProfile, systemImage: "person.2") {} }
                    } label: {
                        Avatar(name: "Alexandra", avatar: "grad-3", size: Tokens.Control.avatarToolbar)
                    }
                    if let image = MenuAvatar.image(name: "Alexandra", avatar: "grad-3", scale: 2) {
                        image
                    }
                    VStack(alignment: .leading, spacing: Tokens.Spacing.s0_5) {
                        Text(verbatim: "Alexandra").font(Tokens.Typography.body).foregroundStyle(Tokens.Colors.label)
                        Text(L10n.roleAdmin).font(Tokens.Typography.meta).foregroundStyle(Tokens.Colors.label2)
                    }
                }
            }

            group("Liquid Glass: the floating layer") {
                ZStack {
                    LinearGradient(colors: [Tokens.Colors.accent, Tokens.Colors.red], startPoint: .topLeading, endPoint: .bottomTrailing)
                    VStack(spacing: Tokens.Spacing.s3) {
                        Toast(text: L10n.offlineBanner, systemImage: "wifi.slash")
                        MiniPlayer(state: MiniPlayerState(title: "Fixture Track", subtitle: "Fixture Artist", cover: nil, book: false,
                                                          playing: true, progress: 0.3),
                                   actions: MiniPlayerActions())
                        HStack(spacing: Tokens.Spacing.s3) {
                            IconButton(systemImage: "xmark", label: L10n.close, size: .compact) {}
                            Spacer()
                            ChipButton("1080p") {}
                        }
                    }
                    .padding(Tokens.Spacing.s4)
                }
                .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous))
            }

            group("Now Playing: artwork backdrop, volume") {
                ZStack {
                    ArtworkBackdrop(cover: nil)
                    SystemVolumeSlider().padding(Tokens.Spacing.s4)
                }
                .frame(height: Tokens.Card.tileHeight)
                .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous))
            }

            group("Audio player") {
                ZStack {
                    ArtworkBackdrop(cover: nil)
                    VStack(spacing: Tokens.Spacing.s4) {
                        PlayProgressButton(title: "2 h 5 min", systemImage: "play.fill", fraction: 0.4, accessibilityLabel: L10n.listen) {}
                        ThinBar(fraction: 0.4, held: false, thick: true, cuts: [0.2, 0.5, 0.75], onChange: { _ in }, onEnd: { _ in })
                            .frame(height: Tokens.Control.minHit)
                        HStack(spacing: Tokens.Spacing.s4) {
                            SpeedLabel(rate: 1, tone: .player)
                            SleepLabel(remaining: nil, tone: .player)
                            SleepLabel(remaining: 760, tone: .player)
                            PlayerToolButton(systemImage: "quote.bubble", label: L10n.transcript) {}
                            PlayerToolButton(systemImage: "list.bullet", label: L10n.chapters, on: true) {}
                        }
                        HStack(spacing: NowPlayingTrailing.spacing) {
                            // «Ещё» of a song and of a book
                            NowPlayingMoreLabel(large: true)
                            NowPlayingMoreLabel()
                        }
                        PlayerQualityMark(text: "Lossless")
                        HStack(spacing: Tokens.Spacing.s3) {
                            PlayerModeCapsule(systemImage: "shuffle", label: L10n.shuffle, on: false) {}
                            PlayerModeCapsule(systemImage: "repeat", label: L10n.repeatLabel(.all), on: true) {}
                        }
                        ScrubCallout(title: "Chapter 1", time: "4:02", thumb: 120, track: 280)
                        SpeedPicker(rate: 1) { _ in }
                            .surface()
                        VStack(spacing: 0) {
                            ChapterRow(title: "Chapter 1", number: 1, current: false, heard: true, action: {}) { Text(verbatim: "26:04") }
                            ChapterRow(title: "Chapter 2", number: 2, current: true, action: {}) { Text(verbatim: "15 min left") }
                            ChapterRow(title: "Chapter 3", number: nil, current: true, action: {}) { Text(verbatim: "15 min left") }
                        }
                        ChapterCapsule(title: "Chapter 1") {}
                        ChapterCard(chapters: [BookChapter(idx: 0, title: "Chapter 1", fileId: 1, startMs: 0, endMs: 120_000),
                                               BookChapter(idx: 1, title: "Chapter 2", fileId: 1, startMs: 120_000, endMs: 420_000)],
                                    current: 0, automatic: true, onClose: {}, onPlay: { _ in }) { _ in Text(verbatim: "\u{2212}2:04") }
                            .frame(height: Tokens.Control.pageArt)
                        TranscriptText(paragraph: Self.paragraph, spokenMs: 1_000)
                    }
                    .padding(Tokens.Spacing.s4)
                }
                .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous))
            }

            group("Search card") {
                VStack(spacing: Tokens.Spacing.s4) {
                    searchCard(.action(message: nil))
                    searchCard(.progress(fraction: 0.4, text: "Downloading 40%", cancellable: true))
                    searchCard(.open(itemId: 1))
                    searchCard(.action(message: "This clip is not available"))
                    // a book's cover and an album's stand beside the words
                    SearchCardView(title: "Fixture Book", detail: "Fixture Author · 1866", poster: nil, art: .portrait,
                                   actionLabel: "Add", look: .action(message: nil), onAction: {}, onCancel: {}, onOpen: { _, _ in })
                    SearchCardView(title: "Fixture Album", detail: "Fixture Artist · 1971", poster: nil, art: .square,
                                   actionLabel: "Add", look: .open(itemId: 1, kind: "album"), onAction: {}, onCancel: {}, onOpen: { _, _ in })
                }
                .frame(maxWidth: Tokens.Card.actionWidth.upperBound)
            }

            group("Empty / error") {
                EmptyStateView(title: L10n.loadFailed, message: L10n.offlineBanner, systemImage: "icloud.slash") {}
            }
        }
    }

    private func searchCard(_ look: CardLook) -> some View {
        SearchCardView(title: "Fixture Clip", detail: "Fixture Channel · 12:34", poster: nil, actionLabel: "Download", look: look,
                       onAction: {}, onCancel: {}, onOpen: { _, _ in })
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        catalogGroup(title, content: content)
    }
}

private func catalogGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: Tokens.Spacing.s3) {
        Text(verbatim: title.uppercased())
            .font(Tokens.Typography.eyebrow)
            .tracking(Tokens.Typography.eyebrowTracking)
            .foregroundStyle(Tokens.Colors.label2)
        content()
    }
}

/// The rows and bare buttons of the feature pages: a snapshot of their own
/// (`app-c-components-rows`; the main one is as tall as a renderer can draw).
struct ComponentsCatalogRows: View {
    private static let saved = entry(DownloadKey(kind: .movie, id: 1), "Fixture Title 1", state: .done, bytes: 1_288_490_188)
    private static let saving = entry(DownloadKey(kind: .episode, id: 2), "Fixture Title 2", state: .queued, bytes: 0)

    private static func entry(_ key: DownloadKey, _ title: String, state: OfflineEntry.State, bytes: Int64) -> OfflineEntry {
        OfflineEntry(key: key, title: title, subtitle: "2020", poster: nil, savedAt: .distantPast, bytes: bytes, state: state,
                     assets: [], error: nil, localProgress: nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s8) {
            catalogGroup("A title's row and its offers (PlayRow, OfferListRow)") {
                PlayRow {
                    ActionButton(L10n.watch, systemImage: "play.fill", role: .primary, fill: true, detail: "4K Dolby Vision · Fixture") {}
                } circles: {
                    IconButton(systemImage: "chevron.down", label: L10n.waysMenu) {}
                    IconButton(systemImage: "arrow.down.circle", label: L10n.saveToDevice) {}
                }
                // a title's offers as sources really name them: without a picture, without a voice-over, with neither
                SurfaceGroup {
                    ForEach(ComponentsCatalog.offers, id: \.ref) { OfferListRow(offer: $0, ticked: $0.ref == "1") {} }
                }
            }
            catalogGroup("Feature rows (DownloadRow, ActiveDownloadRow, RequestRow, WayRowView, HighlightRow)") {
                VStack(spacing: 0) {
                    DownloadRow(entry: Self.saved, state: .done)
                    RowSeparator()
                    ActiveDownloadRow(row: SeasonGroup.Row(entry: Self.saving, pending: true))
                    RowSeparator()
                    RequestRow(kind: "movie", title: "Fixture Title", byline: "Fixture Artist", year: 2020) {
                        ActionButton(L10n.requestInLibrary, systemImage: "checkmark.circle", size: .compact) {}
                    }
                    RowSeparator()
                    WayRowView(row: WayRow(ref: "a", label: "Fixture Way", detail: "Fixture Source", badges: ["HD"], current: true))
                    RowSeparator()
                    HighlightRow(annotation: Annotation(kind: .highlight, locator: "page:3", fraction: 0.4, label: "Fixture Chapter",
                                                        excerpt: "A highlighted line.",
                                                        createdAt: .distantPast), failed: true)
                }
            }

            catalogGroup("Bare buttons (TextButton, GlyphButton, HighlightSwatch, GoLiveBadge, LiveFavoriteButton, LiveFullScreenButton)") {
                HStack(spacing: Tokens.Spacing.s3) {
                    TextButton(title: L10n.retry, font: Tokens.Typography.meta.weight(.semibold), color: Tokens.Colors.accent) {}.fixedSize()
                    GlyphButton(systemImage: "xmark.circle.fill", label: L10n.close, color: Tokens.Colors.label2) {}
                    HighlightSwatch(color: Annotation.Color.yellow, selected: true, diameter: Tokens.Spacing.s8,
                                    label: L10n.colorName(Annotation.Color.yellow)) {}
                    GoLiveBadge {}
                    LiveFavoriteButton(on: true) {}
                    LiveFullScreenButton(isFullScreen: false) {}
                }
            }
        }
    }
}

/// The palette's parts that need a live screen: scrolling shelves and the hero, a
/// navigation stack (the sheet chrome), spinners, menus and animated text.
struct ComponentsCatalogLive: View {
    private static let cards: [Card] = (1...6).map { fixture($0) }

    private static func fixture(_ n: Int) -> Card {
        let kind: String = n % 2 == 0 ? "series" : "movie"
        let progress: Double = n == 2 ? 0.4 : 0
        let badges: [String] = n == 1 ? ["HD"] : []
        return Card(id: Int64(n), kind: kind, title: "Fixture Title \(n)", subtitle: "Drama · 2020", year: 2020,
                    progress: progress, badges: badges, watched: n == 3)
    }

    private static let shelf = Shelf(id: "fixture", title: "Fixture shelf", cards: cards)

    private static let channel = Channel(id: 1, number: 7, name: "Fixture Channel", category: "")

    private static let profiles = [
        ProfileSummary(id: 1, name: "Family", avatar: "grad-3", hasPassword: false),
        ProfileSummary(id: 2, name: "Kids", avatar: "grad-1", hasPassword: true),
        ProfileSummary(id: 3, name: "Guest", avatar: "grad-5", hasPassword: false),
    ]

    private static let overview = String(repeating: "A long overview that folds after a few lines and opens on a tap. ", count: 8)

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s8) {
            cardsGroup
            shelvesGroup
            heroGroup
            listRowsGroup
            channelsGroup
            searchTilesGroup
            titlesGroup
            sheetChromeGroup
            cacheGroup
            textGroup
            episodeCardGroup
            seasonSaveGroup
            downloadAudioGroup
            offlineGroup
            continueMenuGroup
            profilesGroup
            timeGroup
        }
    }

    private var cardsGroup: some View {
        catalogGroup("Cards (CardView, CardFallback, WatchedMark)") {
            HStack(alignment: .top, spacing: Tokens.Spacing.s3) {
                CardView(card: Self.cards[0], variant: .poster)
                CardView(card: Self.cards[1], variant: .poster)
                CardView(card: Self.cards[2], variant: .poster)
            }
            HStack(alignment: .center, spacing: Tokens.Spacing.s3) {
                CardView(card: Self.cards[3], variant: .wide)
                CardView(card: Self.cards[4], variant: .square)
                CardFallback(title: "Fixture Title", showTitle: true)
                    .aspectRatio(CardView.Variant.poster.ratio, contentMode: .fit)
                WatchedMark(diameter: Tokens.Control.minHit)
            }
        }
    }

    private var shelvesGroup: some View {
        catalogGroup("Shelves (ShelfView, ShelfRow, ShelfGrid, CardGrid)") {
            ShelfView(shelf: Self.shelf, onSeeAll: {}) { _ in }
            ShelfGrid(shelf: Self.shelf) { _ in }
            CardGrid(cards: Self.cards, grid: Tokens.Card.posterGrid, variant: { _ in .poster }) { _ in }
        }
    }

    private var heroGroup: some View {
        catalogGroup("Hero (HeroCarousel)") {
            HeroCarousel(items: Array(Self.cards.prefix(3)), onPlay: { _ in }, onDetails: { _ in }, paused: true)
                .frame(height: Tokens.Card.heroMinHeight)
                .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous))
        }
    }

    private var listRowsGroup: some View {
        catalogGroup("List rows (ListRow, Thumbnail, RowNumber)") {
            VStack(spacing: 0) {
                ListRow(title: "Fixture Track", subtitle: "Fixture Artist", detail: "1:11", separatorInset: Tokens.Spacing.s4) {
                    Thumbnail(ref: nil)
                } accessory: { EmptyView() }
                ListRow(title: "Fixture Track", subtitle: "Fixture Artist", highlighted: true) {
                    RowNumber(number: 2, highlighted: true)
                } accessory: { EmptyView() }
            }
        }
    }

    private var channelsGroup: some View {
        catalogGroup("Channels (ChannelListRow, ChannelLogo, ChannelNumber, ProgramStill, ThinProgress)") {
            ChannelListRow(channel: Self.channel, now: Date())
            HStack(spacing: Tokens.Spacing.s3) {
                ChannelNumber(number: 7)
                ChannelLogo(url: nil, name: "Fixture Channel")
                ProgramStill(program: nil)
                    .frame(maxWidth: Tokens.Card.posterGrid.lowerBound)
                ThinProgress(value: 0.4).frame(maxWidth: Tokens.Control.channelProgressWidth)
            }
            CatalogChips()
        }
    }

    private var searchTilesGroup: some View {
        catalogGroup("Search tiles (SectionTileView, CategoryTileView)") {
            LazyVGrid(columns: Tokens.Card.columns(Tokens.Card.posterGrid), spacing: Tokens.Spacing.s3) {
                SectionTileView(tile: SearchTile.all[0], selected: true)
                SectionTileView(tile: SearchTile.all[2], selected: false)
                CategoryTileView(tile: CategoryTile(id: "drama", title: "Documentary", art: "", route: .search))
            }
        }
    }

    private var titlesGroup: some View {
        catalogGroup("Titles (TabTitle, TabTitleMenu, SortMenu, ToolbarButton)") {
            TabTitle(title: L10n.tabVideo, caption: L10n.videoShow) {
                SortMenu(options: ItemSort.allCases, selection: .constant(.recent), title: { BrowseGridModel.sortLabel($0) }, inPage: true) { EmptyView() }
            }
            TabTitleMenu(title: L10n.tabTV, options: TVView.allCases, selection: .constant(.channels)) { $0.title }
            ToolbarButton(systemImage: "plus", label: L10n.newPlaylist) {}
        }
    }

    private var cacheGroup: some View {
        catalogGroup("Settings storage row (CacheSection)") {
            Form {
                CacheSection(bytes: 85 << 20) {}
                CacheSection(bytes: nil) {}
            }
            .scrollDisabled(true)
            .frame(height: Tokens.Control.sheetMinHeight / 2)
            .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous))
        }
    }

    private var sheetChromeGroup: some View {
        catalogGroup("Sheet chrome (SheetChrome and its buttons)") {
            HStack(spacing: Tokens.Spacing.s3) {
                SheetCloseButton {}
                SheetBackButton {}
                SheetConfirmButton(label: L10n.save) {}
                SheetConfirmButton(label: L10n.find, systemImage: "magnifyingglass") {}
            }
            SheetChrome(title: L10n.settings, subtitle: "Fixture", onCancel: {}, confirmTitle: L10n.save, onConfirm: {},
                        trailing: { Image(systemName: "star") }) {
                Text(verbatim: "Fixture content").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(height: Tokens.Control.sheetMinHeight / 2)
            .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous))
        }
    }

    private var textGroup: some View {
        catalogGroup("Text (ExpandableText, LeadText, MarqueeText, FadingText, LoadingView)") {
            CatalogExpandable(text: Self.overview)
            LeadText(lead: "S1, E2 · Fixture Title 2", text: Self.overview)
            MarqueeText(text: "A title that is too long for its box and scrolls", font: Tokens.Typography.body, color: Tokens.Colors.label)
                .frame(maxWidth: Tokens.Card.posterGrid.upperBound)
            FadingText(text: "A title that is too long for its box and fades", font: Tokens.Typography.body, color: Tokens.Colors.label)
                .frame(maxWidth: Tokens.Card.posterGrid.upperBound)
            LoadingView(inline: true)
            PlayPauseIcon(playing: true, waiting: false, font: Tokens.Typography.transportSkip, size: Tokens.Control.minHit,
                          color: Tokens.Colors.label)
        }
    }

    /// A series page's carousel card (its «…» is a live menu) and the TV app's mini bar.
    private var episodeCardGroup: some View {
        catalogGroup("Episode card (EpisodeCard, EpisodeCarousel, MiniProgress)") {
            EpisodeCard(still: nil, number: 2, caption: "EPISODE 2", captionNote: "· 53", title: "Fixture Title 2", overview: Self.overview,
                        badges: [("NEXT", .filled)], progress: 0.3, footer: "32 min",
                        accessibilityLabel: "Episode 2", action: {}) {
                SaveIcon(state: .downloading(0.4)).scaleEffect(Tokens.Control.miniGlyphScale)
            } menu: {
                Button {} label: { Label(SaveText.Action.save.title, systemImage: SaveText.Action.save.systemImage) }
                Button {} label: { Label(L10n.goToEpisode, systemImage: "info.circle") }
                Button {} label: { Label(L10n.markEpisodeWatched, systemImage: "checkmark.circle") }
            }
            .frame(width: Tokens.Card.episodeCardMin)
            MiniProgress(value: 0.3)
            // the page's row of them: a phone's cards are 62 % of the width, an iPad's the TV app's 21.8 %
            EpisodeCarousel(episodes: Self.guide, nextId: nil, seriesArt: nil) { _ in }
        }
    }

    private static let guide = [
        GuideEpisode(season: 1, number: 1, name: "Fixture Title 1", airDate: "2026-10-01", state: .missing),
        GuideEpisode(season: 1, number: 2, name: "Fixture Title 2", airDate: "2026-10-08", state: .missing),
        GuideEpisode(season: 1, number: 3, airDate: "2026-12-30", state: .upcoming),
    ]

    /// The season's download in the page's bar (three states), and the quality sheet every save opens.
    private var seasonSaveGroup: some View {
        catalogGroup("Season download (SeasonSaveBar), quality sheet (VideoQualitySheet)") {
            let season = Season(id: 5, number: 2, title: "", episodes: [])
            HStack(spacing: Tokens.Spacing.s4) {
                SeasonSaveBar(season: season, progress: SeasonProgress(total: 10, done: 0, active: 0, fraction: 0))
                SeasonSaveBar(season: season, progress: SeasonProgress(total: 10, done: 3, active: 7, fraction: 0.38))
                SeasonSaveBar(season: season, progress: SeasonProgress(total: 10, done: 10, active: 0, fraction: 1))
            }
            HStack(spacing: Tokens.Spacing.s3) {
                QualitySheetSample(dataSaver: false)
                QualitySheetSample(dataSaver: true)
            }
            // what the ↓ opens: the saves under way, the smart switch, «Отменить все загрузки»
            let (entries, queued) = DemoMode.seasonSaving([])
            let rows = DownloadCenter.seasonGroups(entries: entries, queued: queued).flatMap(\.rows)
            TitleDownloadsPanel(season: season, progress: SeasonProgress(total: 4, done: 1, active: 3, fraction: 0.5), rows: { rows },
                                smart: true)
                .frame(width: Tokens.Control.downloadsPanelWidth)
                .background(Tokens.Colors.bgElevated, in: RoundedRectangle(cornerRadius: Tokens.Radius.sheet, style: .continuous))
            TitleDownloadsPanel(season: season, progress: SeasonProgress(total: 4, done: 0, active: 0, fraction: 0), rows: { [] }, smart: false)
                .frame(width: Tokens.Control.downloadsPanelWidth)
                .background(Tokens.Colors.bgElevated, in: RoundedRectangle(cornerRadius: Tokens.Radius.sheet, style: .continuous))
        }
    }

    /// A copy's six voice-overs, as the server lists them (`GET /api/device-copies/options`).
    static let audioOptions = CopyOptions(durationMs: 1_920_000, video: CopyOptions.Video(copy: true, height: 1080, bytes: 880 << 20), audio: [
        CopyAudioOption(index: 1, codec: "ac3", channels: 6, lang: "eng", title: "Original", bytes: 56 << 20, original: true),
        CopyAudioOption(index: 2, codec: "ac3", channels: 6, lang: "rus", title: "Dub", bytes: 54 << 20),
        CopyAudioOption(index: 3, codec: "ac3", channels: 6, lang: "rus", title: "Multi-voice voice-over (Fixture Studio North Wind)",
                        bytes: 49 << 20, preferred: true),
        CopyAudioOption(index: 2000, src: "a6ebe379", external: true, kind: "cleaned", codec: "aac", channels: 2, lang: "rus",
                        title: "North Wind — cleaned", bytes: 47 << 20),
        CopyAudioOption(index: 4, codec: "aac", channels: 2, lang: "rus", title: "Two-voice voice-over (Quiet Harbour)", bytes: 41 << 20),
    ])

    /// The voice-overs of a download: menu rows with a value and a chevron, a two-line row (the 11 pt inset), the
    /// checklist, the ↓ list's «Озвучки» row and its page, the sheet of «Спрашивать каждый раз».
    private var downloadAudioGroup: some View {
        catalogGroup("Download audio (MenuRow value/chevron/tick, AudioChecklist, TitleAudioPage, DownloadAskSheet)") {
            let season = Season(id: 5, number: 1, title: "", episodes: [])
            let state = AudioChecklistState(options: Self.audioOptions.audio, picks: nil, mode: .usual)
            SurfaceGroup {
                MenuRow(title: L10n.audioTracks, systemImage: "waveform", detail: L10n.audioAsSettings, value: state.count, chevron: true) {}
                RowSeparator().padding(.leading, Tokens.Spacing.s4)
                MenuRow(title: L10n.downloadSeason(1), systemImage: "arrow.down.circle", detail: L10n.savedOf(1, 2)) {}
                RowSeparator().padding(.leading, Tokens.Spacing.s4)
                MenuRow(title: L10n.audioTracks, value: L10n.audioModeUsual, chevron: true) {}
            }
            SurfaceGroup {
                AudioChecklist(state: state) { _ in }
            }
            TitleDownloadsPanel(season: season, progress: SeasonProgress(total: 2, done: 1, active: 0, fraction: 0.5), rows: { [] },
                                smart: false, audio: TitleAudioModel(state: state, own: false))
                .frame(width: Tokens.Control.downloadsPanelWidth)
                .background(Tokens.Colors.bgElevated, in: RoundedRectangle(cornerRadius: Tokens.Radius.sheet, style: .continuous))
            TitleDownloadsPanel(season: season, progress: SeasonProgress(total: 2, done: 1, active: 0, fraction: 0.5), rows: { [] },
                                smart: false, audio: TitleAudioModel(state: state, own: true), page: .audio)
                .frame(width: Tokens.Control.downloadsPanelWidth)
                .background(Tokens.Colors.bgElevated, in: RoundedRectangle(cornerRadius: Tokens.Radius.sheet, style: .continuous))
            AskSheetSample()
        }
    }

    /// The offline home's two faces: nothing saved (the system's empty state), and the thin status row over the saved items.
    private var offlineGroup: some View {
        catalogGroup("Offline (OfflineEmptyState, OfflineStatusRow, SmartDownloadsRow)") {
            OfflineStatusRow(message: L10n.offlineTitle, systemImage: "wifi.slash", busy: false) {}
            SmartDownloadsRow(on: true) { _ in }
            OfflineEmptyState()
        }
    }

    /// A «Продолжить» card: a long press opens the TV app's menu (copy, episode, show, mark).
    private var continueMenuGroup: some View {
        catalogGroup("Continue card (ContinueCardFace, ShelfRow, ContinueActions)") {
            let card = Card(id: 7, kind: "episode", title: "Fixture Title 2", subtitle: "Fixture Show · S1, E2", progress: 0.4, seriesId: 4,
                            season: 1, episode: 2, durationSec: 2880)
            let film = Card(id: 1, kind: "movie", title: "Fixture Title 1", durationSec: 7860)
            ShelfRow(cards: [card, film], variant: .wide, onPlay: { _ in }, onSelect: { _ in },
                     actions: ContinueActions(phase: { $0.id == 1 ? .done : .none }, save: { _, _ in }, openShow: { _ in }, markWatched: { _ in }))
        }
    }

    private var profilesGroup: some View {
        catalogGroup("Profiles (ProfileGrid)") {
            ProfileGrid(profiles: Self.profiles, size: Tokens.Control.avatarCompact) { _ in }
        }
    }

    private var timeGroup: some View {
        catalogGroup("Time (NowClock)") {
            NowClock(every: 1) { now in
                Text(now, style: .time).font(Tokens.Typography.rowDetail).foregroundStyle(Tokens.Colors.label)
            }
        }
    }
}

/// `FilterChips` with a selection of its own.
private struct CatalogChips: View {
    @State private var filter = "all"

    var body: some View {
        FilterChips(label: "Filters", options: ["fav", "all", "movies"], selected: filter, title: { $0 }) { filter = $0 }
    }
}

/// `ExpandableText` with its own fold.
private struct CatalogExpandable: View {
    var text: String
    @State private var expanded = false

    var body: some View {
        ExpandableText(text: text, expanded: $expanded)
    }
}

/// `fittedSheet(rows:)` in the catalog: «Куда отправить» opens as tall as its rows.
private struct FittedSheetSample: View {
    var targets: [SendTarget]
    @State private var open = false

    var body: some View {
        ActionButton(L10n.sendToTitle, systemImage: "tv", size: .compact) { open = true }
            .sheet(isPresented: $open) {
                SendToTVPicker(targets: targets, onPick: { _ in open = false }, onClose: { open = false })
                    .fittedSheet(rows: targets.count)
            }
    }
}

/// The sheet of «Спрашивать каждый раз» as a button opens it.
private struct AskSheetSample: View {
    @State private var open = false

    var body: some View {
        ActionButton(L10n.audioModeAsk, systemImage: "waveform", size: .compact) { open = true }
            .sheet(isPresented: $open) {
                DownloadAskSheet(title: "Fixture One", load: { _ in ComponentsCatalogLive.audioOptions },
                                 onSave: { _, _ in open = false }, onCancel: { open = false }, preset: ComponentsCatalogLive.audioOptions)
            }
    }
}

/// The quality sheet as a button opens it, with Data Saver off or on.
private struct QualitySheetSample: View {
    var dataSaver: Bool
    @State private var open = false

    var body: some View {
        ActionButton(dataSaver ? L10n.dataSaver : L10n.saveToDevice, systemImage: "arrow.down.circle", size: .compact) { open = true }
            .sheet(isPresented: $open) {
                VideoQualitySheet(title: "Fixture Show · S1, E2", dataSaver: dataSaver,
                                  onSave: { _ in open = false }, onCancel: { open = false })
            }
    }
}
extension ComponentsCatalog {
    /// Offers with the gaps real sources leave: whoever lists them leaves out the picture, the voice-over or both.
    static let offers = [
        RankedOffer(addonId: "a", label: "Online", way: "w", ref: "1", voice: VoiceWords.dubbed, voiceLang: "ru", dub: "dub"),
        RankedOffer(addonId: "a", label: "Online", way: "w", ref: "2", voice: VoiceWords.voiceOver, voiceLang: "ru"),
        RankedOffer(addonId: "a", label: "Online", way: "w", ref: "3", resolution: 720),
        RankedOffer(addonId: "b", label: "Server", way: "w", ref: "4", resolution: 2160, start: "prepare", dv: true, dub: "multi"),
        RankedOffer(addonId: "b", label: "Server", way: "w", ref: "5", resolution: 1080, start: "prepare", voice: "Fixture Studio"),
        RankedOffer(addonId: "a", label: "Online", way: "w", ref: "6"),
    ]
}
#endif
