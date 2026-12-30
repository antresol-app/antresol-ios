import SwiftUI

/// What the balance card under the together capsule holds (the approved mock FixA): «Баланс» and the value on one
/// line, then the system slider from the film (left) to the voices (right), stopping at every quarter, a mark at each stop. The
/// glass, the width (the capsule's) and the corners (the capsule's) come from `TogetherCapsule`, which draws the
/// card in its own glass group so the card grows out of the capsule.
struct TogetherBalanceCard: View {
    @Binding var balance: Double
    /// The slider stops at every quarter.
    static let step = 0.25

    private static func percent(_ b: Double) -> String { L10n.percent(Int((b * 100).rounded())) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: Tokens.Spacing.s2) {
                Text(L10n.togetherBalance)
                    .font(Tokens.Typography.subsection)
                    .foregroundStyle(Tokens.Colors.onMedia)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Text(Self.percent(balance))
                    .font(Tokens.Typography.liveValue)
                    .foregroundStyle(Tokens.Colors.onMedia2)
                    .accessibilityHidden(true)
            }
            .lineLimit(1)
            TickedSlider(value: $balance, label: L10n.togetherBalanceSlider, minimumSymbol: "film", maximumSymbol: "person.2.wave.2",
                         step: Self.step, valueLabel: Self.percent)
                .padding(.top, Tokens.Control.balanceCardTop)
        }
        .padding(.top, Tokens.Control.balanceCardTop)
        .padding(.horizontal, Tokens.Spacing.s4)
        .padding(.bottom, Tokens.Spacing.s3)
        .accessibilityElement(children: .contain)
    }
}
