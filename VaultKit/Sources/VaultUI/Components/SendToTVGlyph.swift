import SwiftUI

/// «Продолжить на TV» (icon A): a TV screen on a stand with an arrow into it. Drawn on a 24 × 24 grid and
/// scaled to the rect: the screen `2.5,4 19×13 r2`, the stand `M8 21h8`, the arrow `M9 10.5h6` with its head
/// `M12.5 8l2.5 2.5-2.5 2.5`. Stroked with `strokeStyle(size:)` (1.8 of 24, round ends), as the system
/// symbols beside it in the player are.
nonisolated struct SendToTVGlyph: Shape {
    /// The grid the geometry is written on.
    static let grid: CGFloat = 24
    /// The stroke on the grid.
    static let gridStroke: CGFloat = 1.8

    func path(in rect: CGRect) -> Path {
        let k = min(rect.width, rect.height) / Self.grid
        let o = CGPoint(x: rect.midX - Self.grid * k / 2, y: rect.midY - Self.grid * k / 2)
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: o.x + x * k, y: o.y + y * k) }
        var path = Path()
        path.addRoundedRect(in: CGRect(origin: p(2.5, 4), size: CGSize(width: 19 * k, height: 13 * k)),
                            cornerSize: CGSize(width: 2 * k, height: 2 * k), style: .circular)
        path.move(to: p(8, 21))
        path.addLine(to: p(16, 21))
        path.move(to: p(9, 10.5))
        path.addLine(to: p(15, 10.5))
        path.move(to: p(12.5, 8))
        path.addLine(to: p(15, 10.5))
        path.addLine(to: p(12.5, 13))
        return path
    }

    /// The stroke for a glyph `size` points across.
    static func strokeStyle(size: CGFloat) -> StrokeStyle {
        StrokeStyle(lineWidth: gridStroke / grid * size, lineCap: .round, lineJoin: .round)
    }
}

/// The glyph as the player's buttons draw theirs: `Tokens.Control.iconGlyph` across, in the label colour
/// over media.
struct SendToTVIcon: View {
    var body: some View {
        SendToTVGlyph()
            .stroke(style: SendToTVGlyph.strokeStyle(size: Tokens.Control.iconGlyph))
            .foregroundStyle(Tokens.Colors.onMedia)
            .iconGlyph()
            .accessibilityHidden(true)
    }
}
