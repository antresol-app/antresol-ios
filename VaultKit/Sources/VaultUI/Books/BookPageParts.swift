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

/// The actions of a book or comic page: the film page's row (`PlayRow`) — the pill, «+» («Хочу прочитать») and a
/// last circle, «…» or the one action it would hold.
struct BookActions<Last: View>: View {
    /// `short`: the pill's words where the long ones do not fit on a line («Продолжить»).
    var primary: (title: String, short: String, action: () -> Void)?
    var want: Bool
    var wantDisabled = false
    var onWant: () -> Void
    @ViewBuilder var last: () -> Last

    var body: some View {
        PlayRow {
            if let primary {
                ViewThatFits(in: .horizontal) {
                    pill(primary.title, primary.action)
                    pill(primary.short, primary.action).accessibilityLabel(primary.title)
                }
            }
        } circles: {
            IconButton(systemImage: want ? "checkmark" : "plus", label: L10n.wantToRead, action: onWant)
                .disabled(wantDisabled)
                .tapFeedback()
                .accessibilityAddTraits(want ? .isSelected : [])
            last()
        }
        .frame(maxWidth: Tokens.Control.actionRowMaxWidth)
    }

    private func pill(_ title: String, _ action: @escaping () -> Void) -> some View {
        ActionButton(title, systemImage: "book", role: .primary, fill: true, action: action)
    }
}
