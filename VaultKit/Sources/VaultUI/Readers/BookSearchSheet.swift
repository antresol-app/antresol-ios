import SwiftUI
import VaultCore

/// «Поиск по книге»: a word or phrase, then the hits with their excerpts.
struct BookSearchSheet: View {
    @Bindable var reader: ReaderModel
    @State private var query = ""
    @FocusState private var focused: Bool

    var body: some View {
        SheetChrome(title: L10n.searchInBook, onCancel: { reader.closeSearch() },
                    confirmTitle: L10n.find, confirmSystemImage: "magnifyingglass",
                    confirmDisabled: query.trimmingCharacters(in: .whitespaces).isEmpty || reader.searchState == .busy,
                    onConfirm: { reader.search(query) }) {
            VStack(alignment: .leading, spacing: Tokens.Spacing.s3) {
                TextField(L10n.wordOrPhrase, text: $query)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                    .submitLabel(.search)
                    .onSubmit { reader.search(query) }
                    .accessibilityLabel(L10n.wordOrPhrase)
                status
                    .font(Tokens.Typography.caption)
                    .foregroundStyle(Tokens.Colors.label2)
                List(Array(reader.searchResults.enumerated()), id: \.offset) { _, hit in
                    Button { reader.pick(hit) } label: {
                        excerpt(hit.excerpt)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .listStyle(.plain)
                .accessibilityLabel(L10n.searchResults)
            }
            .padding(Tokens.Spacing.s4)
            .onAppear { focused = true }
        }
        .frame(minWidth: Tokens.Control.sheetMinWidth, minHeight: Tokens.Control.sheetMinHeight)
    }

    @ViewBuilder private var status: some View {
        switch reader.searchState {
        case .idle:
            EmptyView()
        case .busy:
            Text(L10n.searching)
        case .done(let q):
            Text(reader.searchResults.isEmpty ? L10n.nothingFound(q) : L10n.found(reader.searchResults.count))
        }
    }

    private func excerpt(_ e: ReaderSearchHit.Excerpt) -> Text {
        let pre = Text(e.pre).foregroundStyle(Tokens.Colors.label2)
        let match = Text(e.match).bold().foregroundStyle(Tokens.Colors.label)
        let post = Text(e.post).foregroundStyle(Tokens.Colors.label2)
        return Text("\(pre)\(match)\(post)")
    }
}
