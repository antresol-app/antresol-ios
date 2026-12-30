import SwiftUI
import VaultCore

/// The words of a «Продолжить» card (the TV app's «Continue Watching»): the show's
/// title, the meta line «С1, Э2 · 48 мин» / «2 ч 11 мин», the picture.
enum ContinueText {
    /// The film's or the show's title (an episode's card names its show before « · » of its subtitle).
    static func title(_ card: Card) -> String {
        guard card.kind == "episode", let r = card.subtitle.range(of: " · ", options: .backwards) else { return card.title }
        let show = String(card.subtitle[..<r.lowerBound])
        return show.isEmpty ? card.title : show
    }

    /// «С1, Э2» of an episode (the app's `episodeCode`); an older server's card without the numbers
    /// keeps the words its subtitle gives («Сезон 1, серия 2»); nil for a film.
    static func code(_ card: Card) -> String? {
        if card.episode > 0 && (card.kind == "episode" || card.titleKind == "series") {
            return L10n.episodeCode(season: card.season, episode: card.episode)
        }
        guard card.kind == "episode" else { return nil }
        if let r = card.subtitle.range(of: " · ", options: .backwards) {
            let tail = String(card.subtitle[r.upperBound...])
            return tail.isEmpty ? nil : tail
        }
        return nil
    }

    /// The time it takes: what is left of one under way, else its length («48 мин», «2 ч 11 мин»); nil unknown.
    static func time(_ card: Card) -> String? {
        guard card.durationSec > 0 else { return nil }
        let total = Double(card.durationSec)
        let left = CardView.showsProgress(card) ? total * (1 - card.progress) : total
        return L10n.shortDuration(left)
    }

    /// «С1, Э2 · 48 мин», «2 ч 11 мин», «С1, Э2»; "" when the card says neither.
    static func meta(_ card: Card) -> String {
        [code(card), time(card)].compactMap { $0 }.joined(separator: " · ")
    }

    /// The picture: an episode's own still, else the backdrop, else the poster.
    static func imageRef(_ card: Card) -> String? { CardView.imageRef(card, variant: .wide) }

    /// VoiceOver: «Fixture Show · С1, Э2 · 48 мин».
    static func accessibilityLabel(_ card: Card) -> String {
        [title(card), meta(card)].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// A «Продолжить» card's face, as in the TV app: the art fills the card, the title's logo
/// (else its words) over a dark scrim at the bottom, under it one line — ▶, a short bar while
/// under way, «С1, Э2 · 48 мин» — and at its end a ↓ in a circle when the card's copy is on the
/// device, with room left for the card's «•••» (a control of its own, `ContinueMoreButton`).
/// No words under the card. A leaf composite (catalogue «Continue card»).
struct ContinueCardFace: View {
    var card: Card
    /// The card's copy is on the device.
    var saved = false

    private var shape: ArtShape { ArtShape(round: false, radius: Tokens.Radius.card) }

    var body: some View {
        Color.clear
            .aspectRatio(Tokens.Card.continueRatio, contentMode: .fit)
            .overlay {
                RemoteImage(ref: ContinueText.imageRef(card)) { CardFallback(title: card.title, showTitle: false) }
                    .opacity(card.watched ? Tokens.Opacity.watched : 1)
            }
            .overlay { scrim }
            .overlay(alignment: .bottomLeading) { words }
            .clipShape(shape)
            .overlay(shape.strokeBorder(Tokens.Colors.hairline, lineWidth: Tokens.Stroke.hairline))
            .contentShape(shape)
            // the page zooms out of the artwork (the TV app)
            .zoomSource(card)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(ContinueText.accessibilityLabel(card))
            .accessibilityValue(progressValue)
            .accessibilityAddTraits(.isButton)
    }

    private var progressValue: String {
        let p = Int((min(max(card.progress, 0), 1) * 100).rounded())
        return CardView.showsProgress(card) ? L10n.watchedAria + " " + L10n.percent(p) : ""
    }

    /// Dark under the words, clear over the picture's upper part.
    private var scrim: some View {
        LinearGradient(stops: [.init(color: Color.clear, location: 0),
                               .init(color: Color.clear, location: Tokens.Card.continueScrimStart),
                               .init(color: Tokens.Colors.scrim, location: Tokens.Card.continueScrimMid),
                               .init(color: Tokens.Colors.scrimHeavy, location: 1)],
                       startPoint: .top, endPoint: .bottom)
            .allowsHitTesting(false)
    }

    private var words: some View {
        GeometryReader { geo in
            VStack(alignment: .leading, spacing: Tokens.Spacing.s2) {
                Spacer(minLength: 0)
                TitleMark(title: ContinueText.title(card), logo: card.logo,
                          maxWidth: geo.size.width * Tokens.Card.continueLogoWidthShare,
                          maxHeight: geo.size.height * Tokens.Card.continueLogoHeightShare)
                metaLine
            }
            .padding(.horizontal, Tokens.Card.continueMetaInset)
            .padding(.bottom, Tokens.Card.continueMetaBottom)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .bottomLeading)
        }
    }

    private var metaLine: some View {
        // no gap round the spacer: the words take all the ↓ and the «•••» leave
        HStack(spacing: 0) {
            HStack(spacing: Tokens.Card.continueMetaGap) {
                Image(systemName: "play.fill")
                    .font(Tokens.Typography.badge)
                if CardView.showsProgress(card) {
                    MiniProgress(value: card.progress)
                }
                let meta = ContinueText.meta(card)
                if !meta.isEmpty {
                    Text(meta)
                        .font(Tokens.Typography.continueMeta)
                        .monospacedDigit()
                        .lineLimit(1)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: Tokens.Card.continueMetaGap)
            // the ↓ 14 pt before the «•••», which sits over the face here (ContinueMoreButton)
            HStack(spacing: Tokens.Card.continueSavedGap) {
                if saved {
                    Image(systemName: "arrow.down.circle.fill")
                        .resizable()
                        .scaledToFit()
                        .frame(width: Tokens.Card.continueSavedGlyph, height: Tokens.Card.continueSavedGlyph)
                        .accessibilityHidden(true)
                }
                Color.clear.frame(width: Tokens.Card.continueMoreDots, height: Tokens.Spacing.s1)
            }
        }
        .foregroundStyle(Tokens.Colors.onMedia2)
        .frame(minHeight: Tokens.Card.continueSavedGlyph)
    }
}

/// The title over a card's art: its logo when the card has one (the logo fits the box), else
/// its words, two lines at most.
private struct TitleMark: View {
    var title: String
    var logo: String
    var maxWidth: CGFloat
    var maxHeight: CGFloat

    var body: some View {
        if logo.isEmpty {
            words
        } else {
            RemoteImage(ref: logo, contentMode: .fit, transparent: true) { words }
                .frame(maxWidth: maxWidth, maxHeight: maxHeight, alignment: .bottomLeading)
                .shadow(color: Tokens.Colors.glyphShadow, radius: Tokens.Shadow.textY, y: Tokens.Shadow.textY)
        }
    }

    private var words: some View {
        Text(title)
            .font(Tokens.Typography.subsection)
            .foregroundStyle(Tokens.Colors.onMedia)
            .lineLimit(2)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .shadow(color: Tokens.Colors.glyphShadow, radius: Tokens.Shadow.textY, y: Tokens.Shadow.textY)
    }
}

/// The «•••» at a «Продолжить» card's bottom right: the card's menu (the same rows as its long press).
struct ContinueMoreButton<Items: View>: View {
    @ViewBuilder var items: () -> Items

    var body: some View {
        Menu { items() } label: {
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
        // the 44-pt target centred on the dots, the dots 14 pt from the card's side and on the meta line
        .padding(.trailing, Tokens.Card.continueMetaInset - (Tokens.Control.minHit - Tokens.Card.continueMoreDots) / 2)
        .padding(.bottom, Tokens.Card.continueMetaBottom + Tokens.Card.continueSavedGlyph / 2 - Tokens.Control.minHit / 2)
        .accessibilityLabel(L10n.more)
        .accessibilityIdentifier("continue-more")
    }
}
