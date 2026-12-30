import MediaAccessibility
import SwiftUI

/// The viewer's caption look (Settings → Accessibility → Subtitles & Captioning),
/// read from MACaptionAppearance. Plain values, so a test can build one.
struct CaptionStyle: Equatable {
    var foreground: Color = Tokens.Colors.onMedia
    var background: Color = Tokens.Colors.scrim
    /// The box behind all lines (the "window"); clear by default.
    var window: Color = .clear
    /// Multiplies the base size (100 % = 1).
    var scale: CGFloat = 1
    var fontName: String?
    var shadow = false

    static let standard = CaptionStyle()

    /// The user's settings; the defaults when none were changed.
    static func current() -> CaptionStyle {
        let d = MACaptionAppearanceDomain.user
        var b: MACaptionAppearanceBehavior = .useValue
        func color(_ c: CGColor) -> Color { Color(cgColor: c) }
        var s = CaptionStyle()
        let fg = MACaptionAppearanceCopyForegroundColor(d, &b).takeRetainedValue()
        let fgOpacity = MACaptionAppearanceGetForegroundOpacity(d, &b)
        s.foreground = color(fg).opacity(Double(fgOpacity))
        let bg = MACaptionAppearanceCopyBackgroundColor(d, &b).takeRetainedValue()
        s.background = color(bg).opacity(Double(MACaptionAppearanceGetBackgroundOpacity(d, &b)))
        let win = MACaptionAppearanceCopyWindowColor(d, &b).takeRetainedValue()
        s.window = color(win).opacity(Double(MACaptionAppearanceGetWindowOpacity(d, &b)))
        s.scale = max(0.5, min(3, MACaptionAppearanceGetRelativeCharacterSize(d, &b)))
        s.fontName = MACaptionAppearanceCopyFontDescriptorForStyle(d, &b, .default).takeRetainedValue().postscriptName(for: ())
        let edge = MACaptionAppearanceGetTextEdgeStyle(d, &b)
        s.shadow = edge != .none && edge != .undefined
        return s
    }
}

private extension CTFontDescriptor {
    func postscriptName(for _: Void) -> String? {
        CTFontDescriptorCopyAttribute(self, kCTFontNameAttribute) as? String
    }
}
