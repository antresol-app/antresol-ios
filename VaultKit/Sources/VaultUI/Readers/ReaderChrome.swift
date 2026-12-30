import SwiftUI
import VaultCore

/// The colours of the reader's shell over the page: the glass follows the
/// page's lightness (light glass on light themes, dark on «Тихая» and the
/// night page) and is tinted with the page itself, the labels its text.
struct ReaderPalette {
    var label: Color
    var label2: Color
    var accent: Color
    var track: Color
    var scheme: ColorScheme
    /// The page's colour on the glass (Books: the controls look cut from the page).
    var glassTint: Color

    init(_ theme: ReaderPrefs.Theme) {
        let tint = Color(hex: theme.background).opacity(Tokens.Reader.glassTintOpacity)
        switch theme {
        case .original, .bold:
            self.init(label: Tokens.Reader.lightLabel, label2: Tokens.Reader.lightLabel2, accent: Tokens.Reader.lightAccent, scheme: .light, tint: tint)
        case .paper, .calm, .focus:
            self.init(label: Tokens.Reader.sepiaLabel, label2: Tokens.Reader.sepiaLabel2, accent: Tokens.Reader.sepiaAccent, scheme: .light, tint: tint)
        case .quiet:
            self.init(label: Tokens.Reader.darkLabel, label2: Tokens.Reader.darkLabel2, accent: Tokens.Reader.darkAccent, scheme: .dark, tint: tint)
        case .night:
            self.init(label: Tokens.Reader.darkLabel, label2: Tokens.Reader.nightLabel2, accent: Tokens.Reader.darkAccent, scheme: .dark, tint: tint)
        }
    }

    private init(label: Color, label2: Color, accent: Color, scheme: ColorScheme, tint: Color) {
        self.label = label
        self.label2 = label2
        self.accent = accent
        self.track = label2.opacity(Tokens.Reader.trackOpacity)
        self.scheme = scheme
        self.glassTint = tint
    }
}

extension Color {
    /// `#rrggbb` (the reader themes).
    init(hex string: String) {
        let digits = string.hasPrefix("#") ? String(string.dropFirst()) : string
        self.init(hex: UInt32(digits, radix: 16) ?? 0)
    }
}

/// What the shell shows.
struct ReaderChromeState: Equatable {
    var title: String
    var chapter: String
    var fraction: Double?
    /// «Позиция не сохранена — нет связи».
    var note: String?
    var theme: ReaderPrefs.Theme
    var tocEnabled: Bool
    /// A PDF (no title or page number over the page while reading).
    var pdf = false
    /// False while the book loads: only «✕».
    var toolsEnabled = true
    /// The page on screen: a book's screen pages, a PDF's pages.
    var page: Int?
    var pages: Int?
    /// The pages left in the chapter (books).
    var chapterLeft: Int?
    var bookmarked = false
    var menuOpen = false

    /// «34 %» (ru-RU percent, the web's plain space).
    static func percentText(_ fraction: Double?) -> String {
        guard let fraction else { return "" }
        return L10n.percent(Int((min(1, max(0, fraction)) * 100).rounded()))
    }

    /// The page counter: «12 из 340», or «34 %» before the book has page numbers.
    var pageText: String {
        if let page, let pages, pages > 0 { return L10n.pageCount(page, pages) }
        return Self.percentText(fraction)
    }

    /// «Осталось 5 страниц в главе» (books), nil when unknown.
    var chapterLeftText: String? { chapterLeft.map(L10n.chapterPagesLeft) }
}

/// An item of the shell's menu.
struct ReaderMenuItem: Identifiable {
    var title: String
    /// A second line («Осталось 5 страниц в главе» under «Содержание»).
    var subtitle: String?
    var symbol: String
    var enabled = true
    var action: () -> Void

    init(title: String, subtitle: String? = nil, symbol: String, enabled: Bool = true, action: @escaping () -> Void) {
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.enabled = enabled
        self.action = action
    }

    var id: String { title }
}

struct ReaderChromeActions {
    var onClose: () -> Void = {}
    var onMenu: () -> Void = {}
    var onDismissMenu: () -> Void = {}
    /// VoiceOver's swipe up / down on the page counter: a page forward (+1) or back (−1).
    var onStep: (Int) -> Void = { _ in }
    /// «Следующий том ›» on a comic's last page (nil: none).
    var onNextVolume: (() -> Void)?
    /// The counter opened the progress scale: the hide timer starts over.
    var onScrubberOpen: () -> Void = {}
}

/// The reader's shell (Apple Books, iOS 26). While reading there is only the
/// page. A tap in the middle brings the controls: a round glass «✕» at the
/// top left with the title, small, beside it; the page counter («26 из 812»)
/// as quiet text at the bottom centre; one round glass button at the bottom
/// right whose menu opens as a glass panel above it. A tap on the counter
/// opens the progress scale (`progress`) in its place. The glass carries the
/// page's colour, no strokes or shadows of its own. A bookmarked page shows
/// a ribbon at the top right. The controls sit in the page's margins (the
/// bundle keeps the text inside the safe area and clear of them).
struct ReaderChrome<Progress: View>: View {
    var state: ReaderChromeState
    var visible: Bool
    var menu: [ReaderMenuItem]
    var actions: ReaderChromeActions
    /// The counter's text («26 из 812»; a comic's «12 / 180»).
    var counter: String
    /// Over a picture (PDF and comic pages) the title and the counter sit on
    /// small glass pills to stay readable; over a book's page they are bare text.
    var overPicture = false
    /// The progress scale with its own label, shown when the counter is tapped.
    @ViewBuilder var progress: () -> Progress
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.flatGlass) private var flatGlass
    @State private var scrubbing = false
    /// How far the ✕ starts to clear an iPad window's controls.
    @State private var windowControls: CGFloat = 0

    private var palette: ReaderPalette { ReaderPalette(state.theme) }
    /// The page's colour on the glass; a solid fallback (Reduce Transparency,
    /// snapshots) keeps its own fill, or the controls would vanish into the page.
    private var glassTint: Color? { reduceTransparency || flatGlass ? nil : palette.glassTint }
    static var buttonSize: CGFloat { Tokens.Control.minHit }

    var body: some View {
        ZStack {
            if state.menuOpen {
                // a tap outside the menu closes it (and does not turn the page)
                Color.clear
                    .contentShape(Rectangle())
                    .ignoresSafeArea()
                    .onTapGesture(perform: actions.onDismissMenu)
                    .accessibilityHidden(true)
            }
            VStack(spacing: 0) {
                top
                Spacer(minLength: 0)
                bottom
            }
            .padding(.horizontal, Tokens.Spacing.s4)
        }
        .foregroundStyle(palette.label)
        .tint(palette.accent)
        .environment(\.colorScheme, palette.scheme)
        .onChange(of: visible) { _, shown in if !shown { scrubbing = false } }
        .motion(.smooth(duration: Tokens.Duration.brisk), value: visible)
        .motion(.smooth(duration: Tokens.Duration.quick), value: scrubbing)
        .motion(.spring(duration: Tokens.Duration.standard, bounce: Tokens.Reader.menuBounce), value: state.menuOpen)
    }

    // MARK: top

    private var top: some View {
        ZStack {
            if visible && !state.title.isEmpty {
                title
                    .padding(.horizontal, Self.buttonSize + Tokens.Spacing.s3 + windowControls)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
            HStack(alignment: .top) {
                if visible {
                    IconButton(systemImage: "xmark", label: L10n.close, size: .compact, foreground: nil,
                               glassTint: glassTint, action: actions.onClose)
                        .transition(.opacity.combined(with: .scale(scale: Tokens.Reader.popScale)))
                }
                Spacer(minLength: 0)
                if state.bookmarked {
                    BookmarkRibbon(color: Tokens.Colors.red)
                        .accessibilityLabel(L10n.bookmarkOnPage)
                        .allowsHitTesting(false)
                }
            }
            .clearsWindowControls($windowControls)
        }
        .frame(height: Self.buttonSize)
        .padding(.top, Tokens.Spacing.s1)
    }

    @ViewBuilder private var title: some View {
        let text = Text(state.title)
            .font(Tokens.Typography.captionStrong)
            .lineLimit(1)
        if overPicture {
            text
                .padding(.horizontal, Tokens.Spacing.s3)
                .padding(.vertical, Tokens.Spacing.s1)
                .glass(in: Capsule(style: .continuous), tint: glassTint)
        } else {
            text.foregroundStyle(palette.label2)
        }
    }

    // MARK: bottom

    private var bottom: some View {
        VStack(alignment: .trailing, spacing: Tokens.Spacing.s3) {
            if state.menuOpen {
                ReaderMenuPanel(items: menu, palette: palette, tint: glassTint)
                    .transition(.scale(scale: 0.6, anchor: .bottomTrailing).combined(with: .opacity))
            }
            if visible, let next = actions.onNextVolume {
                ActionButton(L10n.nextVolumeTitle, role: .primary, size: .compact, action: next)
                    .frame(maxWidth: .infinity)
                    .transition(.opacity)
            }
            if let note = state.note, visible {
                Text(note)
                    .font(Tokens.Typography.chromeLabel)
                    .foregroundStyle(Tokens.Colors.red)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity)
                    .allowsHitTesting(false)
            }
            ZStack {
                if visible {
                    Group {
                        if scrubbing {
                            progress()
                                .frame(maxWidth: Tokens.Reader.scrubberWidth)
                                .modifier(ScrubberBackdrop(on: overPicture, tint: glassTint))
                                .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .bottom)))
                        } else if !counter.isEmpty {
                            counterButton
                                .transition(.opacity)
                        }
                    }
                    .padding(.horizontal, Self.buttonSize + Tokens.Spacing.s3)
                }
                HStack {
                    Spacer(minLength: 0)
                    if visible && state.toolsEnabled {
                        IconButton(systemImage: "list.bullet", label: L10n.readerMenu, size: .compact, selected: state.menuOpen,
                                   foreground: nil, glassTint: glassTint, action: actions.onMenu)
                            .transition(.opacity.combined(with: .scale(scale: Tokens.Reader.popScale)))
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: Self.buttonSize)
        }
        .padding(.bottom, Tokens.Spacing.s1)
    }

    /// «26 из 812»: quiet text (a pill over a picture); a tap opens the scale.
    private var counterButton: some View {
        Button {
            scrubbing = true
            actions.onScrubberOpen()
        } label: {
            Text(counter)
                .font(Tokens.Typography.chromeLabel)
                .monospacedDigit()
                .lineLimit(1)
                .foregroundStyle(overPicture ? palette.label : palette.label2)
                .padding(.horizontal, Tokens.Spacing.s3)
                .padding(.vertical, Tokens.Spacing.s1)
                .modifier(CounterPill(on: overPicture, tint: glassTint))
                .frame(minHeight: Tokens.Control.minHit)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!state.toolsEnabled)
        .accessibilityLabel(L10n.readingPosition)
        .accessibilityValue(counter)
        .accessibilityAdjustableAction { direction in
            actions.onStep(direction == .increment ? 1 : -1)
        }
    }
}

/// The counter's glass pill over a picture; nothing over a book's page.
private struct CounterPill: ViewModifier {
    var on: Bool
    var tint: Color?

    func body(content: Content) -> some View {
        if on {
            content.glass(in: Capsule(style: .continuous), tint: tint)
        } else {
            content
        }
    }
}

/// Over a picture the open scale gets a glass backdrop (a page of a comic
/// would swallow the line); over a book's page it is bare.
private struct ScrubberBackdrop: ViewModifier {
    var on: Bool
    var tint: Color?

    func body(content: Content) -> some View {
        if on {
            content
                .padding(.horizontal, Tokens.Spacing.s4)
                .padding(.vertical, Tokens.Spacing.s1)
                .glass(in: RoundedRectangle(cornerRadius: Tokens.Radius.sheet, style: .continuous), tint: tint)
        } else {
            content
        }
    }
}

/// The menu of the shell's button (Books: a glass panel over the button).
struct ReaderMenuPanel: View {
    var items: [ReaderMenuItem]
    var palette: ReaderPalette
    var tint: Color?

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                if i > 0 {
                    RowSeparator(color: palette.label2.opacity(Tokens.Reader.separatorOpacity)).padding(.leading, Tokens.Spacing.s4)
                }
                Button(action: item.action) {
                    HStack(spacing: Tokens.Spacing.s3) {
                        VStack(alignment: .leading, spacing: Tokens.Spacing.s0_5) {
                            Text(item.title)
                                .font(Tokens.Typography.body)
                                .lineLimit(1)
                            if let subtitle = item.subtitle {
                                Text(subtitle)
                                    .font(Tokens.Typography.caption)
                                    .foregroundStyle(palette.label2)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: Tokens.Spacing.s3)
                        Image(systemName: item.symbol)
                            .font(Tokens.Typography.body)
                            .frame(width: Tokens.Spacing.s6)
                    }
                    .padding(.horizontal, Tokens.Spacing.s4)
                    .padding(.vertical, Tokens.Spacing.s2)
                    .frame(minHeight: Tokens.Control.minHit + Tokens.Spacing.s1)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!item.enabled)
                .opacity(item.enabled ? 1 : Tokens.Opacity.disabled)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.vertical, Tokens.Spacing.s1)
        .frame(width: Tokens.Control.menuWidth + Tokens.Spacing.s5)
        .glass(in: RoundedRectangle(cornerRadius: Tokens.Radius.sheet + Tokens.Spacing.s1, style: .continuous), tint: tint)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.readerMenu)
    }
}

/// The red ribbon of a bookmarked page (top right, like Books).
struct BookmarkRibbon: View {
    var color: Color

    var body: some View {
        Image(systemName: "bookmark.fill")
            .font(Tokens.Typography.pageSubtitle)
            .foregroundStyle(color)
            .padding(.trailing, Tokens.Spacing.s1)
            .offset(y: -Tokens.Spacing.s1)
    }
}

extension View {
    /// The reading scales: a 44 pt strip to touch in a 24 pt row (it reaches
    /// over the label under the scale and the gap above it).
    func scaleTouchHeight() -> some View {
        frame(height: Tokens.Control.minHit)
            .padding(.vertical, -(Tokens.Control.minHit - Tokens.Spacing.s6) / 2)
    }
}

/// The thin progress scale of books and PDF, opened from the page counter:
/// the place as a line with «12 из 340» under it, no capsule. Dragging
/// shows the page it would go to; letting go jumps there.
struct ReaderScrubber: View {
    var fraction: Double
    var palette: ReaderPalette
    /// «12 из 340» for where the reader is.
    var current: String
    /// The label for a position being dragged to.
    var label: (Double) -> String
    var onScrub: (Double) -> Void
    /// VoiceOver's swipe up / down: a page forward (+1) or back (−1).
    var onStep: (Int) -> Void
    /// A finger went down on the scale (true) or let go (false).
    var onHold: (Bool) -> Void = { _ in }
    @State private var dragged: Double?

    private var shown: Double { min(1, max(0, dragged ?? fraction)) }

    var body: some View {
        VStack(spacing: Tokens.Spacing.s1) {
            GeometryReader { geo in
                let w = geo.size.width
                let knob: CGFloat = dragged == nil ? Tokens.Spacing.s3 : Tokens.Spacing.s4
                ZStack(alignment: .leading) {
                    Capsule().fill(palette.track).frame(height: Tokens.Spacing.s1)
                    Capsule().fill(palette.label).frame(width: max(Tokens.Spacing.s1, w * shown), height: Tokens.Spacing.s1)
                    Circle()
                        .fill(palette.label)
                        .frame(width: knob, height: knob)
                        .offset(x: w * shown - knob / 2)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .heldDrag(onChanged: { g in
                    guard w > 0 else { return }
                    if dragged == nil { onHold(true) }
                    dragged = min(max(g.location.x / w, 0), 1)
                }, onEnded: { _ in
                    if let f = dragged { onScrub(f) }
                    letGo()
                }, onCancel: letGo)
            }
            .scaleTouchHeight()
            Text(dragged.map(label) ?? current)
                .font(Tokens.Typography.chromeLabel)
                .monospacedDigit()
                .foregroundStyle(palette.label2)
                .lineLimit(1)
                .allowsHitTesting(false)
        }
        .accessibilityElement()
        .accessibilityLabel(L10n.readingPosition)
        .accessibilityValue(current)
        .accessibilityAdjustableAction { direction in
            onStep(direction == .increment ? 1 : -1)
        }
    }

    private func letGo() {
        dragged = nil
        onHold(false)
    }
}
