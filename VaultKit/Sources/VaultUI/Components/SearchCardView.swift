import SwiftUI

/// A card of an addon's search: its picture, its words, then one control
/// row: the addon's button (under why the last run did not end well), a
/// transfer's ring with «Отменить», or «Открыть» once the library has it.
/// Every word but those two is shown as the addon sent it.
///
/// A wide picture (a clip, a film) spans the card above the words; a book's
/// cover (`portrait`, 2:3) or an album's (`square`) stands beside them, as
/// the library's own shelves draw those, so a cover is never cut to 16:9.
struct SearchCardView: View {
    /// The shape of the card's picture (the card's `art`).
    enum Art: Equatable, Sendable {
        case wide, portrait, square

        init(_ art: String?) {
            switch art {
            case "portrait": self = .portrait
            case "square": self = .square
            default: self = .wide
            }
        }

        var variant: CardView.Variant {
            switch self {
            case .wide: .wide
            case .portrait: .poster
            case .square: .square
            }
        }
    }

    var title: String
    var detail: String?
    var poster: String?
    var art: Art = .wide
    var actionLabel: String
    var look: CardLook
    var onAction: () -> Void
    var onCancel: () -> Void
    /// «Открыть»: the library's item and the page it names.
    var onOpen: (_ itemId: Int64, _ kind: String?) -> Void

    var body: some View {
        Group {
            if art == .wide {
                VStack(alignment: .leading, spacing: Tokens.Spacing.s3) {
                    // the card's whole width, however tall the rows under it are
                    picture
                        .fixedSize(horizontal: false, vertical: true)
                    words
                    controls
                }
            } else {
                HStack(alignment: .top, spacing: Tokens.Spacing.s3) {
                    picture
                        .frame(width: Tokens.Card.actionCover)
                    VStack(alignment: .leading, spacing: Tokens.Spacing.s3) {
                        words
                        Spacer(minLength: 0)
                        controls
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Tokens.Spacing.s3)
        .surface()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("search-card")
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s0_5) {
            Text(title)
                .font(Tokens.Typography.cardTitle)
                .foregroundStyle(Tokens.Colors.label)
                .lineLimit(2)
            if let detail {
                Text(detail)
                    .font(Tokens.Typography.caption)
                    .foregroundStyle(Tokens.Colors.label2)
                    .lineLimit(2)
            }
        }
    }

    private var picture: some View {
        // the library's cards' corners: a cover's small one, an album's thumb one
        let shape = ArtShape(round: false, radius: art == .square ? Tokens.Radius.thumb : Tokens.Radius.cardSmall)
        return Color.clear
            .aspectRatio(art.variant.ratio, contentMode: .fit)
            .overlay { RemoteImage(ref: poster) { CardFallback(title: title, showTitle: false) } }
            .clipShape(shape)
            .overlay(shape.strokeBorder(Tokens.Colors.hairline, lineWidth: Tokens.Stroke.hairline))
            .accessibilityHidden(true)
    }

    @ViewBuilder private var controls: some View {
        switch look {
        case .action(let message):
            if let message {
                Label {
                    Text(message).foregroundStyle(Tokens.Colors.label2)
                } icon: {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(Tokens.Colors.orange)
                }
                .font(Tokens.Typography.caption)
                .fixedSize(horizontal: false, vertical: true)
            }
            ActionButton(actionLabel, role: .accent, size: .compact, fill: true, action: onAction)
                .accessibilityIdentifier("search-card-action")
        case .progress(let fraction, let text, let cancellable):
            // the ring and the addon's words on a line of their own, «Отменить» under them
            // as wide as the button it replaced: the words have the card's width and wrap
            // between words only (the App Store's download row keeps its words off the button)
            VStack(alignment: .leading, spacing: Tokens.Spacing.s2) {
                HStack(spacing: Tokens.Spacing.s3) {
                    if let fraction {
                        SaveIcon(state: .downloading(fraction), large: true)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                    if let text {
                        Text(text)
                            .font(Tokens.Typography.caption)
                            .foregroundStyle(Tokens.Colors.label2)
                            .monospacedDigit()
                            .lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: Tokens.Control.minHit)
                if cancellable {
                    ActionButton(L10n.cancel, size: .compact, fill: true, action: onCancel)
                        .accessibilityIdentifier("search-card-cancel")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .open(let itemId, let kind):
            ActionButton(L10n.openCard, role: .accent, size: .compact, fill: true) { onOpen(itemId, kind) }
                .accessibilityIdentifier("search-card-open")
        }
    }
}
