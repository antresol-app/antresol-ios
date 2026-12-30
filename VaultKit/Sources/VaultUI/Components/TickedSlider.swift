import SwiftUI

/// The system slider (the iOS 26 Liquid Glass track and thumb: nothing of it is drawn here) from 0 to 1, stopping
/// every `step`, an SF Symbol at each end (Control Center's volume icons) and a short upright mark at every stop, as the
/// «Размер текста» slider in iOS Settings has: white where the track is filled, translucent past the thumb. The marks
/// are under the slider (its background), so the thumb covers the one it stands on; the slider draws no tick dots
/// of its own (no `SliderTick`).
struct TickedSlider: View {
    @Binding var value: Double
    /// What VoiceOver calls it.
    var label: String
    var minimumSymbol: String
    var maximumSymbol: String
    /// The stops: 0, step, 2 × step … 1.
    var step: Double
    /// What VoiceOver says for a value.
    var valueLabel: (Double) -> String

    private var stops: [Double] { Array(stride(from: 0, through: 1, by: step)) }

    /// The thumb's value rounded to the nearest stop, so it moves from stop to stop.
    private var snapped: Binding<Double> {
        Binding(get: { value }, set: { value = min(1, max(0, ($0 / step).rounded() * step)) })
    }

    var body: some View {
        HStack(spacing: Tokens.Spacing.s3) {
            end(minimumSymbol)
            // the stops are kept by the binding: the system's stepped slider (`step:`) draws a dot under the track at
            // every stop, whatever `tick:` says (checked on the iOS 27 simulator), and the marks take their place
            Slider(value: snapped, in: 0...1) { Text(label) }
            // the label is VoiceOver's (a Mac would print it beside the track)
            .labelsHidden()
            .tint(Tokens.Colors.onMedia)
            .background {
                TickMarksLayout(fractions: stops, inset: Tokens.Control.sliderTickInset) {
                    ForEach(stops, id: \.self) { stop in
                        RoundedRectangle(cornerRadius: Tokens.Control.sliderTickRadius, style: .continuous)
                            .fill(stop <= value ? Tokens.Colors.onMedia : Tokens.Colors.onMedia3)
                            .frame(width: Tokens.Control.sliderTickWidth, height: Tokens.Control.sliderTickHeight)
                    }
                }
                .accessibilityHidden(true)
            }
            .accessibilityValue(valueLabel(value))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: value = min(1, value + step)
                case .decrement: value = max(0, value - step)
                @unknown default: break
                }
            }
            end(maximumSymbol)
        }
    }

    private func end(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(Tokens.Typography.sliderSymbol)
            .foregroundStyle(Tokens.Colors.onMedia)
            .accessibilityHidden(true)
    }
}

/// Marks centred where the system slider's thumb stops: a stop at `f` is the thumb's centre for that value,
/// `inset` (`Tokens.Control.sliderTickInset`) + f × (width − 2 × inset) from the track's leading end, on the
/// track's centre line (the middle of the slider's frame).
struct TickMarksLayout: Layout {
    var fractions: [Double]
    var inset: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let height = subviews.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0
        return CGSize(width: proposal.width ?? 0, height: proposal.height ?? height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let span = max(0, bounds.width - 2 * inset)
        for (i, view) in subviews.enumerated() where i < fractions.count {
            let x = bounds.minX + inset + span * CGFloat(fractions[i])
            view.place(at: CGPoint(x: x, y: bounds.midY), anchor: .center, proposal: .unspecified)
        }
    }
}
