import SwiftUI
import VaultCore

/// The full-bleed featured carousel at the top of Главная, composed as the
/// TV app's: a small «Новое» capsule, the logo or title, one meta line
/// («Сериал · 2016 · Драма»), then a centred row of the «Смотреть» /
/// «Продолжить» pill and a round «+» («Хочу посмотреть»), the page dots
/// under it. A tap on the picture or the title opens the title's page (no
/// «Подробнее» button: VoiceOver has it as the hero's action). Pages cross-fade, whether the
/// 8 s timer, a dot or a sideways swipe turns them; the timer starts over
/// after each change and never runs with Reduce Motion. On iOS the dots are the
/// system page control (`PageDots`), which keeps the 8 s clock and shows it in
/// the current page's pill.
struct HeroCarousel: View {
    var items: [Card]
    var onPlay: (Card) -> Void
    var onDetails: (Card) -> Void
    /// «Хочу посмотреть»: whether a title is in it (nil: not known yet) and the toggle.
    var inWatchlist: (Card) -> Bool? = { _ in nil }
    var onToggleWatchlist: (Card) -> Void = { _ in }
    /// The page has scrolled past the hero: it stops turning (and loading the next backdrop).
    var paused = false

    /// The page in view.
    @State private var page = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// iPad and Mac: the copy sits bottom-left like the web's desktop layout.
    private var wide: Bool { sizeClass == .regular }
    #else
    private var wide: Bool { true }
    #endif

    static let interval: Duration = .seconds(8)

    static func kindLabel(_ kind: String) -> String? {
        switch kind {
        case "movie": L10n.kindMovie
        case "series": L10n.kindSeries
        case "season": L10n.kindSeason
        case "episode": L10n.kindEpisode
        default: nil
        }
    }

    /// One line: kind · year · genres («Сериал · 2016 · Драма»).
    static func meta(_ c: Card) -> String {
        [kindLabel(c.kind) ?? "", c.year.map(String.init) ?? "", c.subtitle].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var index: Int { min(page, max(items.count - 1, 0)) }

    /// Room under the copy for the dots: the system page control's dots sit
    /// 28 pt under the buttons' bottom edge, as in the TV app (measured on its screenshot).
    private var dotsRoom: CGFloat { items.count > 1 ? Tokens.Control.pageDotsHeight - Tokens.Spacing.s1 : 0 }

    /// A swipe this far sideways (and more sideways than down) turns the page.
    static let swipeDistance: CGFloat = 50

    var body: some View {
        if !items.isEmpty {
            let c = items[index]
            ZStack(alignment: .bottom) {
                backdrop(c)
                copy(c)
                    .padding(.horizontal, Tokens.Spacing.gutter)
                    .padding(.bottom, Tokens.Spacing.s6 + dotsRoom)
            }
            // centred under the copy on every width (the TV app)
            .overlay(alignment: .bottom) {
                if items.count > 1 {
                    dots
                        .fadesUnderBar()
                        // the targets' own padding: the dots stay where the copy leaves them room
                        .padding(.horizontal, Tokens.Spacing.gutter - Tokens.Spacing.s1)
                        .padding(.bottom, Tokens.Spacing.s6 - (Tokens.Control.minHit - Tokens.Control.pageDotsHeight) / 2)
                }
            }
            .contentShape(Rectangle())
            // the picture and the title open the page (the TV app's hero)
            .onTapGesture { onDetails(c) }
            .accessibilityAction(named: L10n.details) { onDetails(c) }
            // sideways only: the page's vertical scroll keeps its drags
            .simultaneousGesture(DragGesture(minimumDistance: Tokens.Spacing.s5).onEnded { v in
                let dx = v.translation.width
                guard items.count > 1, abs(dx) > Self.swipeDistance, abs(dx) > abs(v.translation.height) * 1.5 else { return }
                turn(dx < 0 ? 1 : -1)
            })
            #if !os(iOS)
            // a swipe or a dot starts the 8 s over (on iOS the page control keeps the clock)
            .task(id: [items.count, index, paused ? 1 : 0]) { await autoAdvance() }
            #endif
            .accessibilityElement(children: .contain)
        }
    }

    /// Cross-fades to page `to` (the timer's, a dot's and a swipe's change alike).
    private func show(_ to: Int) {
        Motion.run(.easeInOut(duration: Tokens.Duration.heroPage), reduce: reduceMotion) { page = to }
    }

    /// The next (+1) or previous (−1) page, round the ends.
    private func turn(_ step: Int) {
        show((index + step + items.count) % items.count)
    }

    private func backdrop(_ c: Card) -> some View {
        Color.clear
            .overlay {
                RemoteImage(ref: c.backdrop.isEmpty ? c.poster : c.backdrop) { CardFallback(title: c.title, showTitle: false) }
                    .id(c.id)
                    .transition(.opacity)
            }
            .clipped()
            .overlay {
                // the scrim: dark towards the copy and the page below
                BackdropScrim()
            }
            // iPad and Mac: the picture lies under the floating sidebar too; the copy
            // stays clear of it. Not `backgroundExtensionEffect`: its extension went at
            // once when the sidebar closed, a black strip while the page slid over
            .ignoresSafeArea(.container, edges: .horizontal)
            // pulled down: the picture grows upward, no edge or gap above it
            .stretchyHeader()
            .accessibilityHidden(true)
    }

    private func copy(_ c: Card) -> some View {
        VStack(alignment: wide ? .leading : .center, spacing: Tokens.Spacing.s3) {
            Badge(L10n.heroNew, style: .scrim)
                .accessibilityLabel(L10n.heroEyebrow)
            TitleArt(title: c.title, logo: c.logo, font: Tokens.Typography.screenTitle, maxLogoHeight: Tokens.Card.logoHeight,
                     alignment: wide ? .leading : .center)
            if !Self.meta(c).isEmpty {
                Text(Self.meta(c))
                    .font(Tokens.Typography.meta)
                    .foregroundStyle(Tokens.Colors.label2)
                    .lineLimit(1)
            }
            // the pill and «+», centred (the TV app's): the pill hugs its label, 160 pt at the least
            HStack(spacing: Tokens.Spacing.s3) {
                ActionButton(c.progress > 0 ? L10n.resume : L10n.watch, systemImage: "play.fill", role: .primary, size: .hero) { onPlay(c) }
                if c.id > 0 {
                    let on = inWatchlist(c) ?? false
                    IconButton(systemImage: on ? "checkmark" : "plus", label: L10n.wantToWatch, size: .hero) { onToggleWatchlist(c) }
                        .tapFeedback()
                        .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.top, Tokens.Spacing.s2)
        }
        .multilineTextAlignment(wide ? .leading : .center)
        .frame(maxWidth: .infinity, alignment: wide ? .leading : .center)
        .id(c.id)
        .fadesUnderBar()
    }

    #if os(iOS)
    /// The system page control (the TV app's): the current dot is a pill that fills over the 8 s.
    private var dots: some View {
        PageDots(count: items.count, current: index, interval: reduceMotion ? nil : Self.interval, running: !paused,
                 onSelect: { show($0) }, onAdvance: { show($0) })
            .fixedSize()
    }
    #else
    private var dots: some View {
        // each dot takes a 44-pt-tall target (HIG); the gaps are the targets' padding
        HStack(spacing: 0) {
            ForEach(items.indices, id: \.self) { i in
                Button { show(i) } label: {
                    Capsule()
                        .fill(i == index ? Tokens.Colors.label : Tokens.Colors.label3)
                        .frame(width: i == index ? Tokens.Control.pageDotCurrent : Tokens.Control.pageDot, height: Tokens.Control.pageDot)
                        .padding(.horizontal, Tokens.Spacing.s1)
                        .frame(height: Tokens.Control.minHit)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(i + 1): \(items[i].title)")
            }
        }
    }
    #endif

    #if !os(iOS)
    private func autoAdvance() async {
        guard !reduceMotion, !paused, items.count > 1 else { return }
        while !Task.isCancelled {
            try? await Task.sleep(for: Self.interval)
            if Task.isCancelled { return }
            turn(1)
        }
    }
    #endif
}

/// The title as its logo image when there is one, else as text.
struct TitleArt: View {
    var title: String
    var logo: String
    var font: Font
    var maxLogoHeight: CGFloat
    /// Where a logo narrower or lower than its box stands (the column's edge on iPad).
    var alignment: Alignment = .center

    var body: some View {
        if logo.isEmpty {
            Text(title)
                .font(font)
                .foregroundStyle(Tokens.Colors.label)
                .lineLimit(3)
                .accessibilityAddTraits(.isHeader)
        } else {
            RemoteImage(ref: logo, contentMode: .fit, transparent: true) {
                Text(title).font(font).foregroundStyle(Tokens.Colors.label)
            }
            .frame(maxWidth: Tokens.Card.logoWidth, maxHeight: maxLogoHeight, alignment: alignment)
            .accessibilityLabel(title)
            .accessibilityAddTraits(.isHeader)
        }
    }
}

private extension View {
    /// Scrolled up, the hero's words fade out before they reach the bar (its
    /// title, the buttons, the clock): Home has no blur at the top, the hero
    /// being under the bar, so nothing would stand between them.
    func fadesUnderBar() -> some View {
        visualEffect { content, proxy in
            let top = proxy.frame(in: .scrollView(axis: .vertical)).minY
            let shown = min(1, max(0, (top - Tokens.Control.heroFadeEnd) / Tokens.Control.heroFadeRange))
            return content.opacity(shown)
        }
    }
}
