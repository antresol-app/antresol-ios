import SwiftUI

// The app's buttons: every capsule or circle control comes from here, as a
// system glass style (`.glass`, `.glassProminent`) that brings press, hover,
// focus, disabled and Reduce Transparency; the modifiers below only pick the
// style, shape, size and tint, so a row of buttons shares one height.
//
//   ActionButton   — «Смотреть», «Слушать», «Перемешать», «Читать», «Войти»…
//   IconButton     — the circle beside them («На это устройство», «Ещё»)
//   MediaCircleButton — the circle over the video picture (PiP, full screen), glyph optically centred
//   capsuleButtonStyle — a circle in a glass capsule's row (the together capsule): bare, lit or prominent
//   ChipButton     — «Все альбомы», genres, «Перемешать все»
//   ActionTile     — the item page's icon-over-label tile
//   ToolbarButton  — an icon in a system toolbar (the system draws its glass)
//   TextLink       — a quiet accent link under a form («Политика конфиденциальности»)
//   TextButton     — a word that acts in a row or a footer, no glass («Повторить», «Удалить»)
//   GlyphButton    — a bare glyph on a 44-pt target, no glass (the live strip's ★, a row's ✕)
//   ActionRow      — a row of the above, blended by GlassEffectContainer;
//                    a column at the accessibility text sizes

/// What an action button stands for.
enum ActionRole: Sendable {
    /// The page's main action: the white prominent capsule («Смотреть», «Слушать»), as in the TV app.
    case primary
    /// The main action of a form or a sheet: the accent capsule («Войти», «Сохранить»).
    case accent
    /// Everything else: a glass capsule.
    case secondary
    /// A secondary action on a glass card (the waiting card's «Начать без них»): a translucent white pill, which
    /// reads as a button where the glass style would be glass on glass.
    case quiet
}

/// How tall a button is.
enum ControlSize: Sendable {
    /// Page actions (the system large control, about 50 pt).
    case regular
    /// Sheets, rows and narrow places (the system regular control).
    case compact
    /// The hero's pill and «+» (the TV app's): the system regular glass around a
    /// label box that makes them 48 pt tall, the pill at least 160 pt wide, the
    /// text at the page-action size.
    case hero

    var font: Font { self == .compact ? Tokens.Typography.buttonSmall : Tokens.Typography.button }
    var system: SwiftUI.ControlSize { self == .regular ? .large : .regular }
    /// The least size of a label inside its glass (nil: the system's own).
    var labelHeight: CGFloat? { self == .hero ? Tokens.Control.heroLabelHeight : nil }
    var labelWidth: CGFloat? { self == .hero ? Tokens.Control.heroLabelWidth : nil }
    /// A circle button's glyph box.
    var glyphBox: CGFloat { self == .hero ? Tokens.Control.heroLabelHeight : Tokens.Control.iconGlyph }
}

extension View {
    /// A capsule text button: `.glassProminent` for the primary (white) and
    /// accent roles, `.glass` for the rest.
    func actionButtonStyle(_ role: ActionRole = .secondary, size: ControlSize = .regular) -> some View {
        modifier(ActionStyle(role: role, size: size))
    }

    /// A circle icon button on glass. `glassTint` colours the glass (the
    /// reader's page colour, so the button reads as part of the page).
    func iconButtonStyle(_ size: ControlSize = .regular, glassTint: Color? = nil) -> some View {
        font(Tokens.Typography.icon)
            // the circle has a fixed size: the glyph stops growing where it would
            // overflow it (the Large Content Viewer shows it bigger, IconButton)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            // monochrome, as Apple's glass circles are (a label's own colour wins)
            .foregroundStyle(Tokens.Colors.label)
            .modifier(SystemGlassButton(shape: .circle, size: size.system, glassTint: glassTint))
    }

    /// A circle button's glyph in a square box, so every circle in a row is
    /// the same size whatever the symbol's shape («…» is wide and flat, «+» square).
    func iconGlyph() -> some View {
        frame(width: Tokens.Control.iconGlyph, height: Tokens.Control.iconGlyph)
    }

    /// A `capsuleButtonStyle` circle's glyph: the label box that makes the system's regular glass circle 44 pt.
    func capsuleGlyph() -> some View {
        frame(width: Tokens.Control.capsuleGlyphBox, height: Tokens.Control.capsuleGlyphBox)
    }

    /// The glass capsule of a menu or small control by its tone: an action
    /// button's height on a page, a compact one on the full player
    /// («Скорость», «Таймер сна», bookmarks, the lyrics offset).
    func menuButtonStyle(_ tone: MenuTone) -> some View {
        font(tone == .page ? Tokens.Typography.button : Tokens.Typography.buttonSmall)
            .modifier(SystemGlassButton(shape: .capsule, size: tone == .page ? .large : .regular))
    }

    /// A short glass capsule («Все альбомы», a genre).
    func chipButtonStyle() -> some View {
        labelStyle(.titleAndIcon)
            .font(Tokens.Typography.buttonSmall)
            .lineLimit(1)
            .foregroundStyle(Tokens.Colors.label)
            .modifier(SystemGlassButton(shape: .capsule, size: .regular))
    }

    /// A control over the video picture (✕, «…», «Следующая серия», the skip
    /// pills): glass drawn at the full 44-pt target, as in the TV app, so it
    /// matches the player's speaker and AirPlay circles. The system's regular
    /// glass button draws about 36 pt there and its large one about 50.
    func mediaButtonStyle(_ shape: MediaButtonShape) -> some View {
        buttonStyle(MediaGlassButtonStyle(shape: shape))
    }

    /// A circle in a glass capsule's row of buttons over the picture (the together capsule): the system glass
    /// button, its glass `.identity` while it is off (a glyph on the capsule's own glass, no glass on glass), a
    /// white-tinted glass circle while it is on (`selected`: the sound while its card is open), or `.glassProminent`
    /// in `prominent`'s colour («Выйти»). The label is `capsuleGlyph()`, which makes the system's circle 44 pt.
    func capsuleButtonStyle(selected: Bool = false, prominent: Color? = nil) -> some View {
        font(Tokens.Typography.icon)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .foregroundStyle(Tokens.Colors.onMedia)
            .modifier(SystemGlassButton(shape: .circle, size: .regular, prominent: prominent,
                                        glassTint: selected ? Tokens.Colors.mediaTrack : nil,
                                        bare: prominent == nil && !selected))
    }

    /// The toolbar's avatar menu: glass in a true circle at the full 44-pt target. The
    /// bar's own shared glass pads an image into an oval, so its item hides that
    /// glass (MainView) and the avatar draws this one; not for controls over a picture.
    func avatarButtonStyle() -> some View {
        menuStyle(.button).buttonStyle(AvatarGlassButtonStyle())
    }

    /// The item page's rounded glass tile.
    func tileButtonStyle() -> some View {
        foregroundStyle(Tokens.Colors.label)
            .modifier(SystemGlassButton(shape: .card, size: .large))
    }
}

private struct ActionStyle: ViewModifier {
    var role: ActionRole
    var size: ControlSize
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        let text = content
            .labelStyle(.titleAndIcon)
            .font(size.font)
            // HIG Dynamic Type: a label that does not fit wraps, it is never cut
            .lineLimit(typeSize.isAccessibilitySize ? 4 : 2)
            .multilineTextAlignment(.center)
            .minimumScaleFactor(0.8)
        if role == .quiet {
            text
                .foregroundStyle(Tokens.Colors.onMedia)
                .buttonStyle(QuietPillStyle())
        } else {
            // one prominent action per view (HIG); white with a black label, as in the TV app
            text
                .foregroundStyle(role == .primary ? Tokens.Colors.labelInverse : role == .accent ? Tokens.Colors.onMedia : Tokens.Colors.label)
                .modifier(SystemGlassButton(shape: .capsule, size: size.system,
                                            prominent: role == .primary ? Tokens.Colors.label : role == .accent ? Tokens.Colors.accent : nil))
        }
    }
}

/// `ActionRole.quiet`: the label in a translucent white capsule; the hit area is the full 44 pt.
private struct QuietPillStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, Tokens.Spacing.s4)
            .padding(.vertical, Tokens.Spacing.s2)
            .background(Tokens.Colors.mediaFill, in: Capsule(style: .continuous))
            .opacity(!enabled ? Tokens.Opacity.disabled : configuration.isPressed ? Tokens.Opacity.pressed : 1)
            .frame(minHeight: Tokens.Control.minHit)
            .contentShape(Rectangle())
    }
}

/// The system glass button styles with the app's shape, size and tint.
/// `prominent` makes it `.glassProminent` in that colour; `glassTint` tints
/// plain `.glass`. Component snapshots (`flatGlass`: ImageRenderer draws no
/// glass and no platform buttons) get the same shape as a flat fill.
private struct SystemGlassButton: ViewModifier {
    enum Shape { case capsule, circle, card }
    var shape: Shape
    var size: SwiftUI.ControlSize
    var prominent: Color?
    var glassTint: Color?
    /// `Glass.identity`: the button's behaviour without a glass of its own (it sits on another glass).
    var bare = false
    @Environment(\.flatGlass) private var flat

    func body(content: Content) -> some View {
        if flat {
            content.buttonStyle(FlatSnapshotStyle(shape: shape, fill: bare ? .clear : prominent ?? glassTint ?? Tokens.Colors.glassFallbackDark,
                                                  height: size == .large ? Tokens.Control.height : Tokens.Control.minHit))
        } else {
            styled(content)
                // the system keeps no 44-pt hit area for a small glass button in
                // a custom layout: the drawn control may stay smaller, the target not
                .frame(minWidth: Tokens.Control.minHit, minHeight: Tokens.Control.minHit)
                .contentShape(Rectangle())
        }
    }

    @ViewBuilder private func styled(_ content: Content) -> some View {
        if let prominent {
            content.buttonStyle(.glassProminent).tint(prominent).buttonBorderShape(border).controlSize(size)
        } else if bare {
            content.buttonStyle(.glass(.identity)).buttonBorderShape(border).controlSize(size)
        } else {
            content.buttonStyle(.glass(glassTint.map { Glass.regular.tint($0) } ?? .regular)).buttonBorderShape(border).controlSize(size)
        }
    }

    private var border: ButtonBorderShape {
        switch shape {
        case .capsule: .capsule
        case .circle: .circle
        case .card: .roundedRectangle(radius: Tokens.Radius.card)
        }
    }
}

/// Snapshots only (see SystemGlassButton).
private struct FlatSnapshotStyle: ButtonStyle {
    var shape: SystemGlassButton.Shape
    var fill: Color
    var height: CGFloat
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let label = configuration.label.padding(.horizontal, shape == .circle ? 0 : Tokens.Spacing.s4)
            .frame(minWidth: shape == .circle ? height : nil, minHeight: height)
        // the system's glass dims a disabled button; so does this stand-in, or a snapshot would not show it
        Group {
            switch shape {
            case .capsule: label.background(fill, in: Capsule(style: .continuous))
            case .circle: label.background(fill, in: Circle())
            case .card: label.background(fill, in: RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous))
            }
        }
        .opacity(enabled ? 1 : Tokens.Opacity.disabled)
    }
}

/// A text button with an optional SF Symbol, busy state included.
struct ActionButton: View {
    var title: String
    var systemImage: String?
    var role: ActionRole = .secondary
    var size: ControlSize = .regular
    var fill = false
    var busy = false
    /// A small second line under the words (what «Смотреть» starts). "": no words, but the line's room is kept;
    /// nil: one line.
    var detail: String?
    /// A part of `detail` that may be long (a voice name): when the line does not fit, what follows it takes a
    /// line of its own and this part gives way in its middle; "": one line, cut at its end.
    var detailGives = ""
    /// While busy, the words stay (the second line says what is waited for) and the spinner takes the icon's place.
    var busyWords = false
    var action: () -> Void

    init(_ title: String, systemImage: String? = nil, role: ActionRole = .secondary, size: ControlSize = .regular,
         fill: Bool = false, busy: Bool = false, detail: String? = nil, detailGives: String = "",
         busyWords: Bool = false, action: @escaping () -> Void) {
        self.detail = detail
        self.detailGives = detailGives
        self.busyWords = busyWords
        self.title = title
        self.systemImage = systemImage
        self.role = role
        self.size = size
        self.fill = fill
        self.busy = busy
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            ZStack {
                Label { words } icon: {
                    if busy && busyWords {
                        ProgressView().controlSize(.small)
                    } else if let systemImage {
                        Image(systemName: systemImage)
                    }
                }
                .opacity(busy && !busyWords ? 0 : 1)
                if busy && !busyWords { ProgressView().controlSize(.small) }
            }
            .frame(minWidth: size.labelWidth, minHeight: size.labelHeight)
            // stretch to the offered width (a phone's full-width «Смотреть», equal halves in a row)
            .frame(maxWidth: fill ? .infinity : nil)
        }
        .actionButtonStyle(role, size: size)
        .disabled(busy)
        .accessibilityLabel(title)
        .accessibilityValue(detail ?? "")
    }

    @ViewBuilder private var words: some View {
        if let detail {
            ZStack(alignment: .leading) {
                // the room of two lines, so nothing moves when the second one comes
                lines(detail.isEmpty ? " " : detail).hidden()
                if detail.isEmpty { Text(title) } else { lines(detail) }
            }
        } else {
            Text(title)
        }
    }

    private func lines(_ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).lineLimit(1)
            second(detail)
                .font(Tokens.Typography.small)
                .opacity(Tokens.Opacity.buttonDetail)
                .lineLimit(1)
        }
    }

    @ViewBuilder private func second(_ detail: String) -> some View {
        if !detailGives.isEmpty, let at = detail.range(of: detailGives) {
            let rest = detail[at.upperBound...]
            let cut = rest.range(of: " · ")
            ViewThatFits(in: .horizontal) {
                Text(detail)
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        Text(detail[..<at.lowerBound])
                        Text(detailGives).truncationMode(.middle).layoutPriority(-1)
                        Text(rest[..<(cut?.lowerBound ?? rest.endIndex)])
                    }
                    if let cut { Text(rest[cut.upperBound...]).truncationMode(.tail) }
                }
            }
        } else {
            Text(detail).truncationMode(.tail)
        }
    }
}

/// A circle glass button with an SF Symbol and a VoiceOver label.
struct IconButton: View {
    var systemImage: String
    var label: String
    var size: ControlSize = .regular
    var selected = false
    /// Nil keeps the inherited foreground (the reader's palette).
    var foreground: Color? = Tokens.Colors.label
    var glassTint: Color?
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(size == .hero ? Tokens.Typography.heroIcon : nil)
                .opticallyCentered(systemImage)
                .frame(width: size.glyphBox, height: size.glyphBox)
                .foregroundStyle(selected ? AnyShapeStyle(.tint) : foreground.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.foreground))
        }
        .iconButtonStyle(size, glassTint: glassTint)
        .accessibilityLabel(label)
        .accessibilityShowsLargeContentViewer { Label(label, systemImage: systemImage) }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A glass circle over the video picture with an SF Symbol: the 44-pt
/// `mediaButtonStyle(.circle)` around the 22-pt glyph box, the glyph moved by
/// its measured optical offset (`OpticalCenter`) so a lopsided symbol (PiP,
/// the subtitles' bubble) sits in the circle as it does in the TV app's.
/// For a symbol with its own look (the AirPlay picker, a custom glyph) use
/// `mediaButtonStyle(.circle)` with that label.
struct MediaCircleButton: View {
    var systemImage: String
    var label: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .opticallyCentered(systemImage)
                .iconGlyph()
        }
        .mediaButtonStyle(.circle)
        .accessibilityLabel(label)
    }
}

/// «Все альбомы», a genre, «Перемешать все».
struct ChipButton: View {
    var title: String
    var systemImage: String?
    var busy = false
    var action: () -> Void

    init(_ title: String, systemImage: String? = nil, busy: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.busy = busy
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            ZStack {
                Label { Text(title) } icon: { if let systemImage { Image(systemName: systemImage) } }
                    .opacity(busy ? 0 : 1)
                if busy { ProgressView().controlSize(.small) }
            }
        }
        .chipButtonStyle()
        .disabled(busy)
    }
}

/// The content of a tile: icon over a label of at most two lines. It takes
/// the height its row gives it (ActionRow makes the tiles of a row as tall as
/// the tallest), so a label that wraps does not make its tile taller than the rest.
struct TileLabel<Icon: View>: View {
    var title: String
    @ViewBuilder var icon: () -> Icon

    var body: some View {
        VStack(spacing: Tokens.Spacing.s2) {
            icon()
                .font(Tokens.Typography.pageSubtitle.weight(.medium))
                .frame(height: Tokens.Spacing.s6)
            Text(title)
                .font(Tokens.Typography.captionStrong)
                // one word shrinks a little; on two lines it broke in the middle («Сохра-нить»)
                .lineLimit(title.contains(" ") ? 2 : 1)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(title.contains(" ") ? 0.85 : 0.7)
        }
        .frame(maxWidth: .infinity, minHeight: Tokens.Control.tileContentHeight, maxHeight: .infinity)
    }
}

struct ActionTile: View {
    var title: String
    var systemImage: String
    var disabled = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            TileLabel(title: title) { Image(systemName: systemImage) }
        }
        .tileButtonStyle()
        .disabled(disabled)
    }
}

/// A title page's one play button (Apple Podcasts, the TV app's series page):
/// a white capsule with the icon, how far it got and what is left.
struct PlayProgressButton: View {
    var title: String
    var systemImage: String
    /// 0...1; nil: not started, no bar.
    var fraction: Double?
    var accessibilityLabel: String
    /// Stretch across the offered width (a phone's series page, beside «+» and «…»).
    var fill = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            // where the bar leaves no room for the time (large text beside «+» and «…»), the bar goes
            ViewThatFits(in: .horizontal) {
                label(bar: fraction)
                label(bar: nil)
            }
            .frame(minWidth: Tokens.Control.playCapsule, maxWidth: fill ? .infinity : nil)
        }
        .actionButtonStyle(.primary)
        .accessibilityLabel(accessibilityLabel)
    }

    private func label(bar: Double?) -> some View {
        HStack(spacing: Tokens.Spacing.s3) {
            Image(systemName: systemImage)
            if let bar {
                ZStack(alignment: .leading) {
                    Capsule().fill(Tokens.Colors.labelInverse3)
                    Capsule().fill(Tokens.Colors.labelInverse)
                        .frame(width: Tokens.Control.miniTrack * min(max(bar, 0), 1))
                }
                .frame(width: Tokens.Control.miniTrack, height: Tokens.Spacing.s1 + Tokens.Spacing.s0_5)
            }
            Text(title).monospacedDigit().lineLimit(1)
        }
    }
}

/// An icon in a system toolbar: the system draws the glass and the size.
struct ToolbarButton: View {
    var systemImage: String
    var label: String
    var action: () -> Void

    var body: some View {
        Button(action: action) { Image(systemName: systemImage) }
            .accessibilityLabel(label)
            .barItem()
    }
}

/// A word that acts where a glass capsule would be too much: the caller's font
/// and colour, a 44-pt target.
struct TextButton: View {
    var title: String
    var font: Font
    var color: Color
    /// Where the word stands in a target wider than itself.
    var alignment: Alignment = .center
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .frame(minWidth: Tokens.Control.minHit, minHeight: Tokens.Control.minHit, alignment: alignment)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .font(font)
        .foregroundStyle(color)
    }
}

/// A bare glyph on a 44-pt target: no glass, for places that already have a
/// surface of their own.
struct GlyphButton: View {
    var systemImage: String
    var label: String
    var font: Font = Tokens.Typography.icon
    var color: Color = Tokens.Colors.label
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(font)
                .foregroundStyle(color)
                .frame(minWidth: Tokens.Control.minHit, minHeight: Tokens.Control.minHit)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// A quiet text link under a form or in a footer («Как установить сервер»,
/// «Политика конфиденциальности»): accent caption, a 44-pt hit target.
struct TextLink: View {
    var title: String
    var action: () -> Void

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Tokens.Typography.captionStrong)
                .foregroundStyle(Tokens.Colors.accent)
                .multilineTextAlignment(.center)
                .frame(minHeight: Tokens.Control.minHit)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isLink)
    }
}

/// A row of action buttons of one height, their glass blended as one group.
/// At the accessibility text sizes the buttons stack (HIG Dynamic Type:
/// side-by-side controls become a column rather than truncate).
struct ActionRow<Content: View>: View {
    var spacing: CGFloat = Tokens.Spacing.s3
    /// Buttons that fill the row (`fill: true`): a longer label takes more
    /// of it rather than break (FittingRowLayout); else an HStack.
    var fitsLabels = false
    @ViewBuilder var content: () -> Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(spacing: spacing)) : fitsLabels ? AnyLayout(FittingRowLayout(spacing: spacing)) : AnyLayout(HStackLayout(spacing: spacing))
        GlassGroup(spacing: spacing) {
            layout { content() }
                // side by side: the row is as tall as its tallest button (a tile whose label
                // wraps), and the tiles that can grow (TileLabel) fill it
                .fixedSize(horizontal: false, vertical: !stacked)
        }
    }
}

/// ActionRow's row: equal widths when every label fits its share; else
/// each button gets its one-line width plus an equal part of what is left,
/// so a longer label («Подробнее» beside «Смотреть» on an iPhone SE) stays
/// on one line instead of breaking («Подроб-/нее»). When even that does
/// not fit, equal widths again (the labels wrap, as HIG Dynamic Type asks).
/// Every button is as tall as the tallest.
struct FittingRowLayout: Layout {
    var spacing: CGFloat

    private func widths(_ width: CGFloat?, _ subviews: Subviews) -> [CGFloat] {
        let ideals = subviews.map { $0.sizeThatFits(.unspecified).width }
        let gaps = spacing * CGFloat(max(subviews.count - 1, 0))
        guard let width, !subviews.isEmpty else { return ideals }
        let share = (width - gaps) / CGFloat(subviews.count)
        let total = ideals.reduce(0, +)
        if ideals.allSatisfy({ $0 <= share }) || total + gaps > width {
            return Array(repeating: max(share, 0), count: subviews.count)
        }
        let extra = (width - gaps - total) / CGFloat(subviews.count)
        return ideals.map { $0 + extra }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = widths(proposal.width, subviews)
        let height = zip(subviews, w).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: proposal.height)).height }.max() ?? 0
        let gaps = spacing * CGFloat(max(subviews.count - 1, 0))
        return CGSize(width: proposal.width ?? (w.reduce(0, +) + gaps), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (view, w) in zip(subviews, widths(bounds.width, subviews)) {
            view.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: w, height: bounds.height))
            x += w + spacing
        }
    }
}

/// A card that shrinks a little under the finger and lifts under the
/// iPad pointer (the TV, Music and Books apps' lockups).
struct CardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .pressScale(configuration.isPressed)
            .contentShape(Rectangle())
            .pointerHover(.lift)
    }
}

/// The iPad pointer's effect on a control the system does not style (cards,
/// rows); the system glass buttons bring their own.
enum PointerHover { case lift, highlight }

/// The press feedback of the app's buttons (none with Reduce Motion).
struct PressScale: ViewModifier {
    var pressed: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .scaleEffect(pressed && !reduceMotion ? Tokens.Opacity.pressedScale : 1)
            .motion(.spring(duration: Tokens.Duration.brisk), value: pressed)
    }
}

extension View {
    func pressScale(_ pressed: Bool) -> some View { modifier(PressScale(pressed: pressed)) }

    @ViewBuilder func pointerHover(_ effect: PointerHover) -> some View {
        #if os(iOS)
        switch effect {
        case .lift: hoverEffect(.lift)
        case .highlight: hoverEffect(.highlight)
        }
        #else
        self
        #endif
    }

    /// An item in a system bar (toolbar icons, ✕, ‹, «Ещё»): the label colour,
    /// not the accent — on Liquid Glass over artwork Apple's bars are
    /// monochrome; only the prominent ✓ keeps the accent (HIG Toolbars).
    func barItem() -> some View { tint(.primary) }

    /// Apple's light tap under a control the finger presses (play / pause).
    /// VoiceOver activation has no haptic, as in the system players.
    func tapFeedback() -> some View { modifier(TapFeedback()) }
}

/// Counts the taps on a control and plays `.impact(weight: .light)` for each.
private struct TapFeedback: ViewModifier {
    @State private var taps = 0

    func body(content: Content) -> some View {
        content
            .simultaneousGesture(TapGesture().onEnded { taps += 1 })
            .sensoryFeedback(.impact(weight: .light), trigger: taps)
    }
}

private struct AvatarGlassButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.glassCircle()
    }
}

/// `transport`: the large play / pause circle in the middle of a picture.
enum MediaButtonShape { case circle, capsule, transport }

private struct MediaGlassButtonStyle: ButtonStyle {
    var shape: MediaButtonShape

    func makeBody(configuration: Configuration) -> some View {
        let label = configuration.label
            .labelStyle(.titleAndIcon)
            .lineLimit(1)
            .foregroundStyle(Tokens.Colors.onMedia)
        switch shape {
        case .circle:
            label
                .font(Tokens.Typography.icon)
                // the circle has a fixed size: the glyph stops where it would overflow
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .glassCircle()
        case .transport:
            label
                .font(Tokens.Typography.transportSymbol)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .glassCircle(Tokens.Control.transportButton)
        case .capsule:
            label
                .font(Tokens.Typography.button)
                .padding(.horizontal, Tokens.Spacing.s4)
                .frame(minWidth: Tokens.Control.minHit, minHeight: Tokens.Control.minHit)
                .glass(in: Capsule(style: .continuous), interactive: true)
                .contentShape(Capsule(style: .continuous))
        }
    }
}
