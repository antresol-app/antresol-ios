import SwiftUI
import VaultCore

/// A row of a step: its words, the detail under them, the badges, a mark
/// on the last choice and a chevron on one that opens a next list.
struct WayRowView: View {
    var row: WayRow
    var busy = false

    var body: some View {
        HStack(spacing: Tokens.Spacing.s3) {
            VStack(alignment: .leading, spacing: Tokens.Spacing.s1) {
                Text(row.label)
                    .foregroundStyle(Tokens.Colors.label)
                    .multilineTextAlignment(.leading)
                if let detail = row.detail {
                    Text(detail)
                        .font(Tokens.Typography.meta)
                        .foregroundStyle(Tokens.Colors.label2)
                        .multilineTextAlignment(.leading)
                }
                if !row.badges.isEmpty {
                    ChipFlow(spacing: Tokens.Spacing.s2) {
                        ForEach(row.badges, id: \.self) { Badge($0) }
                    }
                }
            }
            Spacer(minLength: 0)
            if busy {
                ProgressView().controlSize(.small)
            } else if row.current {
                Image(systemName: "checkmark").foregroundStyle(Tokens.Colors.accent)
            } else if !row.final {
                Image(systemName: "chevron.forward").foregroundStyle(Tokens.Colors.label3)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(row.current ? .isSelected : [])
    }
}
