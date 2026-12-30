import SwiftUI

/// The Antresol mark «Дом» on the 1024-unit grid of the app icon
/// (App/AppIcon.icon; its generator, make-icon.py, is not in this repository): a glass house (a rounded pentagon, 74 % of
/// the tile) with a bold rounded play inside it. The same constants as the
/// generator, so the in-app mark and the icon match.
struct AntresolHouse: View {
    /// Reduce Transparency: an opaque white house at low opacity, no stroke or shadow.
    var opaque = false

    // make-icon.py: HW, APEX_Y, EAVE_Y, BOTTOM_Y, R_APEX, R_EAVE, R_BOTTOM
    private static let halfWidth: CGFloat = 380
    private static let apexY: CGFloat = 143, eaveY: CGFloat = 356, bottomY: CGFloat = 847
    private static let house: [(CGPoint, CGFloat)] = [
        (CGPoint(x: 512, y: apexY), 160),
        (CGPoint(x: 512 + halfWidth, y: eaveY), 200),
        (CGPoint(x: 512 + halfWidth, y: bottomY), 100),
        (CGPoint(x: 512 - halfWidth, y: bottomY), 100),
        (CGPoint(x: 512 - halfWidth, y: eaveY), 200),
    ]
    // make-icon.py: PLAY_H, PLAY_CY, PLAY_R (optically centred triangle)
    private static let play: [(CGPoint, CGFloat)] = {
        let h: CGFloat = 330, cy: CGFloat = 565, r: CGFloat = 40
        let w = h * sqrt(3) / 2 * 1.02
        let left = 512 - w / 2 + w * 0.144
        return [(CGPoint(x: left, y: cy - h / 2), r), (CGPoint(x: left + w, y: cy), r), (CGPoint(x: left, y: cy + h / 2), r)]
    }()

    /// A convex polygon with circular corners (the generator's rounded_polygon).
    private static func rounded(_ pts: [(CGPoint, CGFloat)], scale u: CGFloat) -> Path {
        var p = Path()
        let n = pts.count
        let last = pts[n - 1].0, first = pts[0].0
        p.move(to: CGPoint(x: (last.x + first.x) / 2 * u, y: (last.y + first.y) / 2 * u))
        for i in 0..<n {
            let corner = pts[i].0, next = pts[(i + 1) % n].0
            p.addArc(tangent1End: CGPoint(x: corner.x * u, y: corner.y * u),
                     tangent2End: CGPoint(x: next.x * u, y: next.y * u), radius: pts[i].1 * u)
        }
        p.closeSubpath()
        return p
    }

    var body: some View {
        GeometryReader { geo in
            let u = min(geo.size.width, geo.size.height) / 1024
            let house = Self.rounded(Self.house, scale: u)
            let play = Self.rounded(Self.play, scale: u)
            ZStack {
                if opaque {
                    house.fill(Color.white.opacity(0.22))
                } else {
                    house
                        .fill(LinearGradient(colors: [.white.opacity(0.34), .white.opacity(0.08)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .shadow(color: Tokens.Identity.shadow.opacity(0.36), radius: 22 * u, y: 18 * u)
                    house.stroke(Color.white.opacity(0.6), lineWidth: max(0.5, 4 * u))
                }
                play.fill(Color.white)
                    .shadow(color: Tokens.Identity.shadow.opacity(opaque ? 0 : 0.32), radius: 10 * u, y: 6 * u)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// The Antresol mark (the core's web/src/components/Logo.tsx, App/AppIcon.icon): the
/// glass house with a play on the violet rounded tile.
public struct LogoMark: View {
    var size: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(size: CGFloat = 28) {
        self.size = size
    }

    public var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.2227, style: .continuous)
                .fill(LinearGradient(colors: [Tokens.Identity.tileTop, Tokens.Identity.tileBottom],
                                     startPoint: UnitPoint(x: 0.15, y: 0), endPoint: UnitPoint(x: 0.85, y: 1)))
            AntresolHouse(opaque: reduceTransparency)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
