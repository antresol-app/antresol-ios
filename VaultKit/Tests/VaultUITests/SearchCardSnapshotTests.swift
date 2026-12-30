import SwiftUI
import Testing
@testable import VaultUI

/// The search card in its four states, with a title too long for two lines
/// (`app-c-search-card-states`). A turning spinner (an unknown fraction) is a
/// platform view `ImageRenderer` does not draw, so every transfer here knows
/// how far it got.
@MainActor
@Suite(.serialized) struct SearchCardSnapshotTests {
    private func card(_ title: String, detail: String?, look: CardLook) -> some View {
        SearchCardView(title: title, detail: detail, poster: nil, actionLabel: "Download", look: look,
                       onAction: {}, onCancel: {}, onOpen: { _, _ in })
    }

    @Test func states() throws {
        let long = "A very long clip title that has to wrap onto a second line and then be cut off at the very end"
        let view = VStack(spacing: Tokens.Spacing.s4) {
            card(long, detail: "Sample channel · 12:34", look: .action(message: nil))
            card("Second clip", detail: "Sample channel · 1:02:03",
                 look: .progress(fraction: 0.4, text: "Downloading 40%", cancellable: true))
            card("Third clip", detail: "Already in the library", look: .open(itemId: 42))
            card("Fourth clip", detail: nil, look: .action(message: "This clip is not available"))
        }
        .padding(Tokens.Spacing.gutter)
        try SnapshotSupport.snapshot("search-card-states", view, width: 402)
    }

    /// A book's cover (2:3) and an album's (square) beside the words, at a
    /// phone's width and at the widest card (`app-c-search-card-covers`).
    @Test func covers() throws {
        let long = "Преступление и наказание: роман в шести частях с эпилогом, издание с комментариями"
        let view = VStack(spacing: Tokens.Spacing.s4) {
            SearchCardView(title: "Преступление и наказание", detail: "Фёдор Достоевский · 1866", poster: nil, art: .portrait,
                           actionLabel: "Добавить", look: .action(message: nil), onAction: {}, onCancel: {}, onOpen: { _, _ in })
            SearchCardView(title: long, detail: "Фёдор Достоевский · 1866", poster: nil, art: .portrait,
                           actionLabel: "Добавить", look: .progress(fraction: 0.4, text: "Скачивается 40%", cancellable: true),
                           onAction: {}, onCancel: {}, onOpen: { _, _ in })
            SearchCardView(title: "Abbey Road", detail: "The Beatles · 1969", poster: nil, art: .square,
                           actionLabel: "Добавить", look: .open(itemId: 7, kind: "album"), onAction: {}, onCancel: {}, onOpen: { _, _ in })
        }
        .padding(Tokens.Spacing.gutter)
        try SnapshotSupport.snapshot("search-card-covers", view, width: 402)
    }
}
