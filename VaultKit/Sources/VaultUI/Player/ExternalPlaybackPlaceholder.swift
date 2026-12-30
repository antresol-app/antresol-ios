import SwiftUI

/// The picture area while the video plays on an AirPlay receiver:
/// «Воспроизводится на <route>» on black.
struct ExternalPlaybackPlaceholder: View {
    var routeName: String

    var body: some View {
        VStack(spacing: Tokens.Spacing.s3) {
            Image(systemName: "airplayvideo")
                .font(Tokens.Typography.heroSymbol)
                .foregroundStyle(Tokens.Colors.label2)
            Text(L10n.playingOn(routeName))
                .font(Tokens.Typography.subsection)
                .foregroundStyle(Tokens.Colors.label)
                .multilineTextAlignment(.center)
        }
        .padding(Tokens.Spacing.s4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Tokens.Colors.stage)
        .accessibilityElement(children: .combine)
    }
}
