import SwiftUI

/// One title of the kid's search or list: its art, name and kind, and the
/// control under them. A movie or a series opens its page; an album or a
/// book has none.
struct RequestRow<Control: View>: View {
    var kind: String
    var title: String
    var byline: String?
    var year: Int?
    var poster: String?
    var locked = false
    var open: (() -> Void)?
    @ViewBuilder var control: () -> Control

    private var video: Bool { kind == "movie" || kind == "series" }

    static func kindLabel(_ kind: String) -> String {
        switch kind {
        case "movie": L10n.kindMovie
        case "series": L10n.kindSeries
        case "music": L10n.kindAlbum
        case "book": L10n.kindBook
        case "audiobook": L10n.kindAudiobook
        case "comic": L10n.kindManga
        default: ""
        }
    }

    private var symbol: String {
        if locked { return "lock" }
        switch kind {
        case "movie": return "film"
        case "series": return "tv"
        case "music": return "music.note"
        case "audiobook": return "headphones"
        case "comic": return "book.pages"
        default: return "book"
        }
    }

    private var art: some View {
        RemoteImage(ref: video && !locked ? poster : nil) {
            ZStack {
                Tokens.Colors.bgElevated
                Image(systemName: symbol).font(Tokens.Typography.rowSymbol).foregroundStyle(Tokens.Colors.label3)
            }
        }
        .frame(width: Tokens.Control.smallCover, height: video ? Tokens.Control.smallCover * 3 / 2 : Tokens.Control.smallCover)
        .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.thumb, style: .continuous))
        .accessibilityHidden(true)
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s0_5) {
            Text(title)
                .font(Tokens.Typography.rowTitle)
                .foregroundStyle(Tokens.Colors.label)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            let meta = MetaLine.text([locked ? "" : Self.kindLabel(kind), year.map(String.init) ?? ""])
            if !meta.isEmpty {
                Text(meta).font(Tokens.Typography.rowSubtitle).foregroundStyle(Tokens.Colors.label2).lineLimit(1)
            }
            if let byline, !byline.isEmpty {
                Text(byline).font(Tokens.Typography.rowSubtitle).foregroundStyle(Tokens.Colors.label2).lineLimit(1)
            }
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: Tokens.Spacing.s3) {
            if let open {
                Button(action: open) { art }
                    .buttonStyle(.plain)
                    .accessibilityHidden(true)
            } else {
                art
            }
            VStack(alignment: .leading, spacing: Tokens.Spacing.s2) {
                if let open {
                    Button(action: open) { text.contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(title)
                } else {
                    text.accessibilityElement(children: .combine)
                }
                control()
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, Tokens.Spacing.s2)
    }
}
