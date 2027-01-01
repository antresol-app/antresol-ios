import SwiftUI

/// A large episode card of a series page's carousel, as in the TV app: the
/// still on top melting into the card (its own picture blurred under the
/// words), «СЕРИЯ 2» (with «ДАЛЕЕ» / «НОВОЕ» beside it), the title on one
/// line, up to three lines of its story, and a footer — ▶, a small bar and
/// the time left (or the length) — with the card's «…» at its end.
/// A tap on the card is `action` (nil: the card does nothing, an episode still
/// to air); `menu` is the «…» and `status` a small leaf beside the time (the
/// episode's save state, which reads its own progress). Every card of a row
/// is as tall as the others: the story keeps room for its three lines, and the
/// footer is as tall with a save state beside the time as without one.
/// A leaf composite (catalogue `episode-card`).
struct EpisodeCard<Status: View, MenuItems: View>: View {
    var still: String?
    /// The episode's number: the still's stand-in when it has none.
    var number: Int
    /// «СЕРИЯ 2»; "" where the title is that already.
    var caption: String
    /// Quieter, right after the caption: «· 53», TMDB's number of an anime's episode.
    var captionNote: String?
    var title: String
    var overview: String?
    /// «ДАЛЕЕ», «НОВОЕ» beside the caption.
    var badges: [(String, BadgeStyle)] = []
    /// 0...1 while under way: the footer's bar; nil: no bar.
    var progress: Double?
    /// The footer's words: the time left, the length, «Выйдет 20 ноября».
    var footer: String
    /// The footer's glyph: ▶, ↻ for a watched one; nil for an episode still to air.
    var footerSymbol: String? = "play.fill"
    /// A watched episode's still is dimmed (the TV apps).
    var watched = false
    /// The words of an episode the library lacks or one still to air are quieter.
    var dim: Double = 1
    var accessibilityLabel: String
    var menuLabel: String = L10n.more
    /// The card's button for UI tests («episode-play» on a library episode).
    var identifier = "episode-card"
    var action: (() -> Void)?
    @ViewBuilder var status: () -> Status
    @ViewBuilder var menu: () -> MenuItems

    /// Off where no card of the row has a story (the guide of a title the library lacks has none).
    @Environment(\.episodeStoryRoom) private var storyRoom

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Tokens.Radius.largeCard, style: .continuous) }

    var body: some View {
        Button { action?() } label: { card }
            .buttonStyle(CardButtonStyle())
            .disabled(action == nil)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityIdentifier(identifier)
            // «…» over the footer's end: a control of its own, outside the card's button
            .overlay(alignment: .bottomTrailing) { more }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            picture
            VStack(alignment: .leading, spacing: Tokens.Spacing.s1) {
                HStack(spacing: Tokens.Spacing.s2) {
                    HStack(spacing: Tokens.Spacing.s1) {
                        if !caption.isEmpty {
                            Text(caption)
                                .font(Tokens.Typography.eyebrow)
                                .foregroundStyle(Tokens.Colors.onMedia2)
                        }
                        if let captionNote {
                            Text(captionNote)
                                .font(Tokens.Typography.eyebrow)
                                .foregroundStyle(Tokens.Colors.onMedia3)
                        }
                    }
                    ForEach(badges.indices, id: \.self) { i in Badge(badges[i].0, style: badges[i].1) }
                    // a card without a badge is as tall as one with it
                    if badges.isEmpty { Badge("0", style: .filled).hidden().accessibilityHidden(true) }
                }
                Text(title)
                    .font(Tokens.Typography.subsection)
                    .foregroundStyle(Tokens.Colors.onMedia)
                    .lineLimit(1)
                if storyRoom {
                    // a space when there is no story: the three lines are kept all the same (an empty text keeps none)
                    Text(overview.flatMap { $0.isEmpty ? nil : $0 } ?? " ")
                        .font(Tokens.Typography.meta)
                        .foregroundStyle(Tokens.Colors.onMedia2)
                        .lineLimit(Self.overviewLines, reservesSpace: true)
                        .multilineTextAlignment(.leading)
                }
            }
            .opacity(dim)
            // the words start over the still's faded bottom (the TV app)
            .padding(.top, -Tokens.Spacing.s5)
            .padding(.horizontal, Tokens.Spacing.s3)
            footerRow
                .padding(.horizontal, Tokens.Spacing.s3)
                .padding(.top, Tokens.Spacing.s2)
                .padding(.bottom, Tokens.Spacing.s3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { backdrop }
        .clipShape(shape)
        .overlay(shape.strokeBorder(Tokens.Colors.hairline, lineWidth: Tokens.Stroke.hairline))
        .contentShape(shape)
    }

    static var overviewLines: Int { 3 }

    /// The still, fading out at its bottom into the card's blurred copy of it.
    private var picture: some View {
        Color.clear
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .overlay {
                RemoteImage(ref: still) {
                    ZStack {
                        Tokens.Colors.bgElevated
                        Text(verbatim: "\(number)")
                            .font(Tokens.Typography.screenTitle).fontDesign(.rounded)
                            .foregroundStyle(Tokens.Colors.label3)
                    }
                }
                .opacity(watched ? Tokens.Opacity.watched : 1)
            }
            .clipped()
            .mask {
                // a mask: only the alpha counts
                LinearGradient(stops: [.init(color: Tokens.Colors.bg, location: 0), .init(color: Tokens.Colors.bg, location: 0.6),
                                       .init(color: Tokens.Colors.bg.opacity(0), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .accessibilityHidden(true)
    }

    /// Under the words: the still again, blurred and darkened (the TV app's card).
    private var backdrop: some View {
        ZStack {
            Tokens.Colors.bgElevated
            RemoteImage(ref: still) { Tokens.Colors.bgElevated }
                .blur(radius: Tokens.Spacing.s8, opaque: true)
            Tokens.Colors.scrim
        }
        .accessibilityHidden(true)
    }

    private var footerRow: some View {
        HStack(spacing: Tokens.Spacing.s2) {
            if let footerSymbol {
                Image(systemName: footerSymbol)
                    .font(Tokens.Typography.badge)
            }
            if let progress, progress > 0, progress < 1 {
                MiniProgress(value: progress)
            }
            Text(footer)
                .font(Tokens.Typography.rowDetail)
                .lineLimit(1)
            // a ring, a tick or a warning is a taller box than the time beside it (drawn smaller, laid out
            // whole): it may fill the footer's line but not grow it, or a card with a state ends lower than the rest
            status()
                .frame(maxHeight: Tokens.Control.miniGlyph)
            Spacer(minLength: Tokens.Control.minHit)
        }
        // the footer is as tall with a state as without one (whatever the text size), so the row's cards match
        .frame(minHeight: Tokens.Control.miniGlyph)
        .foregroundStyle(Tokens.Colors.onMedia2)
        .opacity(dim)
    }

    private var more: some View {
        Menu { menu() } label: {
            Image(systemName: "ellipsis")
                .font(Tokens.Typography.icon)
                .foregroundStyle(Tokens.Colors.onMedia2)
                .frame(width: Tokens.Control.minHit, height: Tokens.Control.minHit)
                .contentShape(Rectangle())
        }
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        // the TV app's menu icons are white, not the accent
        .tint(Tokens.Colors.label)
        // its 44-pt box centred on the footer's line
        .padding(.trailing, Tokens.Spacing.s1)
        .accessibilityLabel(menuLabel)
        .accessibilityIdentifier("episode-more")
    }
}

extension EnvironmentValues {
    /// Whether an `EpisodeCard` keeps the three lines of a story: the row says it for all its cards.
    @Entry var episodeStoryRoom = true
}

/// The short bar of an episode card's footer (the TV app's «▶ ▬── 37m»).
struct MiniProgress: View {
    var value: Double

    var body: some View {
        let v = min(max(value, 0), 1)
        ZStack(alignment: .leading) {
            Capsule().fill(Tokens.Colors.mediaFill)
            Capsule().fill(Tokens.Colors.onMedia)
                .frame(width: Tokens.Control.miniTrackShort * v)
        }
        .frame(width: Tokens.Control.miniTrackShort, height: Tokens.Spacing.s1)
        .accessibilityHidden(true)
    }
}
