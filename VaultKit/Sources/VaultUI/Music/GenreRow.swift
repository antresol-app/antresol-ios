import SwiftUI
import VaultCore

/// «Жанры» on the music home (web GenreRow.tsx): one scrolling row of
/// capsules, one per genre (no cap); a tap shuffles that genre. Nothing at
/// all when the library has no genres.
struct GenreRow: View {
    var genres: [GenreDTO]
    var onShuffle: (String) -> Void

    struct Tile: Equatable {
        var name: String
        /// VoiceOver: «Перемешать «<жанр>»» (web `aria-label`).
        var label: String
    }

    static func tiles(_ genres: [GenreDTO]) -> [Tile] {
        genres.map { Tile(name: $0.name, label: L10n.shuffle + " " + L10n.quoted($0.name)) }
    }

    var body: some View {
        let tiles = Self.tiles(genres)
        if !tiles.isEmpty {
            VStack(alignment: .leading, spacing: Tokens.Spacing.s3) {
                SectionHeader(L10n.genres)
                    .padding(.horizontal, Tokens.Spacing.gutter)
                ScrollView(.horizontal, showsIndicators: false) {
                    GenreChips(tiles: tiles, onShuffle: onShuffle)
                }
                .scrollClipDisabled()
            }
        }
    }
}

/// The capsules of «Жанры» side by side (the leaf composite for snapshots).
struct GenreChips: View {
    var tiles: [GenreRow.Tile]
    var onShuffle: (String) -> Void

    var body: some View {
        HStack(spacing: Tokens.Spacing.s2) {
            ForEach(tiles, id: \.name) { tile in
                ChipButton(tile.name) { onShuffle(tile.name) }
                    .accessibilityLabel(tile.label)
            }
        }
        .padding(.horizontal, Tokens.Spacing.gutter)
    }
}
