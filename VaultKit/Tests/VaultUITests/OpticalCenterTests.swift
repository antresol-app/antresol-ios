import CoreGraphics
import SwiftUI
import Testing
@testable import VaultUI

/// Optical centring of the symbols in the player's round buttons and the «Смотреть вместе» capsule,
/// measured on rendered pixels the way `OpticalCenter`'s table is: the glyph's alpha-weighted centroid
/// and its bright ink box, against the centre of its circle (or of its layout box).
@MainActor
@Suite struct OpticalCenterTests {
    /// Where the ink of a rendering sits, in points from the image's top left.
    struct Ink {
        /// Centre of the box around the bright pixels (the full-contrast part of the glyph).
        var boxCentre: CGPoint
        /// Alpha-weighted centre of everything above the floor.
        var centroid: CGPoint
    }

    /// The ink of `image` inside `region` (points): the box of pixels brighter than `boxAbove`, the centroid of
    /// the brightness above `floor` (the disc behind a glyph, black when there is none).
    private func ink(_ image: CGImage, scale: CGFloat, region: CGRect? = nil, floor: Int = 0, boxAbove: Int = 150) -> Ink {
        let w = image.width, h = image.height
        let px = SnapshotSupport.rgba(image)
        let r = region ?? CGRect(x: 0, y: 0, width: CGFloat(w) / scale, height: CGFloat(h) / scale)
        let x0 = max(0, Int(r.minX * scale)), x1 = min(w, Int(r.maxX * scale))
        let y0 = max(0, Int(r.minY * scale)), y1 = min(h, Int(r.maxY * scale))
        var minX = w, maxX = -1, minY = h, maxY = -1
        var sum = 0.0, sx = 0.0, sy = 0.0
        for y in y0..<y1 {
            for x in x0..<x1 {
                let v = Int(px[(y * w + x) * 4])
                if v > boxAbove { minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y) }
                let weight = Double(max(0, v - floor))
                sum += weight; sx += weight * (Double(x) + 0.5); sy += weight * (Double(y) + 0.5)
            }
        }
        #expect(maxX >= 0 && sum > 0, "no ink in \(r)")
        return Ink(boxCentre: CGPoint(x: Double(minX + maxX + 1) / 2 / scale, y: Double(minY + maxY + 1) / 2 / scale),
                   centroid: CGPoint(x: sx / sum / scale, y: sy / sum / scale))
    }

    /// The ink of a symbol as the circles draw it (the 22-pt glyph box, `Font.headline`), without any offset,
    /// minus the box's centre: what `OpticalCenter` is measured from. x right, y down.
    private func bare(_ symbol: String) throws -> Ink {
        let scale: CGFloat = 8
        let side = Tokens.Control.minHit
        let view = Image(systemName: symbol)
            .font(Tokens.Typography.icon)
            .foregroundStyle(Tokens.Colors.onMedia)
            .iconGlyph()
            .frame(width: side, height: side)
        let image = try SnapshotSupport.render(view, width: side, scale: scale)
        let m = ink(image, scale: scale)
        let c = side / 2
        return Ink(boxCentre: CGPoint(x: m.boxCentre.x - c, y: m.boxCentre.y - c), centroid: CGPoint(x: m.centroid.x - c, y: m.centroid.y - c))
    }

    private func roundedToHalf(_ v: CGFloat) -> CGFloat { (v * 2).rounded() / 2 }

    /// The table's entry is what the rendering measures: the centroid's offset from the box, negated, to half a point.
    /// (A new OS or symbol revision that moves the glyph fails here: measure again.)
    @Test(arguments: ["shareplay"])
    func tableEntryIsTheMeasuredCentroid(_ symbol: String) throws {
        let m = try bare(symbol)
        let want = CGSize(width: roundedToHalf(-m.centroid.x), height: roundedToHalf(-m.centroid.y))
        let have = OpticalCenter.offset(symbol)
        #expect(have == want, "\(symbol): centroid (\(m.centroid.x), \(m.centroid.y)) wants \(want), the table has \(have)")
    }

    /// «Выйти»'s door and arrow: the approved entry (+1.5 pt right, from the centroid at 20 pt regular, −1.77 pt) puts
    /// the centroid within half a point of the centre at the capsule's own size too (17 pt semibold: −1.03 pt here,
    /// −1.21 pt on the iOS simulator), and no further than that up or down.
    @Test func leaveEntryCentresTheDoor() throws {
        let symbol = TogetherCapsule.leaveSymbol
        let m = try bare(symbol)
        let have = OpticalCenter.offset(symbol)
        #expect(have == CGSize(width: 1.5, height: 0))
        #expect(m.centroid.x < -0.75, "\(symbol): the door no longer pulls the centroid left (\(m.centroid.x)): measure again")
        #expect(abs(m.centroid.x + have.width) <= 0.5 && abs(m.centroid.y + have.height) <= 0.5,
                "\(symbol): centroid (\(m.centroid.x), \(m.centroid.y)) moved by \(have) is off the centre")
    }

    /// The microphones and the reactions' face of the together capsule are centred in their box by their ink: no entry
    /// in the table, and none needed. (The door of «Выйти» is not: `tableEntryIsTheMeasuredCentroid`.)
    @Test(arguments: ["mic", "mic.slash", Tokens.Symbols.reactions])
    func togetherCapsuleGlyphsAreBoxCentred(_ symbol: String) throws {
        let m = try bare(symbol)
        #expect(OpticalCenter.offset(symbol) == .zero)
        #expect(abs(m.boxCentre.x) <= 0.5 && abs(m.boxCentre.y) <= 0.5, "\(symbol)'s ink box is \(m.boxCentre.x), \(m.boxCentre.y) pt off its box")
    }

    /// The reactions' face is outlined like the microphone and the speaker beside it, not a filled disc (the 2026
    /// symbols moved the outline to `face.smiling.inverse`): most of its ink box is empty.
    @Test func reactionsFaceIsOutlined() throws {
        let scale: CGFloat = 8
        let side = Tokens.Control.minHit
        let view = Image(systemName: Tokens.Symbols.reactions)
            .font(Tokens.Typography.icon)
            .foregroundStyle(Tokens.Colors.onMedia)
            .iconGlyph()
            .frame(width: side, height: side)
        let image = try SnapshotSupport.render(view, width: side, scale: scale)
        let w = image.width, h = image.height
        let px = SnapshotSupport.rgba(image)
        var minX = w, maxX = -1, minY = h, maxY = -1, lit = 0
        for y in 0..<h { for x in 0..<w where px[(y * w + x) * 4] > 128 {
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y); lit += 1
        } }
        try #require(maxX >= 0, "no ink")
        let fill = Double(lit) / Double((maxX - minX + 1) * (maxY - minY + 1))
        #expect(fill < 0.45, "\(Tokens.Symbols.reactions) fills \(Int(fill * 100)) % of its box: a solid face, not an outline")
    }

    /// A circle button's glyph against its glass disc (flat glass: #2C2C2E), in points.
    private func inCircle(_ image: CGImage, scale: CGFloat, region: CGRect) -> (box: CGSize, centroid: CGSize, circle: CGFloat) {
        let w = image.width, h = image.height
        let px = SnapshotSupport.rgba(image)
        let x0 = Int(region.minX * scale), x1 = min(w, Int(region.maxX * scale))
        let y0 = Int(region.minY * scale), y1 = min(h, Int(region.maxY * scale))
        var minX = w, maxX = -1, minY = h, maxY = -1
        for y in y0..<y1 {
            for x in x0..<x1 where px[(y * w + x) * 4] > 20 {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        let circle = CGRect(x: CGFloat(minX) / scale, y: CGFloat(minY) / scale,
                            width: CGFloat(maxX - minX + 1) / scale, height: CGFloat(maxY - minY + 1) / scale)
        let m = ink(image, scale: scale, region: circle, floor: 0x2C)
        return (CGSize(width: m.boxCentre.x - circle.midX, height: m.boxCentre.y - circle.midY),
                CGSize(width: m.centroid.x - circle.midX, height: m.centroid.y - circle.midY), circle.width)
    }

    /// «Смотреть вместе» in its glass circle: the glyph's ink box and its centroid are on the circle's centre.
    @Test func togetherCircleButton() throws {
        let scale: CGFloat = 4
        let image = try SnapshotSupport.render(MediaCircleButton(systemImage: "shareplay", label: "x") {}, width: 80, scale: scale)
        let m = inCircle(image, scale: scale, region: CGRect(x: 0, y: 0, width: 80, height: CGFloat(image.height) / scale))
        #expect(abs(m.circle - Tokens.Control.minHit) < 1, "the circle is \(m.circle) pt")
        #expect(abs(m.box.width) <= 0.5 && abs(m.box.height) <= 0.5, "the glyph's ink box is \(m.box.width), \(m.box.height) pt off the circle's centre")
        #expect(abs(m.centroid.width) <= 0.5 && abs(m.centroid.height) <= 0.5, "the glyph's centroid is \(m.centroid.width), \(m.centroid.height) pt off")
    }

    /// The same circle in the player's top bar, where the owner saw it low: the last disc of the row.
    @Test func playerTopBarTogetherButton() throws {
        let scale: CGFloat = 3
        let state = PlayerChromeState(title: "Fixture Two", subtitle: "2021", time: 754, total: 6021, reachableEnd: 1300, playing: true,
                                      waiting: false, partLabel: nil, qualityLabel: nil, canPictureInPicture: true,
                                      showsFullScreen: false, isFullScreen: false)
        let stand = Image(systemName: "airplayvideo").font(.title3).foregroundStyle(Tokens.Colors.label)
        let view = PlayerChrome(state: state, actions: .init(together: {})) { stand }
            .frame(height: 760)
            .background(Color.black)
        let image = try SnapshotSupport.render(view, width: 390, scale: scale)
        // the row's circles and capsule, left to right, in the top 90 pt: ✕, PiP + AirPlay, «Смотреть вместе»
        let px = SnapshotSupport.rgba(image)
        let w = image.width
        let bandRows = Int(90 * scale)
        var lit = [Bool](repeating: false, count: w)
        for y in 0..<bandRows { for x in 0..<w where px[(y * w + x) * 4] > 20 { lit[x] = true } }
        var runs: [Range<Int>] = []
        var start: Int?
        for x in 0...w {
            let on = x < w && lit[x]
            if on, start == nil { start = x }
            if !on, let s = start { runs.append(s..<x); start = nil }
        }
        #expect(runs.count == 3, "expected ✕, the capsule and the together circle, found \(runs.count) shapes")
        let last = try #require(runs.last)
        let region = CGRect(x: CGFloat(last.lowerBound) / scale - 1, y: 0, width: CGFloat(last.count) / scale + 2, height: 90)
        let m = inCircle(image, scale: scale, region: region)
        #expect(abs(m.circle - Tokens.Control.minHit) < 1, "the last shape is \(m.circle) pt wide, not the circle")
        #expect(abs(m.box.width) <= 0.5 && abs(m.box.height) <= 0.5, "the glyph's ink box is \(m.box.width), \(m.box.height) pt off the circle's centre")
        #expect(abs(m.centroid.width) <= 0.5 && abs(m.centroid.height) <= 0.5, "the glyph's centroid is \(m.centroid.width), \(m.centroid.height) pt off")
        if let path = ProcessInfo.processInfo.environment["SHAREPLAY_TOPBAR_PNG"] {
            let bar = try #require(image.cropping(to: CGRect(x: 0, y: Int(32 * scale), width: image.width, height: Int(60 * scale))))
            try SnapshotSupport.write(bar, to: URL(fileURLWithPath: path))
            print("SHAREPLAY box (\(m.box.width), \(m.box.height)) centroid (\(m.centroid.width), \(m.centroid.height)) circle \(m.circle)")
        }
    }

    /// The red «Выйти» circle in the capsule: the 44-pt prominent glass circle, and its door-and-arrow's visual mass (the
    /// centroid) on the disc's centre — the owner saw the box-centred glyph sit left (19.12) — while its ink box is
    /// moved right by the table's 1.5 pt.
    @Test func leaveCircleInCapsule() throws {
        let scale: CGFloat = 4
        let capsule = TogetherCapsule(members: [], speaking: [], micOn: true, micDenied: false, offline: false, onSound: {}, onMic: {}, onReact: {}, onLeave: {})
        let image = try SnapshotSupport.render(capsule.padding(Tokens.Spacing.s3), width: 300, scale: scale)
        let w = image.width, h = image.height
        let px = SnapshotSupport.rgba(image)
        var minX = w, maxX = -1, minY = h, maxY = -1
        for y in 0..<h {
            for x in 0..<w {
                let i = (y * w + x) * 4
                if px[i] > 150 && px[i + 1] < 90 && px[i + 2] < 90 { minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y) }
            }
        }
        try #require(maxX >= 0, "no red circle")
        let circle = CGRect(x: CGFloat(minX) / scale, y: CGFloat(minY) / scale,
                            width: CGFloat(maxX - minX + 1) / scale, height: CGFloat(maxY - minY + 1) / scale)
        #expect(abs(circle.width - Tokens.Control.minHit) < 1, "the red circle is \(circle.width) pt")
        // the white ink inside the disc: the green channel above the disc's own (the red channel of the disc is 255 too)
        let floor = Int(px[((minY + maxY) / 2 * w + minX + 2) * 4 + 1])
        var gx0 = w, gx1 = -1, sum = 0.0, sx = 0.0, sy = 0.0
        for y in minY...maxY {
            for x in minX...maxX {
                let g = Int(px[(y * w + x) * 4 + 1])
                if g > 150 { gx0 = min(gx0, x); gx1 = max(gx1, x) }
                let weight = Double(max(0, g - floor - 10))
                sum += weight; sx += weight * (Double(x) + 0.5); sy += weight * (Double(y) + 0.5)
            }
        }
        try #require(gx1 >= 0 && sum > 0, "no glyph in the circle")
        let cx = sx / sum / scale - circle.midX, cy = sy / sum / scale - circle.midY
        #expect(abs(cx) <= 0.5 && abs(cy) <= 0.5, "the leave glyph's centroid is \(cx), \(cy) pt off the red circle's centre")
        let boxX = Double(gx0 + gx1 + 1) / 2 / scale - circle.midX
        #expect(boxX > 0.75, "the leave glyph's ink box should sit right of the centre (the table's +1.5 pt), it is at \(boxX)")
    }
}
