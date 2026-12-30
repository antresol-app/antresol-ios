import SwiftUI

/// The one way the app draws glass: the system Liquid Glass (`glassEffect`)
/// for the control layer floating over content (buttons, chips, the mini
/// player, toasts, the player and reader chrome). Content surfaces (cards,
/// rows, panels in a sheet) take `.surface()` instead. Reduce Transparency and
/// component snapshots (`ImageRenderer` cannot draw glass) get a solid fill.
/// Always `Glass.regular`, the one the system's Clear / Tinted setting applies
/// to; a tint is only for colour (the reader's page colour).

extension EnvironmentValues {
    /// Draws glass as a flat fill (snapshots: ImageRenderer draws no Liquid Glass).
    @Entry var flatGlass = false
}

struct GlassModifier<S: Shape>: ViewModifier {
    var shape: S
    var interactive: Bool
    var tint: Color?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.flatGlass) private var flat
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        if reduceTransparency || flat {
            content
                .background(shape.fill(tint ?? (scheme == .dark ? Tokens.Colors.glassFallbackDark : Tokens.Colors.glassFallbackLight)))
                // Increase Contrast: a hairline edge keeps the control readable on any picture
                .overlay { if contrast == .increased { shape.stroke(Tokens.Colors.label2, lineWidth: Tokens.Stroke.regular) } }
        } else {
            content.glassEffect(glass, in: shape)
        }
    }

    private var glass: Glass {
        let g: Glass = tint.map { Glass.regular.tint($0) } ?? .regular
        return interactive ? g.interactive() : g
    }
}

/// A content surface: the solid elevated fill of a grouped list (cards,
/// settings groups, the storage summary). Not glass.
struct SurfaceModifier<S: InsettableShape>: ViewModifier {
    var shape: S

    func body(content: Content) -> some View {
        content.background(shape.fill(Tokens.Colors.bgElevated))
    }
}

extension View {
    /// Liquid Glass in any shape (a capsule for pills, a circle for icon buttons).
    public func glass<S: Shape>(in shape: S, interactive: Bool = false, tint: Color? = nil) -> some View {
        modifier(GlassModifier(shape: shape, interactive: interactive, tint: tint))
    }

    /// A solid content surface (card radius by default).
    func surface() -> some View {
        modifier(SurfaceModifier(shape: RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous)))
    }
}

/// Glass shapes that sit together (a row of buttons, the chrome's
/// controls) blend and morph as one: the system `GlassEffectContainer`.
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = Tokens.Spacing.s3
    @ViewBuilder var content: () -> Content

    var body: some View {
        GlassEffectContainer(spacing: spacing) { content() }
    }
}

/// Motion in one place: an animation that is dropped with Reduce Motion.
/// Views use `.motion(…, value:)` and `Motion.run`, never a bare
/// `.animation` / `withAnimation` (the design-system guard fails on those).
struct MotionModifier<V: Equatable>: ViewModifier {
    var animation: Animation?
    var value: V
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : animation, value: value)
    }
}

extension View {
    func motion<V: Equatable>(_ animation: Animation? = .default, value: V) -> some View {
        modifier(MotionModifier(animation: animation, value: value))
    }

    /// A round glass control of `size` (44 pt minimum hit), for the places a
    /// system glass button cannot go: the video transport's −10 / play / +10,
    /// drawn larger than any system control size (the TV app's), the AirPlay
    /// route picker, a UIKit view rather than a SwiftUI Button, and the
    /// toolbar's avatar (`avatarButtonStyle`). Every other icon button is
    /// `IconButton` / `.iconButtonStyle`.
    func glassCircle(_ size: CGFloat = Tokens.Control.minHit, tint: Color? = nil) -> some View {
        frame(width: max(size, Tokens.Control.minHit), height: max(size, Tokens.Control.minHit))
            .glass(in: Circle(), interactive: true, tint: tint)
            .contentShape(Circle())
    }
}

enum Motion {
    /// `withAnimation` unless Reduce Motion is on (pass the environment value).
    static func run(_ animation: Animation?, reduce: Bool, _ body: () -> Void) {
        if reduce { body() } else { withAnimation(animation, body) }
    }
}
