import SwiftUI
import VaultCore

/// A highlight or note in «Содержание» → «Выделения».
struct HighlightRow: View {
    var annotation: Annotation
    var failed = false

    var body: some View {
        HStack(alignment: .top, spacing: Tokens.Spacing.s3) {
            Capsule()
                .fill((annotation.highlightColor ?? .yellow).fill)
                .frame(width: Tokens.Spacing.s1)
            VStack(alignment: .leading, spacing: Tokens.Spacing.s0_5) {
                if !annotation.excerpt.isEmpty {
                    Text(annotation.excerpt)
                        .foregroundStyle(Tokens.Colors.label)
                        .lineLimit(3)
                }
                if !annotation.note.isEmpty {
                    Text(annotation.note)
                        .font(Tokens.Typography.rowSubtitle)
                        .foregroundStyle(annotation.excerpt.isEmpty ? Tokens.Colors.label : Tokens.Colors.label2)
                }
                Text([annotation.label, ReaderChromeState.percentText(annotation.fraction)].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(Tokens.Typography.caption)
                    .monospacedDigit()
                    .foregroundStyle(Tokens.Colors.label2)
                if failed {
                    Text(L10n.annotationNotSaved)
                        .font(Tokens.Typography.caption)
                        .foregroundStyle(Tokens.Colors.red)
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

/// One of the highlight colours to pick: a dot, ringed when chosen, on a 44-pt target.
struct HighlightSwatch: View {
    var color: Annotation.Color
    var selected: Bool
    var diameter: CGFloat
    var label: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(color.fill)
                .frame(width: diameter, height: diameter)
                .overlay {
                    if selected { Circle().strokeBorder(Tokens.Colors.label, lineWidth: Tokens.Stroke.selection) }
                }
                .frame(minWidth: Tokens.Control.minHit, minHeight: Tokens.Control.minHit)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
