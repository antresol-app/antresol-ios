import SwiftUI
import VaultCore

/// Where a speed or sleep trigger sits: on the dark full player or on a page.
enum MenuTone: Sendable {
    case player, page
}

/// The trigger of «Скорость»: «1,25×» on the player, with the gauge on a page.
struct SpeedLabel: View {
    var rate: Double
    var tone: MenuTone

    var body: some View {
        HStack(spacing: Tokens.Spacing.s1) {
            if tone == .page { Image(systemName: "gauge.with.dots.needle.67percent") }
            Text(L10n.rateLabel(rate))
                .font(Tokens.Typography.button)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(Tokens.Typography.minimumScale)
        }
        .foregroundStyle(tone == .player ? Tokens.Colors.onMedia2 : Tokens.Colors.label)
        .frame(minWidth: Tokens.Control.minHit, minHeight: Tokens.Control.minHit)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.speedAria(rate))
    }
}

/// «Скорость» of an audiobook, as in Apple Podcasts: a popover with its tail
/// on the button, a row of circles 0,75× … 3× that scrolls sideways. The
/// speed is remembered for the next book.
struct SpeedMenu: View {
    @Bindable var model: AppModel
    @State private var open = false
    /// The remembered speed, re-read after a change while no book plays.
    @State private var stored: Double?

    private var rate: Double {
        model.audio.content == .audiobook ? model.audio.rate : (stored ?? SpeedSteps.load(model.defaults))
    }

    var body: some View {
        Button { open = true } label: {
            SpeedLabel(rate: rate, tone: .player)
        }
        .buttonStyle(.plain)
        .popover(isPresented: $open, arrowEdge: .bottom) {
            SpeedPicker(rate: rate, choose: set)
                .presentationCompactAdaptation(.popover)
                .preferredColorScheme(.dark)
        }
    }

    private func set(_ r: Double) {
        if model.audio.content == .audiobook {
            model.audio.setRate(r)
        } else {
            SpeedSteps.save(r, model.defaults)
            stored = r
        }
    }
}
