import SwiftUI

/// The toolbar badge while items are being saved (`DownloadCenter.activeCount`):
/// an arrow and the count; hidden at 0, like the web's DownloadsBadge.
/// Opens «На этом устройстве».
struct DownloadsBadge: View {
    var count: Int
    var action: () -> Void

    var body: some View {
        if count > 0 {
            Button(action: action) {
                // the digits hug the arrow: a Label's title-and-icon gap in a bar item
                // (11 pt) left one digit adrift in a 48-pt pill sized as if for two;
                // now one digit fits the bar's 44-pt circle, the avatar's size
                HStack(spacing: Tokens.Spacing.s1) {
                    Image(systemName: "arrow.down.circle")
                    Text(verbatim: "\(count)")
                }
                .font(Tokens.Typography.buttonSmall)
                .foregroundStyle(Tokens.Colors.label)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.downloadsTitle)
            .accessibilityValue("\(count)")
        }
    }
}
