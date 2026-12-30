import SwiftUI

/// The subtitle lines over the picture (drawn by the app: an HLS stream
/// starts mid-file, so the cue times need the session offset).
///
/// Where they sit, as in the TV app: in portrait just under the picture's
/// frame (it is letterboxed in the middle of a tall screen); in landscape
/// at the bottom of the frame, inside the safe area. While the controls
/// show, the lines stay clear of the bottom panel.
struct SubtitleOverlay: View {
    var lines: [String]
    /// The chrome is up: the lines keep clear of its bottom panel.
    var lifted: Bool
    /// The viewer's caption appearance (re-read when it changes in Settings).
    var style: CaptionStyle = .standard
    /// The picture's size; zero before the item knows it (the lines then
    /// sit at the bottom of the screen).
    var videoSize: CGSize = .zero
    /// Clear of the chrome's bottom panel: the title and the timeline, and
    /// the «Следующая серия» pill under them when there is one.
    var liftedInset: CGFloat = Self.liftedInset(pills: false)

    /// Before the panel is measured: about its height at the default text size.
    static func liftedInset(pills: Bool) -> CGFloat {
        pills ? Tokens.Control.subtitleLiftPills : Tokens.Control.subtitleLift
    }

    /// Clear of a bottom panel `panel` points tall (0: not measured yet).
    static func liftedInset(panel: CGFloat, pills: Bool) -> CGFloat {
        panel > 0 ? panel + gap : liftedInset(pills: pills)
    }
    /// The gap between the frame's edge and the lines.
    static var gap: CGFloat { Tokens.Spacing.s3 }

    private var font: Font {
        if let name = style.fontName { return .custom(name, size: Tokens.Typography.subheadlineSize, relativeTo: .subheadline) }
        return Tokens.Typography.cardTitle
    }

    /// The caption size setting (a fraction of the normal size) as a type size step.
    private var typeSize: DynamicTypeSize {
        switch style.scale {
        case ..<0.85: .small
        case ..<1.1: .large
        case ..<1.35: .xLarge
        case ..<1.75: .xxxLarge
        case ..<2.25: .accessibility2
        default: .accessibility3
        }
    }

    /// Where the lines go in a view of `size` inside safe-area `insets`
    /// (the picture fills the whole screen, aspect fit). `top` places the
    /// lines' top edge; otherwise `bottom` is the space under them.
    struct Placement: Equatable {
        var top: CGFloat?
        var bottom: CGFloat
    }

    static func placement(size: CGSize, insets: EdgeInsets, video: CGSize, lifted: Bool, liftedInset: CGFloat = liftedInset(pills: false)) -> Placement {
        let resting = lifted ? liftedInset : Tokens.Spacing.s10
        guard video.width > 0, video.height > 0, size.width > 0, size.height > 0 else { return Placement(top: nil, bottom: resting) }
        let screen = CGSize(width: size.width + insets.leading + insets.trailing, height: size.height + insets.top + insets.bottom)
        let scale = min(screen.width / video.width, screen.height / video.height)
        let frameBottom = (screen.height + video.height * scale) / 2 - insets.top // in the view's space
        if screen.height > screen.width {
            // portrait: under the frame, unless the controls' panel is there
            let room = size.height - (lifted ? liftedInset : Tokens.Spacing.s10)
            let top = frameBottom + gap
            if top + Tokens.Spacing.s16 <= room { return Placement(top: top, bottom: 0) }
            return Placement(top: nil, bottom: resting)
        }
        // landscape: at the frame's bottom, inside it and the safe area
        let underFrame = max(size.height - frameBottom, 0) + Tokens.Spacing.s6
        return Placement(top: nil, bottom: max(underFrame, lifted ? liftedInset : Tokens.Spacing.s6))
    }

    var body: some View {
        GeometryReader { geo in
            let place = Self.placement(size: geo.size, insets: geo.safeAreaInsets, video: videoSize, lifted: lifted, liftedInset: liftedInset)
            VStack(spacing: 0) {
                if let top = place.top {
                    Color.clear.frame(height: top)
                    text
                    Spacer(minLength: 0)
                } else {
                    Spacer(minLength: 0)
                    text
                    Color.clear.frame(height: place.bottom)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var text: some View {
        VStack(spacing: Tokens.Spacing.s1) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(font)
                    .dynamicTypeSize(typeSize)
                    .foregroundStyle(style.foreground)
                    // light text with a soft shadow, as the TV app draws it
                    // (a caption box from the settings still applies)
                    .shadow(color: Tokens.Colors.shadow, radius: Tokens.Shadow.textRadius, y: Tokens.Shadow.textY)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, Tokens.Spacing.s2)
                    .padding(.vertical, Tokens.Spacing.s0_5)
                    .background(style.background, in: RoundedRectangle(cornerRadius: Tokens.Radius.badge, style: .continuous))
            }
        }
        // the caption window wraps the lines only, never the picture above them
        .background(style.window.opacity(lines.isEmpty ? 0 : 1), in: RoundedRectangle(cornerRadius: Tokens.Radius.badge, style: .continuous))
        .padding(.horizontal, Tokens.Spacing.s6)
        .frame(maxWidth: .infinity)
    }
}
