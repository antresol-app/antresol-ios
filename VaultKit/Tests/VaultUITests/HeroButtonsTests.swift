import CoreGraphics
import SwiftUI
import Testing
@testable import VaultUI

/// The hero's pill and «+» (the TV app's size: on an iPhone 48 pt tall, the pill 160 pt wide at
/// the least, the circle 48; the system glass adds its own padding around the label box
/// `Control.heroLabelHeight` × `heroLabelWidth`, which differs by platform, so this holds
/// the label box and that the pill hugs its label rather than filling the row).
@MainActor
@Suite struct HeroButtonsTests {
    private func size(_ view: some View) throws -> CGSize {
        let renderer = ImageRenderer(content: view.fixedSize().environment(\.locale, Locale(identifier: "ru")))
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        return CGSize(width: CGFloat(image.width) / 2, height: CGFloat(image.height) / 2)
    }

    @Test(arguments: ["Play", "Смотреть", "Продолжить"])
    func pillHasItsLabelBoxAndHugsIt(_ title: String) throws {
        let s = try size(ActionButton(title, systemImage: "play.fill", role: .primary, size: .hero) {})
        #expect(s.height >= Tokens.Control.heroLabelHeight, "the pill is \(s.height) pt tall")
        #expect(s.width >= Tokens.Control.heroLabelWidth, "«\(title)» is \(s.width) pt wide")
        #expect(s.width <= Tokens.Control.heroLabelWidth + 80, "«\(title)» is \(s.width) pt wide: it must not stretch")
    }

    @Test func plusIsASquareCircleOfTheLabelBox() throws {
        let s = try size(IconButton(systemImage: "plus", label: "x", size: .hero) {})
        #expect(s.width == s.height, "the circle is \(s.width) × \(s.height) pt")
        #expect(s.height >= Tokens.Control.heroLabelHeight)
        #expect(s.height <= Tokens.Control.heroLabelHeight + 20)
    }

    /// The regular and compact controls are not touched by the hero size.
    @Test func otherSizesKeepTheirOwnBoxes() {
        #expect(ControlSize.regular.labelHeight == Tokens.Control.iconGlyph && ControlSize.compact.labelWidth == nil)
        #expect(ControlSize.regular.glyphBox == Tokens.Control.iconGlyph)
        #expect(ControlSize.hero.glyphBox == Tokens.Control.heroLabelHeight)
    }
}
