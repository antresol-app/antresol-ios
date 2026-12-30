import SwiftUI
import VaultCore

extension PageLoader where Value == BookDetail {
    /// The book for a book, audiobook or series page: the server's, or the
    /// saved one when the server cannot be used (as the reader and the
    /// player open it).
    func load(bookId: Int64, model: AppModel, quiet: Bool = false, notFound: String, fallback: String) async {
        await load(model: model, quiet: quiet, notFound: notFound, fallback: fallback, savedFallback: true) { [model] api in
            try await model.loadBook(bookId, api: api)
        }
    }

    /// «Хочу прочитать» ↔ «В списке» on a book, a series or an audiobook:
    /// flipped at once, sent, and flipped back when the server refuses. The
    /// words to show when it failed; nil when it worked or the app handled
    /// the error (401, the remote-passwordless 403).
    func toggleWant(model: AppModel) async -> String? {
        guard let api = model.api, let b = value else { return nil }
        let next = !b.want
        update { $0.want = next }
        model.watchlist.note(b.card.id, next)
        do {
            try await api.setWatchlist(id: b.card.id, on: next)
            model.noteOnline()
            return nil
        } catch {
            update { $0.want = !next }
            model.watchlist.note(b.card.id, !next)
            return model.consume(error) ? nil : AppModel.message(for: error, fallback: L10n.listChangeFailed)
        }
    }
}

/// The top of a book or series page: the cover like a printed book (on top,
/// 180 wide, on a phone; 240 on the left otherwise) and the info beside or
/// under it, centred on a phone.
struct BookPageHeader<Info: View>: View {
    var poster: String
    var title: String
    var compact: Bool
    @ViewBuilder var info: (_ alignment: HorizontalAlignment) -> Info
    static var compactCover: CGFloat { Tokens.Control.bookCoverCompact }
    static var wideCover: CGFloat { Tokens.Control.bookCoverWide }

    var body: some View {
        let cover = BookCover(ref: poster.isEmpty ? nil : poster, title: title)
        if compact {
            VStack(spacing: Tokens.Spacing.s5) {
                cover.frame(width: Self.compactCover)
                info(.center)
            }
            .frame(maxWidth: .infinity)
        } else {
            HStack(alignment: .top, spacing: Tokens.Spacing.s8) {
                cover.frame(width: Self.wideCover)
                info(.leading)
                Spacer(minLength: 0)
            }
        }
    }
}

/// «Хочу прочитать» (an audiobook: «Хочу послушать»): a tile like the film
/// page's «Хочу посмотреть», ✓ while in the list, with a light tap.
struct WantButton: View {
    var want: Bool
    /// An audiobook: it is listened to.
    var listen = false
    var action: () -> Void

    var body: some View {
        ActionTile(title: listen ? L10n.wantToListen : L10n.wantToRead, systemImage: want ? "checkmark" : "plus", action: action)
            .tapFeedback()
            .accessibilityAddTraits(want ? .isSelected : [])
    }
}

/// The actions of a book, comic or audiobook page, laid out like the film
/// page's ActionBar: the primary button (full width on a phone), then one
/// row of tiles — want, save, and «Ещё» when there is more (a popover, as
/// on the film page).
struct BookActions<Tiles: View>: View {
    var primary: (title: String, systemImage: String, action: () -> Void)?
    var alignment: HorizontalAlignment
    /// The rows of «Ещё»; none: no «Ещё» tile.
    var more: [MenuList.Row] = []
    @ViewBuilder var tiles: () -> Tiles

    @State private var showMore = false

    var body: some View {
        VStack(alignment: alignment, spacing: Tokens.Spacing.s3) {
            if let primary {
                ActionButton(primary.title, systemImage: primary.systemImage, role: .primary, fill: true, action: primary.action)
            }
            ActionRow {
                tiles()
                if !more.isEmpty {
                    ActionTile(title: L10n.more, systemImage: "ellipsis") { showMore = true }
                        .popover(isPresented: $showMore) {
                            MenuList(rows: more) { showMore = false }
                                .presentationCompactAdaptation(.popover)
                        }
                }
            }
        }
        .frame(maxWidth: Tokens.Control.actionRowMaxWidth)
    }
}
