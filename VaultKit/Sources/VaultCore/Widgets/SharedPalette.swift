import Foundation

/// The design values the app and its widgets both draw with. The widget
/// extension cannot link VaultUI (its memory limit), so the numbers live here,
/// without any UI: VaultUI's `Tokens` and the widgets' `Look` make colours and
/// sizes from them.
public enum SharedPalette {
    /// Surfaces and labels, sRGB hex.
    public static let bgElevated: UInt32 = 0x1C1C1E
    public static let label: UInt32 = 0xF5F5F7
    /// The secondary label: its base colour (0…255) and opacity.
    public static let label2Base: (red: Double, green: Double, blue: Double) = (235, 235, 245)
    public static let label2Opacity = 0.62
    /// Whites over pictures, by opacity.
    public static let onMedia2Opacity = 0.7
    public static let mediaFillOpacity = 0.22
    public static let mediaFillSubtleOpacity = 0.12
    /// Corners of thumbnails.
    public static let thumbRadius: CGFloat = 8
    /// The 4-pt grid's smallest steps.
    public static let s0_5: CGFloat = 2
    public static let s1: CGFloat = 4
}
