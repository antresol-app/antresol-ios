import SwiftUI
import VaultCore

/// «Содержание»: the book's table of contents (the current chapter
/// marked), «Закладки» and, for a book in foliate, «Выделения» (highlights
/// and notes), synced through the server.
struct TocSheet: View {
    var toc: [ReaderTocEntry]
    /// The chapter the reader is in (its label: the bundle reports no href).
    var chapter: String
    var bookmarks: [ReaderBookmark]
    var onPick: (String) -> Void
    var onPickBookmark: (ReaderBookmark) -> Void
    var onRemoveBookmark: (ReaderBookmark) -> Void
    /// Highlights and notes; nil hides the segment (PDF, comics).
    var highlights: [Annotation]? = nil
    var onPickHighlight: (Annotation) -> Void = { _ in }
    var onEditNote: (Annotation) -> Void = { _ in }
    var onRemoveHighlight: (Annotation) -> Void = { _ in }
    /// Ids the server refused: their rows say «Не удалось сохранить заметку».
    var failed: Set<String> = []
    var onClose: () -> Void

    enum Tab: Hashable { case contents, bookmarks, highlights }
    @State private var tab: Tab?

    static func title(_ tab: Tab) -> String {
        switch tab {
        case .contents: L10n.contents
        case .bookmarks: L10n.bookmarks
        case .highlights: L10n.highlightsTab
        }
    }

    private var current: Int? { toc.firstIndex { !chapter.isEmpty && $0.label == chapter } }
    /// A book without contents (a comic) opens on its bookmarks.
    private var shown: Tab { tab ?? (toc.isEmpty ? .bookmarks : .contents) }

    var body: some View {
        SheetChrome(title: Self.title(shown), onCancel: onClose) {
            VStack(spacing: 0) {
                SegmentedControl(L10n.contents, options: highlights == nil ? [Tab.contents, .bookmarks] : [Tab.contents, .bookmarks, .highlights],
                                 selected: shown) { Self.title($0) } select: { tab = $0 }
                .padding(.horizontal, Tokens.Spacing.s4)
                .padding(.vertical, Tokens.Spacing.s2)
                switch shown {
                case .contents: contents
                case .bookmarks: marks
                case .highlights: highlightList
                }
            }
        }
        .frame(minWidth: Tokens.Control.sheetMinWidth, minHeight: Tokens.Control.sheetMinHeight)
    }

    @ViewBuilder private var contents: some View {
        if toc.isEmpty {
            empty(L10n.noContents, hint: nil, symbol: "list.bullet")
        } else {
            ScrollViewReader { proxy in
                List {
                    ForEach(Array(toc.enumerated()), id: \.offset) { i, entry in
                        Button { onPick(entry.href) } label: {
                            HStack {
                                Text(entry.label)
                                    .foregroundStyle(Tokens.Colors.label)
                                    .padding(.leading, CGFloat(entry.depth) * Tokens.Control.tocIndent)
                                Spacer()
                                if i == current {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(Tokens.Colors.accent)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(i)
                        .accessibilityAddTraits(i == current ? .isSelected : [])
                    }
                }
                .onAppear { if let current { proxy.scrollTo(current, anchor: .center) } }
            }
        }
    }

    @ViewBuilder private var marks: some View {
        if bookmarks.isEmpty {
            empty(L10n.noBookmarks, hint: L10n.noBookmarksHint, symbol: "bookmark")
        } else {
            List {
                ForEach(bookmarks) { mark in
                    Button { onPickBookmark(mark) } label: {
                        HStack(spacing: Tokens.Spacing.s3) {
                            Image(systemName: "bookmark.fill")
                                .foregroundStyle(Tokens.Colors.red)
                            VStack(alignment: .leading, spacing: Tokens.Spacing.s0_5) {
                                Text(mark.label)
                                    .foregroundStyle(Tokens.Colors.label)
                                    .lineLimit(2)
                                Text(ReaderChromeState.percentText(mark.fraction))
                                    .font(Tokens.Typography.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(Tokens.Colors.label2)
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .swipeActions {
                        Button(L10n.delete, role: .destructive) { onRemoveBookmark(mark) }
                    }
                    .contextMenu {
                        Button(L10n.removeBookmark, systemImage: "bookmark.slash", role: .destructive) { onRemoveBookmark(mark) }
                    }
                }
            }
        }
    }

    @ViewBuilder private var highlightList: some View {
        let list = highlights ?? []
        if list.isEmpty {
            empty(L10n.noHighlights, hint: nil, symbol: "highlighter")
        } else {
            List {
                ForEach(list) { a in
                    Button { onPickHighlight(a) } label: { HighlightRow(annotation: a, failed: failed.contains(a.id)) }
                        .buttonStyle(.plain)
                        .swipeActions {
                            Button(L10n.delete, role: .destructive) { onRemoveHighlight(a) }
                            Button(L10n.editNote) { onEditNote(a) }
                        }
                        .contextMenu {
                            Button(L10n.editNote, systemImage: "square.and.pencil") { onEditNote(a) }
                            Button(L10n.removeHighlight, systemImage: "trash", role: .destructive) { onRemoveHighlight(a) }
                        }
                        .accessibilityActions {
                            Button(L10n.editNote) { onEditNote(a) }
                            Button(L10n.removeHighlight) { onRemoveHighlight(a) }
                        }
                }
            }
        }
    }

    private func empty(_ title: String, hint: String?, symbol: String) -> some View {
        VStack(spacing: Tokens.Spacing.s2) {
            Image(systemName: symbol)
                .font(Tokens.Typography.heroSymbol)
                .foregroundStyle(Tokens.Colors.label3)
            Text(title)
                .font(Tokens.Typography.subsection)
            if let hint {
                Text(hint)
                    .font(Tokens.Typography.caption)
                    .foregroundStyle(Tokens.Colors.label2)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(Tokens.Spacing.s6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
