import SwiftUI
import VaultCore

extension Annotation.Color {
    /// The colour's fill (Tokens: web reader/highlights.ts HIGHLIGHT_FILL).
    var fill: Color {
        switch self {
        case .yellow: Tokens.Colors.highlightYellow
        case .green: Tokens.Colors.highlightGreen
        case .blue: Tokens.Colors.highlightBlue
        case .pink: Tokens.Colors.highlightPink
        }
    }
}

/// The menu over selected text or a tapped highlight (web SelectionMenu):
/// «Выделить» in four colours, «Заметка», and «Убрать выделение» for a highlight.
struct TextMenuBar: View {
    var current: Annotation.Color?
    var removable: Bool
    var onColor: (Annotation.Color) -> Void
    var onNote: () -> Void
    var onRemove: () -> Void

    var body: some View {
        HStack(spacing: Tokens.Spacing.s2) {
            ForEach(Annotation.Color.allCases, id: \.self) { c in
                HighlightSwatch(color: c, selected: current == c, diameter: Tokens.Spacing.s6 + Tokens.Spacing.s1,
                                label: L10n.highlightAs(c)) { onColor(c) }
            }
            Divider().frame(height: Tokens.Control.dividerHeight)
            Button(action: onNote) {
                Label(L10n.noteTitle, systemImage: "square.and.pencil")
                    .font(Tokens.Typography.rowSubtitle)
                    .foregroundStyle(Tokens.Colors.label)
                    .frame(minHeight: Tokens.Control.minHit)
                    .padding(.horizontal, Tokens.Spacing.s2)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if removable {
                GlyphButton(systemImage: "trash", label: L10n.removeHighlight, font: Tokens.Typography.body, action: onRemove)
            }
        }
        .padding(.horizontal, Tokens.Spacing.s2)
        .glass(in: Capsule(style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.selectedText)
    }
}

/// «Заметка»: the highlighted text, the note and its colour.
struct NoteSheet: View {
    var excerpt: String
    @State var note: String
    @State var color: Annotation.Color
    var onSave: (String, Annotation.Color) -> Void
    var onCancel: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        SheetChrome(title: L10n.noteTitle, onCancel: onCancel, confirmTitle: L10n.save, onConfirm: { onSave(note, color) }) {
            Form {
                if !excerpt.isEmpty {
                    Section {
                        Text(excerpt)
                            .font(Tokens.Typography.rowSubtitle)
                            .foregroundStyle(Tokens.Colors.label2)
                            .lineLimit(6)
                    }
                }
                Section {
                    TextField(L10n.yourNote, text: $note, axis: .vertical)
                        .lineLimit(4...12)
                        // the server refuses a longer one (the web's maxLength)
                        .onChange(of: note) { _, v in if v.count > Annotation.noteMax { note = String(v.prefix(Annotation.noteMax)) } }
                        .focused($focused)
                }
                Section(L10n.highlightColor) {
                    HStack(spacing: Tokens.Spacing.s4) {
                        ForEach(Annotation.Color.allCases, id: \.self) { c in
                            HighlightSwatch(color: c, selected: color == c, diameter: Tokens.Spacing.s8,
                                            label: L10n.colorName(c)) { color = c }
                        }
                    }
                }
            }
            .onAppear { focused = true }
        }
        .frame(minWidth: Tokens.Control.sheetMinWidth, minHeight: Tokens.Control.sheetMinHeight)
    }
}
