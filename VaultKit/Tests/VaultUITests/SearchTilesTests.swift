import Foundation
import Testing
@testable import VaultUI

/// «Поиск»'s tiles carry a white bold title: every colour of every tile holds 3:1 against white (the web app's
/// tokens `--tile-*`; Android has the same six).
@MainActor @Suite struct SearchTilesTests {
    private func contrastWithWhite(_ rgb: UInt32) -> Double {
        let c = [16, 8, 0].map { shift -> Double in
            let v = Double((rgb >> UInt32(shift)) & 0xFF) / 255
            return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 1.05 / (0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2] + 0.05)
    }

    @Test func whiteTitlesAreReadableOnEveryTile() {
        for tile in SearchTile.all {
            #expect(contrastWithWhite(tile.colors.from) >= 3, "\(tile.id) from")
            #expect(contrastWithWhite(tile.colors.to) >= 3, "\(tile.id) to")
        }
    }

    @Test func theSixTilesAreTheWebsAndDiffer() {
        let expected: [String: (UInt32, UInt32)] = [
            "movies": (0xFF375F, 0xFF453A), "series": (0x5E5CE6, 0xBF5AF2), "music": (0xBF5AF2, 0xFF375F),
            "books": (0x0A84FF, 0x5E5CE6), "audiobooks": (0x3A1C8C, 0x9B2FC9), "comics": (0x8E8E93, 0x48484A),
        ]
        #expect(SearchTile.all.count == 6)
        for tile in SearchTile.all {
            #expect(expected[tile.id].map { Tokens.Gradients.Pair(from: $0.0, to: $0.1) } == tile.colors, "\(tile.id)")
        }
        #expect(Set(SearchTile.all.map { "\($0.colors.from) \($0.colors.to)" }).count == 6)
    }

    /// A genre without artwork takes one of the same colours, never a green or a yellow one.
    @Test func aGenreTileWithoutArtworkIsReadableToo() {
        for name in ["Drama", "Comedy", "Documentary", "Thriller", "Fantasy", "Horror", "Family", "Crime", "Драма", "Комедия", "Боевик", "Мультфильм"] {
            let pair = Tokens.Gradients.category(name)
            #expect(contrastWithWhite(pair.from) >= 3 && contrastWithWhite(pair.to) >= 3, "\(name)")
            #expect(Tokens.Gradients.category(name) == pair)
        }
    }
}
