import SwiftUI
import VaultCore

/// A library tile (web Card.tsx): `poster` 2:3 for browsing, `wide` 16:9 with
/// a progress bar for «Продолжить», `square` 1:1 for music and audiobooks
/// (round for artists). The width comes from the parent.
public struct CardView: View {
    public enum Variant: Sendable {
        case poster, wide, square

        var ratio: CGFloat {
            switch self {
            case .poster: 2.0 / 3.0
            case .wide: 16.0 / 9.0
            case .square: 1
            }
        }
    }

    var card: Card
    var variant: Variant
    @Environment(\.dynamicTypeSize) private var typeSize

    /// At the accessibility text sizes a tile's words take two lines, not «Фиксту…».
    private var lines: Int { typeSize.isAccessibilitySize ? 2 : 1 }

    public init(card: Card, variant: Variant = .poster) {
        self.card = card
        self.variant = variant
    }

    /// Music kinds and audiobooks are square.
    public static func isSquare(_ kind: String) -> Bool {
        ["album", "artist", "playlist", "audiobook"].contains(kind)
    }

    /// A wide episode card shows the episode's own picture (`thumb`), not
    /// the series backdrop every episode shares; else the backdrop (wide) or
    /// the poster, each falling back to the other.
    static func imageRef(_ card: Card, variant: Variant) -> String? {
        let ref: String
        if variant == .wide {
            ref = !card.thumb.isEmpty && card.kind == "episode" ? card.thumb : card.backdrop.isEmpty ? card.poster : card.backdrop
        } else {
            ref = card.poster.isEmpty ? card.backdrop : card.poster
        }
        return ref.isEmpty ? nil : ref
    }

    private var imageRef: String? { Self.imageRef(card, variant: variant) }

    private var round: Bool { variant == .square && card.kind == "artist" }

    /// Films and series show only the title and the year or genres (the TV
    /// app's grid); their quality and audio badges are on the title's page.
    /// Books keep their format badges.
    private var showsBadges: Bool {
        !card.badges.isEmpty && !["movie", "series", "season", "episode"].contains(card.kind)
    }

    private var secondary: String {
        if !card.subtitle.isEmpty { return card.subtitle }
        return card.year.map(String.init) ?? ""
    }

    public var body: some View {
        VStack(alignment: round ? .center : .leading, spacing: Tokens.Spacing.s2) {
            media
            VStack(alignment: round ? .center : .leading, spacing: Tokens.Spacing.s0_5) {
                Text(card.title)
                    .font(Tokens.Typography.cardTitle)
                    .foregroundStyle(Tokens.Colors.label)
                    .lineLimit(lines)
                if !secondary.isEmpty {
                    Text(secondary)
                        .font(Tokens.Typography.caption)
                        .foregroundStyle(Tokens.Colors.label2)
                        .lineLimit(lines)
                }
                if showsBadges {
                    HStack(spacing: Tokens.Spacing.s1) {
                        ForEach(card.badges.prefix(2), id: \.self) { Badge($0) }
                    }
                    .lineLimit(1)
                }
            }
            .padding(.horizontal, Tokens.Spacing.s0_5)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(([card.title, secondary] + card.badges).filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityValue(card.watched ? L10n.watchedAria
            : progressPercent > 0 ? L10n.watchedAria + " " + L10n.percent(progressPercent) : "")
        .accessibilityAddTraits(.isButton)
    }

    /// A book without a cover is known by its name alone, as on its page
    /// (`BookCover`); films and music keep the plain gradient.
    static func namesFallback(_ kind: String) -> Bool { ["book", "comic", "comic_volume", "audiobook"].contains(kind) }

    private var progressPercent: Int { Int((min(max(card.progress, 0), 1) * 100).rounded()) }

    /// The bar is for a title in progress only: a watched one is dimmed and
    /// marked instead, and never shows a full bar as well (web/DESIGN.md,
    /// «A watched title»).
    static func showsProgress(_ card: Card) -> Bool {
        !card.watched && card.progress > 0 && card.progress < 1
    }

    private var media: some View {
        let shape = ArtShape(round: round, radius: variant == .wide ? Tokens.Radius.card : variant == .square ? Tokens.Radius.thumb : Tokens.Radius.cardSmall)
        return Color.clear
            .aspectRatio(variant.ratio, contentMode: .fit)
            .overlay {
                // a watched title's art is dimmed (the TV apps), its mark is not
                RemoteImage(ref: imageRef) { CardFallback(title: card.title, showTitle: Self.namesFallback(card.kind)) }
                    .opacity(card.watched ? Tokens.Opacity.watched : 1)
            }
            // «Просмотрено»: the eye of the TV apps, in the middle of the dimmed art
            .watchedMark(card.watched)
            .overlay(alignment: .bottom) {
                if Self.showsProgress(card) {
                    ProgressBar(value: card.progress)
                        .padding(.horizontal, Tokens.Spacing.s3)
                        .padding(.bottom, Tokens.Spacing.s3)
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(Tokens.Colors.hairline, lineWidth: Tokens.Stroke.hairline))
            .contentShape(shape)
            // the page zooms out of the artwork (the TV app), not the whole tile
            .zoomSource(card)
    }
}

/// «Просмотрено» on a card's artwork: an eye on a dark disc, `diameter` across.
struct WatchedMark: View {
    var diameter: CGFloat

    /// A quarter of the tile's width, 28 to 52 pt.
    static func diameter(forWidth width: CGFloat) -> CGFloat {
        min(max(width * Tokens.Control.watchedMarkShare, Tokens.Control.watchedMarkMin), Tokens.Control.watchedMarkMax)
    }

    var body: some View {
        Image(systemName: "eye.fill")
            .resizable()
            .scaledToFit()
            .foregroundStyle(Tokens.Colors.label)
            .frame(width: diameter * Tokens.Control.watchedMarkGlyph, height: diameter * Tokens.Control.watchedMarkGlyph)
            .frame(width: diameter, height: diameter)
            .background(Tokens.Colors.badgeScrim, in: Circle())
            .accessibilityHidden(true)
    }
}

extension View {
    /// The watched eye over the middle of this artwork, sized by its width (full strength: the
    /// picture under it is dimmed, the mark is not). Nothing when `watched` is false.
    func watchedMark(_ watched: Bool) -> some View {
        overlay {
            if watched {
                GeometryReader { geo in
                    WatchedMark(diameter: WatchedMark.diameter(forWidth: geo.size.width))
                        .position(x: geo.size.width / 2, y: geo.size.height / 2)
                }
            }
        }
    }
}

/// Artwork's outline: a circle for artists, else a continuous rounded rectangle.
nonisolated struct ArtShape: InsettableShape {
    var round: Bool
    var radius: CGFloat
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset)
        return round ? Circle().path(in: r) : RoundedRectangle(cornerRadius: max(radius - inset, 0), style: .continuous).path(in: r)
    }

    func inset(by amount: CGFloat) -> ArtShape { ArtShape(round: round, radius: radius, inset: inset + amount) }
}

/// A calm two-tone gradient from the title when there is no artwork (web
/// Card.tsx fallbackStyle), with the title on it.
struct CardFallback: View {
    var title: String
    var showTitle: Bool

    var body: some View {
        Tokens.Placeholder.gradient(title)
            .overlay {
                if showTitle {
                    Text(title)
                        .font(Tokens.Typography.subsection)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Tokens.Colors.label)
                        .padding(Tokens.Spacing.s3)
                        // part of the art: the largest sizes cut words at the tile's edge,
                        // and the name is under the tile at its full size
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .accessibilityHidden(true)
                }
            }
    }
}

/// A thin progress bar on a translucent track (cards, rows, the item page).
struct ProgressBar: View {
    var value: Double

    var body: some View {
        Capsule()
            .fill(Tokens.Colors.mediaFill)
            .frame(height: Tokens.Spacing.s1)
            .overlay(alignment: .leading) {
                GeometryReader { geo in
                    Capsule().fill(Tokens.Colors.label)
                        .frame(width: geo.size.width * min(max(value, 0), 1))
                }
            }
            .accessibilityHidden(true)
    }
}
