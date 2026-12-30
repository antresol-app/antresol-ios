import SwiftUI
import VaultCore

/// «Закладки» of the audiobook playing (web player/AudiobookBookmarks.tsx):
/// a bookmark at the place playing now (`ms:N` from the start of the book)
/// with an optional note, and the list — a pick seeks there. Synced like
/// the reader's (AppModel.readerAnnotations).
struct AudiobookBookmarksSheetHost: ViewModifier {
    @Bindable var model: AppModel
    @Binding var open: Bool

    func body(content: Content) -> some View {
        content.sheet(isPresented: $open) {
            if let book = model.audio.book, let store = model.readerAnnotations(itemId: book.card.id) {
                AudiobookBookmarksSheet(audio: model.audio, store: store, onClose: { open = false })
                    .halfSheet()
                    // the sheet in the cover's colours, like the player under it
                    .presentationBackground {
                        ArtworkBackdrop(cover: book.card.poster).environment(\.apiClient, model.api)
                    }
            }
        }
    }
}

/// The sheet: the place now with a note field and «Добавить закладку», then the list.
struct AudiobookBookmarksSheet: View {
    var audio: AudioPlayer
    var store: ReaderAnnotations
    var onClose: () -> Void
    /// The place is taken when the sheet opens: it does not run on while a note is typed.
    @State private var at: Double = 0
    @State private var note = ""
    @State private var marks: [Annotation] = []
    @State private var failed: Set<String> = []

    var body: some View {
        SheetChrome(title: L10n.bookmarks, onCancel: onClose) {
            List {
                Section(L10n.bookmarkAt(L10n.clock(at))) {
                    TextField(L10n.bookmarkNote, text: $note, axis: .vertical)
                        .lineLimit(1...4)
                    ActionButton(L10n.addBookmark, systemImage: "bookmark", role: .primary, size: .compact) { add() }
                }
                // the sheet's title says what the list is
                Section {
                    if marks.isEmpty {
                        Text(L10n.noBookmarks)
                            .foregroundStyle(Tokens.Colors.label2)
                    }
                    ForEach(marks) { mark in
                        Button { jump(mark) } label: { row(mark) }
                            .buttonStyle(.plain)
                            .swipeActions {
                                Button(L10n.delete, role: .destructive) { remove(mark) }
                            }
                            .contextMenu {
                                Button(L10n.removeBookmark, systemImage: "bookmark.slash", role: .destructive) { remove(mark) }
                            }
                            .accessibilityActions {
                                Button(L10n.removeBookmark) { remove(mark) }
                            }
                    }
                }
            }
            .scrollContentBackground(.hidden)
        }
        .frame(minWidth: Tokens.Control.sheetMinWidth, minHeight: Tokens.Control.sheetMinHeight)
        .task {
            at = audio.time
            marks = Self.bookmarks(await store.local())
            failed = await store.failed()
            if let fresh = await store.refresh() { marks = Self.bookmarks(fresh) }
        }
    }

    private static func bookmarks(_ list: [Annotation]) -> [Annotation] {
        list.filter { $0.kind == .bookmark && Annotation.milliseconds($0.locator) != nil }
    }

    private func row(_ mark: Annotation) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Tokens.Spacing.s3) {
            Text(L10n.clock(Double(Annotation.milliseconds(mark.locator) ?? 0) / 1000))
                .font(Tokens.Typography.subsection)
                .monospacedDigit()
                .foregroundStyle(Tokens.Colors.label)
            VStack(alignment: .leading, spacing: Tokens.Spacing.s0_5) {
                if !mark.label.isEmpty {
                    Text(mark.label)
                        .font(Tokens.Typography.rowSubtitle)
                        .foregroundStyle(Tokens.Colors.label2)
                }
                if !mark.note.isEmpty {
                    Text(mark.note)
                        .foregroundStyle(Tokens.Colors.label)
                }
                if failed.contains(mark.id) {
                    Text(L10n.annotationNotSaved)
                        .font(Tokens.Typography.caption)
                        .foregroundStyle(Tokens.Colors.red)
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }

    private func add() {
        let ms = Int64((at * 1000).rounded())
        let chapter = audio.timeline?.chapter(at: ms)?.title ?? ""
        let a = Annotation(kind: .bookmark, locator: "ms:\(ms)", fraction: audio.duration > 0 ? at / audio.duration : 0,
                           label: chapter, note: String(note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Annotation.noteMax)), createdAt: Date())
        marks = Annotation.live(marks + [a])
        note = ""
        Task { await adopt(store.write(a), for: a) }
    }

    /// The server's row replaces the copy; a refusal marks it.
    private func adopt(_ result: AnnotationWrite, for a: Annotation) {
        if let current = result.current {
            marks = Self.bookmarks(Annotation.live(Annotation.overlay(marks, [current])))
        }
        if result.refused { failed.insert(a.id) } else { failed.remove(a.id) }
    }

    private func remove(_ mark: Annotation) {
        marks.removeAll { $0.id == mark.id }
        let gone = mark.tombstone(at: Date())
        Task { await adopt(store.write(gone), for: gone) }
    }

    private func jump(_ mark: Annotation) {
        guard let ms = Annotation.milliseconds(mark.locator) else { return }
        onClose()
        Task { await audio.seek(to: Double(ms) / 1000) }
    }
}
