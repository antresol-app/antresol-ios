import SwiftUI
import VaultCore

/// The comic reader's progress scale, opened from the page counter: the
/// page slider (right to left for manga) over «12 / 180».
struct ComicProgress: View {
    var paging: ComicPaging
    var onSlide: (Int) -> Void
    /// A finger went down on the slider (true) or let go (false).
    var onHold: (Bool) -> Void = { _ in }
    private let palette = ReaderPalette(.night)

    var body: some View {
        VStack(spacing: Tokens.Spacing.s1) {
            if paging.count > 1 {
                PageSlider(paging: paging, accent: palette.label, track: palette.track, onChange: onSlide, onHold: onHold)
            }
            Text(paging.label)
                .font(Tokens.Typography.chromeLabel)
                .monospacedDigit()
                .foregroundStyle(palette.label2)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// The page slider, drawn by hand (it runs right to left for manga and
/// renders in snapshots): the track fills from the first page's end.
struct PageSlider: View {
    var paging: ComicPaging
    var accent: Color
    var track: Color
    var onChange: (Int) -> Void
    var onHold: (Bool) -> Void = { _ in }
    @State private var held = false

    private var position: Double {
        guard paging.count > 1 else { return 0 }
        return Double(paging.sliderValue(page: paging.page) - 1) / Double(paging.count - 1)
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let x = w * position
            ZStack(alignment: .leading) {
                Capsule().fill(track).frame(height: Tokens.Control.trackHeight)
                Capsule().fill(accent)
                    .frame(width: paging.direction == .rtl ? w - x : x, height: Tokens.Control.trackHeight)
                    .offset(x: paging.direction == .rtl ? x : 0)
                Circle()
                    .fill(accent)
                    .frame(width: Tokens.Spacing.s3, height: Tokens.Spacing.s3)
                    .offset(x: x - Tokens.Spacing.s3 / 2)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .heldDrag(onChanged: { g in
                guard w > 0, paging.count > 1 else { return }
                if !held { held = true; onHold(true) }
                let f = min(max(g.location.x / w, 0), 1)
                onChange(Int((f * Double(paging.count - 1)).rounded()) + 1)
            }, onEnded: { _ in letGo() }, onCancel: letGo)
        }
        .scaleTouchHeight()
        .accessibilityElement()
        .accessibilityLabel(L10n.pageSlider)
        .accessibilityValue(paging.label)
        .accessibilityAdjustableAction { direction in
            // forward is the next page whatever the direction
            guard let p = paging.step(direction == .increment ? 1 : -1) else { return }
            onChange(paging.sliderValue(page: p))
        }
    }

    private func letGo() {
        guard held else { return }
        held = false
        onHold(false)
    }
}

/// «Вид» (web ComicReader view menu): «Режим» Постранично / Лента,
/// «Направление» Справа налево / Слева направо, and on a wide screen
/// «На экране» Одна страница / Разворот.
struct ComicViewPanel: View {
    var mode: ComicMode
    var direction: ComicDirection
    var spread: Bool
    var showSpread: Bool
    var onMode: (ComicMode) -> Void
    var onDirection: (ComicDirection) -> Void
    var onSpread: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s4) {
            section(L10n.modeHeading) {
                MenuRow(title: L10n.modePaged, checked: mode == .paged) { onMode(.paged) }
                RowSeparator().padding(.leading, Tokens.Spacing.s4)
                MenuRow(title: L10n.modeRibbon, detail: L10n.modeRibbonDetail, checked: mode == .ribbon) { onMode(.ribbon) }
            }
            section(L10n.directionHeading) {
                MenuRow(title: L10n.directionRtl, checked: direction == .rtl) { onDirection(.rtl) }
                RowSeparator().padding(.leading, Tokens.Spacing.s4)
                MenuRow(title: L10n.directionLtr, checked: direction == .ltr) { onDirection(.ltr) }
            }
            if showSpread && mode == .paged {
                section(L10n.onScreenHeading) {
                    MenuRow(title: L10n.onePage, checked: !spread) { onSpread(false) }
                    RowSeparator().padding(.leading, Tokens.Spacing.s4)
                    MenuRow(title: L10n.spread, detail: L10n.spreadDetail, checked: spread) { onSpread(true) }
                }
            }
        }
        .foregroundStyle(Tokens.Colors.label)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: @escaping () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s1) {
            Text(title)
                .font(Tokens.Typography.captionStrong)
                .foregroundStyle(Tokens.Colors.label2)
                .accessibilityAddTraits(.isHeader)
            InsetGroup(content: content)
        }
    }
}
