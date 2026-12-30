import SwiftUI
import VaultCore

extension EnvironmentValues {
    /// The music player: secondary parts are laid over the cover's colour
    /// with plus-lighter and take its hue (Apple Music).
    @Entry var vibrantMedia = false
}

/// The glyph of a tool in the full player's bottom row (Apple Podcasts and
/// Music): plain, on a filled circle while its page is open.
struct PlayerToolGlyph: View {
    var systemImage: String
    var on = false
    @Environment(\.vibrantMedia) private var vibrant

    var body: some View {
        Image(systemName: systemImage)
            .font(Tokens.Typography.pageSubtitle.weight(.medium))
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .foregroundStyle(on ? Tokens.Colors.labelInverse : vibrant ? Tokens.Colors.vibrant : Tokens.Colors.onMedia2)
            .blendMode(vibrant && !on ? .plusLighter : .normal)
            .frame(width: Tokens.Control.toolCircle, height: Tokens.Control.toolCircle)
            .background {
                if on {
                    Circle().fill(vibrant ? Tokens.Colors.vibrantStrong : Tokens.Colors.onMedia2)
                        .blendMode(vibrant ? .plusLighter : .normal)
                }
            }
            .frame(minWidth: Tokens.Control.minHit, minHeight: Tokens.Control.minHit)
            .contentShape(Rectangle())
    }
}

struct PlayerToolButton: View {
    var systemImage: String
    var label: String
    var on = false
    var action: () -> Void

    var body: some View {
        Button(action: action) { PlayerToolGlyph(systemImage: systemImage, on: on) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The two round buttons right of the title (star, «Ещё»): side by side,
/// each its own circle, never on top of each other.
enum NowPlayingTrailing {
    static let size: CGFloat = Tokens.Control.minHit
    static let spacing: CGFloat = Tokens.Spacing.s1
}

extension View {
    /// The 44 pt box of a glyph beside the title.
    func nowPlayingGlyphBox() -> some View {
        dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .frame(width: NowPlayingTrailing.size, height: NowPlayingTrailing.size)
            .contentShape(Rectangle())
    }
}

/// «…» beside the title.
struct NowPlayingMoreLabel: View {
    /// Apple Music's is larger than Apple Podcasts'.
    var large = false

    var body: some View {
        Image(systemName: "ellipsis")
            .font((large ? Tokens.Typography.pageSubtitle : Tokens.Typography.button).weight(.bold))
            .foregroundStyle(Tokens.Colors.onMedia)
            .nowPlayingGlyphBox()
            .accessibilityLabel(L10n.more)
    }
}

/// The sound's quality between the timeline's times (Apple Music).
struct PlayerQualityMark: View {
    var text: String

    var body: some View {
        HStack(spacing: Tokens.Spacing.s1) {
            Image(systemName: "waveform")
            Text(verbatim: text)
        }
        .font(Tokens.Typography.smallDigits.weight(.semibold))
        .foregroundStyle(Tokens.Colors.vibrantFaint)
        .blendMode(.plusLighter)
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: text))
    }
}

/// One of the queue's switches (Apple Music): a wide capsule, light with a
/// dark glyph while it is on.
struct PlayerModeCapsule: View {
    var systemImage: String
    var label: String
    var on: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(Tokens.Typography.button)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(on ? Tokens.Colors.labelInverse : Tokens.Colors.onMedia)
                .frame(maxWidth: .infinity, minHeight: Tokens.Control.modeCapsule)
                .background {
                    Capsule(style: .continuous).fill(on ? Tokens.Colors.vibrantStrong : Tokens.Colors.vibrantFill).blendMode(.plusLighter)
                }
                .frame(minHeight: Tokens.Control.minHit)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The speed popover's circles (Apple Podcasts): six presets, the finer
/// steps a swipe away; the chosen one is a larger filled circle with «×».
struct SpeedPicker: View {
    var rate: Double
    var choose: (Double) -> Void
    @Environment(\.flatGlass) private var flat

    /// «1,3»: the circle holds the number, «×» only on the chosen one.
    static func circleText(_ r: Double, chosen: Bool) -> String {
        let label = L10n.rateLabel(r)
        return chosen ? label : String(label.dropLast())
    }

    /// The page it opens on: the one holding the speed.
    private var opening: Int { SpeedSteps.pages.firstIndex { $0.contains(rate) } ?? 1 }

    var body: some View {
        VStack(spacing: Tokens.Spacing.s2) {
            if flat {
                // a snapshot draws no scroll view: the opening page
                page(SpeedSteps.pages[opening])
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        HStack(spacing: 0) {
                            ForEach(Array(SpeedSteps.pages.enumerated()), id: \.offset) { i, speeds in
                                page(speeds).id(i)
                            }
                        }
                    }
                    .scrollTargetBehavior(.paging)
                    .scrollIndicators(.hidden)
                    .onAppear { proxy.scrollTo(opening, anchor: .leading) }
                }
            }
            Text(L10n.moreSpeeds)
                .font(Tokens.Typography.caption)
                .foregroundStyle(Tokens.Colors.label2)
                .lineLimit(1)
        }
        .frame(width: Tokens.Control.speedPageWidth)
        .padding(Tokens.Spacing.s3)
    }

    /// Six equal slots; a short last page keeps their places.
    private func page(_ speeds: [Double]) -> some View {
        HStack(spacing: 0) {
            ForEach(speeds, id: \.self) { circle($0) }
        }
        .frame(width: Tokens.Control.speedPageWidth, alignment: .leading)
    }

    private func circle(_ r: Double) -> some View {
        let chosen = r == rate
        let size = chosen ? Tokens.Control.speedCircleChosen : Tokens.Control.speedCircle
        return Button { choose(r) } label: {
            Text(Self.circleText(r, chosen: chosen))
                .font(!chosen ? Tokens.Typography.speed
                      : Self.circleText(r, chosen: true).count > 2 ? Tokens.Typography.speedChosenLong : Tokens.Typography.speedChosen)
                .lineLimit(1)
                .fixedSize()
                // the circle has a fixed size
                .dynamicTypeSize(...DynamicTypeSize.large)
                .foregroundStyle(chosen ? Tokens.Colors.scrimHeavy : Tokens.Colors.label)
                .frame(width: size, height: size)
                .background(chosen ? Tokens.Colors.onMedia2 : Tokens.Colors.mediaFillSubtle, in: Circle())
                .frame(width: Tokens.Control.speedSlot, height: Tokens.Control.minHit)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.speedAria(r))
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// The transcript's chapters (Apple Podcasts): a card in the capsule's place
/// with «Главы», where they came from, and every chapter's number, title and
/// length; the current one says what is left.
struct ChapterCard<Left: View>: View {
    var chapters: [BookChapter]
    var current: Int?
    var automatic: Bool
    var playing = false
    var onClose: () -> Void
    var onPlay: (BookChapter) -> Void
    /// What is left of a chapter (it follows the clock).
    @ViewBuilder var left: (BookChapter) -> Left

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(Array(chapters.enumerated()), id: \.offset) { i, c in
                ChapterRow(title: c.title, number: i + 1, current: i == current, playing: playing, separator: false,
                           action: { onPlay(c) }) {
                    if i == current {
                        left(c)
                    } else {
                        Text(L10n.shortDuration(BookChapterText.length(c)))
                    }
                }
                .id(i)
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s1) {
            Button(action: onClose) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: Tokens.Spacing.s0_5) {
                        Text(L10n.chapters).font(Tokens.Typography.subsection).foregroundStyle(Tokens.Colors.onMedia)
                        if automatic {
                            Label(L10n.chaptersAuto, systemImage: "sparkles")
                                .font(Tokens.Typography.small)
                                .foregroundStyle(Tokens.Colors.onMedia2)
                        }
                    }
                    Spacer(minLength: Tokens.Spacing.s2)
                    Image(systemName: "chevron.up").font(Tokens.Typography.buttonSmall).foregroundStyle(Tokens.Colors.onMedia)
                }
                .frame(minHeight: Tokens.Control.minHit)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.leading, Tokens.Spacing.s2)
            .accessibilityAddTraits(.isHeader)
            // as tall as its chapters; it scrolls only when they do not fit
            ViewThatFits(in: .vertical) {
                rows
                ScrollViewReader { proxy in
                    ScrollView { rows }
                        .scrollIndicators(.hidden)
                        .onAppear { if let current, current > 3 { proxy.scrollTo(current, anchor: .center) } }
                }
            }
        }
        .padding(.top, Tokens.Spacing.s4)
        .padding(.bottom, Tokens.Spacing.s2)
        .padding(.leading, Tokens.Spacing.s2)
        .padding(.trailing, Tokens.Spacing.s4)
        .background(Tokens.Colors.mediaFillSubtle, in: RoundedRectangle(cornerRadius: Tokens.Radius.sheet, style: .continuous))
    }
}

/// The capsule over the transcript with the chapter being heard; it opens
/// the card (Apple Podcasts: neutral, 44 pt).
struct ChapterCapsule: View {
    var title: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Tokens.Spacing.s2) {
                Text(title).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
            }
            .font(Tokens.Typography.button)
            .foregroundStyle(Tokens.Colors.onMedia)
            .padding(.horizontal, Tokens.Spacing.s6)
            .frame(minHeight: Tokens.Control.chapterCapsule)
            .background(Tokens.Colors.mediaFillSubtle, in: Capsule(style: .continuous))
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityHint(L10n.chapters)
    }
}

/// Where a scrubber's callout stands: centred over the thumb, its body kept
/// within the timeline and a little past its ends (the screen's edges), its
/// pointer always on the thumb. In the timeline's coordinates.
nonisolated struct ScrubCalloutPlacement: Equatable {
    /// The callout's leading edge.
    var x: CGFloat
    /// The pointer's tip from that edge.
    var tail: CGFloat

    init(thumb: CGFloat, width: CGFloat, track: CGFloat, outset: CGFloat, tailInset: CGFloat) {
        x = min(max(thumb - width / 2, -outset), max(track + outset - width, -outset))
        tail = min(max(thumb - x, tailInset), max(width - tailInset, tailInset))
    }
}

/// A rounded bubble with a blunt tab under it, aimed at the thumb (Apple
/// Podcasts). By an end of the timeline the corner beside the tab gives way.
nonisolated struct CalloutShape: Shape {
    var thumb: CGFloat
    var track: CGFloat
    var outset: CGFloat
    var radius: CGFloat
    var pointer: CGSize

    /// How near the body's side the tip may come.
    var tailInset: CGFloat { pointer.width / 4 }

    func placement(width: CGFloat) -> ScrubCalloutPlacement {
        ScrubCalloutPlacement(thumb: thumb, width: width, track: track, outset: outset, tailInset: tailInset)
    }

    func path(in rect: CGRect) -> Path {
        let half = pointer.width / 2
        let body = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height - pointer.height)
        let tip = rect.minX + placement(width: rect.width).tail
        // the tab's flanks stop at the body's sides
        let left = max(tip - half, body.minX), right = min(tip + half, body.maxX)
        let corner = { (room: CGFloat) in min(radius, max(0, room)) }
        let bubble = Path(roundedRect: body, cornerRadii: RectangleCornerRadii(
            topLeading: radius, bottomLeading: corner(left - body.minX), bottomTrailing: corner(body.maxX - right), topTrailing: radius),
            style: .continuous)
        // down a hollow flank to half the half-width, then round across the tip
        let depth = pointer.height, mid = body.maxY + depth * 0.6
        var tab = Path()
        tab.move(to: CGPoint(x: left, y: body.maxY - 1))
        tab.addLine(to: CGPoint(x: left, y: body.maxY))
        tab.addQuadCurve(to: CGPoint(x: tip - half * 0.48, y: mid), control: CGPoint(x: tip - half * 0.62, y: body.maxY))
        tab.addCurve(to: CGPoint(x: tip + half * 0.48, y: mid),
                     control1: CGPoint(x: tip - half * 0.3, y: body.maxY + depth * 1.13),
                     control2: CGPoint(x: tip + half * 0.3, y: body.maxY + depth * 1.13))
        tab.addQuadCurve(to: CGPoint(x: right, y: body.maxY), control: CGPoint(x: tip + half * 0.62, y: body.maxY))
        tab.addLine(to: CGPoint(x: right, y: body.maxY - 1))
        tab.closeSubpath()
        return bubble.union(tab)
    }
}

/// Over a held timeline (Apple Podcasts): the chapter under the finger on one
/// line and its time under it, on glass with a pointer to the thumb.
struct ScrubCallout: View {
    var title: String?
    var time: String
    /// The thumb's x in the timeline, and the timeline's width.
    var thumb: CGFloat
    var track: CGFloat

    static func shape(thumb: CGFloat, track: CGFloat) -> CalloutShape {
        CalloutShape(thumb: thumb, track: track, outset: Tokens.Control.calloutOutset, radius: Tokens.Radius.callout,
                     pointer: CGSize(width: Tokens.Control.calloutTailWidth, height: Tokens.Control.calloutTailHeight))
    }

    var body: some View {
        VStack(spacing: Tokens.Spacing.s0_5) {
            if let title {
                Text(title).font(Tokens.Typography.calloutTitle).lineLimit(1)
            }
            Text(time).font(Tokens.Typography.calloutTime)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .foregroundStyle(Tokens.Colors.onMedia)
        .padding(.horizontal, Tokens.Spacing.s3 + Tokens.Spacing.s0_5)
        .padding(.top, Tokens.Spacing.s1 + Tokens.Spacing.s0_5)
        .padding(.bottom, Tokens.Spacing.s1 + Tokens.Spacing.s0_5 + Tokens.Control.calloutTailHeight)
        .frame(minWidth: Tokens.Control.calloutMinWidth)
        .glass(in: Self.shape(thumb: thumb, track: track))
    }
}

/// «В эфир»: behind the live edge (a pause), the pill that takes the
/// picture back to it (YouTube's grey LIVE, the TV app's «Live»).
struct GoLiveBadge: View {
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(L10n.tvGoLive.uppercased(with: L10n.locale), systemImage: "forward.end.fill")
                .labelStyle(.titleAndIcon)
                .font(Tokens.Typography.badge)
                .foregroundStyle(Tokens.Colors.onMedia)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, Tokens.Spacing.s1)
                .padding(.vertical, Tokens.Spacing.s0_5)
                .background(Tokens.Colors.mediaFill, in: RoundedRectangle(cornerRadius: Tokens.Radius.badge, style: .continuous))
                // the pill is small; the finger's target is not
                .contentShape(Rectangle().inset(by: -Tokens.Spacing.s3))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.tvGoLiveHint)
        .accessibilityIdentifier("live-go-live")
    }
}

/// «Во весь экран» / back. On the upright picture a bare glyph at its
/// bottom-right corner (the system inline player's), a 44-pt target; over
/// the whole screen (`glass`) the film player's glass circle, as its «…» at
/// the bottom-right and the top row's buttons.
struct LiveFullScreenButton: View {
    var isFullScreen: Bool
    var glass = false
    var action: () -> Void

    private var symbol: String { isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right" }
    private var label: String { isFullScreen ? L10n.exitFullScreen : L10n.fullScreen }

    var body: some View {
        Group {
            if glass {
                // PlayerChrome's `tool`: the same glyph size and circle
                Button(action: action) {
                    Image(systemName: symbol)
                        .font(Tokens.Typography.pageSubtitle)
                        .foregroundStyle(Tokens.Colors.onMedia)
                        .iconGlyph()
                }
                .mediaButtonStyle(.circle)
            } else {
                GlyphButton(systemImage: symbol, label: label, color: Tokens.Colors.onMedia, action: action)
            }
        }
        .accessibilityLabel(label)
        .accessibilityIdentifier("live-full-screen")
    }
}

/// The channel's star in the info's header (the TV app's «+» / ✓ of a show).
struct LiveFavoriteButton: View {
    var on: Bool
    var action: () -> Void

    var body: some View {
        GlyphButton(systemImage: on ? "star.fill" : "star", label: on ? L10n.tvRemoveFavorite : L10n.tvAddFavorite,
                    color: on ? Tokens.Colors.accent : Tokens.Colors.onMedia, action: action)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("live-favorite")
    }
}
