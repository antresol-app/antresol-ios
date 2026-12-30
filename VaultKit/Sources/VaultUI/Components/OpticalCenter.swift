import SwiftUI

/// Optical centring of an SF Symbol in a round button. SwiftUI centres a
/// symbol's layout box; a lopsided glyph then looks off-centre in its
/// circle (the bubble's tail pulls it up, PiP's big window down and right).
/// Each offset moves the glyph's visual mass — its alpha-weighted centroid,
/// measured on the symbol rendered at the size the button uses (Font.title3
/// 20 pt for the player's glyphs, Font.headline 17 pt semibold for
/// IconButton) — onto the circle's centre, rounded to half a point.
/// Symbols whose centroid is within half a point of the box centre (✕, +,
/// «…», the clapper, the list, ↓○) need none and are left out.
///
/// The «Смотреть вместе» capsule's microphone (centroid +0.75 pt, the stand pulls it
/// down) and crossed microphone (+0.8) are left out like PiP, by their ink boxes, centred
/// in the box to a quarter of a point. The door with its arrow («Выйти») is not: its
/// centroid is 1.77 pt LEFT of the box centre at 20 pt regular (the heavy door outweighs
/// the thin arrow), and on the red disc the owner saw it visibly off-centre (19.12), so
/// it moves 1.5 pt right. `OpticalCenterTests` holds both.
///
/// PiP (`pip.enter`, `pip.exit`) is left out on purpose although its centroid is
/// +0.8 / +0.7 pt off at 17 pt semibold (the filled window sits bottom-right): the TV
/// app centres PiP's bounding box (on the owner's iPhone screenshot its ink box is
/// centred in the pill to a third of a point), and moving the centroid onto the
/// circle's centre (−1.5, −1.5, measured at 20 pt regular, applied at 17 pt
/// semibold) left the live player's PiP circle visibly up and to the left
///. `MediaCircleButtonTests` holds the ink boxes of the circles' glyphs.
enum OpticalCenter {
    /// Measured 2026-11-23 (macOS 27 SF Symbols, 3× raster): centroid − box centre,
    /// x right and y down, negated.
    static let offsets: [String: CGSize] = [
        // centroid (−0.45, −1.02) at 20 pt: the round body sits above the tail
        "captions.bubble": CGSize(width: 0.5, height: 1),
        // the filled one (−0.40, −1.86) keeps the outline's offset: the glyph must not jump when subtitles turn on
        "captions.bubble.fill": CGSize(width: 0.5, height: 1),
        // centroid (−1.77, ≈0) at 20 pt regular: the door is heavier than its arrow
        "rectangle.portrait.and.arrow.right": CGSize(width: 1.5, height: 0),
        // AirPlay in the capsule (`PlayerRouteCapsule`), on the owner's screen: PiP stays in its
        // box there, and AirPlay comes down and out to the same margins
        "route.capsule": CGSize(width: 1, height: 1),
        // centroid (0, +0.72) at 17 pt semibold: the short stroke is low
        "checkmark": CGSize(width: 0, height: -0.5),
        // centroid (−1.03, −0.12) at 17 pt semibold: the box has room on the right of «‹»
        "chevron.backward": CGSize(width: 1, height: 0),
        // centroid (0.02, +1.20) at 17 pt semibold, and the full-contrast figure's box +1.31: the two
        // half-strength arcs stand above the person, so the figure sits low in the symbol's box
        // (the owner's screenshot: «Смотреть вместе» in the player's top bar)
        "shareplay": CGSize(width: 0, height: -1),
    ]

    static func offset(_ symbol: String) -> CGSize { offsets[symbol] ?? .zero }
}

extension View {
    /// Moves a symbol's glyph by its measured optical offset (`OpticalCenter`).
    func opticallyCentered(_ symbol: String) -> some View {
        offset(OpticalCenter.offset(symbol))
    }
}
