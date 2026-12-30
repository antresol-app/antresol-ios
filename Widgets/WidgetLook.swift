import SwiftUI
import VaultCore

/// The widgets' token file: the app's colours and sizes (VaultCore
/// `SharedPalette`, the same values VaultUI's `Tokens` are made of) and the few
/// that only a widget has. Views take every colour, size and font from here.
enum Look {
    static let background = color(SharedPalette.bgElevated)
    static let label = color(SharedPalette.label)
    static let label2 = Color(.sRGB, red: SharedPalette.label2Base.red / 255, green: SharedPalette.label2Base.green / 255,
                              blue: SharedPalette.label2Base.blue / 255, opacity: SharedPalette.label2Opacity)
    /// White over a picture, and its quieter second line.
    static let onMedia = Color.white
    static let onMedia2 = Color.white.opacity(SharedPalette.onMedia2Opacity)
    /// The plate where a picture goes.
    static let fill = Color.white.opacity(SharedPalette.mediaFillSubtleOpacity)
    /// The unfilled part of a progress bar (the app's `ProgressBar`).
    static let track = Color.white.opacity(SharedPalette.mediaFillOpacity)
    /// Under the words at the bottom of a picture.
    static let scrim = [Color.black.opacity(0), Color.black.opacity(0.85)]

    static let radius = SharedPalette.thumbRadius
    /// Between tiles and rows.
    static let gap: CGFloat = 10
    /// Round a widget's content.
    static let margin: CGFloat = 14
    static let bar = SharedPalette.s1
    /// A picture and its name; a placeholder's words and the picture's edge.
    static let captionGap = SharedPalette.s1
    /// A row's lines.
    static let lineGap = SharedPalette.s0_5
    /// The lines over a poster.
    static let posterLineGap: CGFloat = 3
    /// The lines on the lock screen.
    static let lockLineGap: CGFloat = 1
    /// A progress bar on a tile, and the lines of an empty widget.
    static let inset: CGFloat = 6

    // Fonts, named as the roles of VaultUI's `Tokens.Typography`.
    static let cardTitle = Font.subheadline.weight(.semibold)
    static let rowSubtitle = Font.footnote
    static let header = Font.footnote.weight(.semibold)
    static let small = Font.caption
    static let badge = Font.caption2.weight(.semibold)
    static let tiny = Font.caption2
    static let lockTitle = Font.headline
    static let symbol = Font.title2

    private static func color(_ hex: UInt32) -> Color {
        Color(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
              blue: Double(hex & 0xFF) / 255, opacity: 1)
    }
}
