import SwiftUI
import VaultCore

/// «Темы и настройки» (Apple Books): «A−» | «A+», the six theme cards
/// («Aa» in the theme's colours and type, its name under it) and
/// «Настроить». A leaf composite (no Form or List), so it renders in
/// snapshots; `ReaderSettingsSheet` presents it.
struct ReaderThemesPanel: View {
    var prefs: ReaderPrefs
    /// The system appearance: «Оригинал» and «Жирная» draw dark in it.
    var dark: Bool
    var onChange: (ReaderPrefs) -> Void
    var onCustomize: () -> Void
    var onClose: () -> Void
    /// Its own title and «x» (the Mac popover); the iOS sheet has the system bar.
    var showsHeader = true

    /// «120 %».
    static func sizeText(_ scale: Double) -> String { L10n.percent(Int((scale * 100).rounded())) }

    private let columns = Array(repeating: GridItem(.flexible(), spacing: Tokens.Spacing.s3), count: 3)

    var body: some View {
        VStack(spacing: Tokens.Spacing.s4) {
            if showsHeader { header }
            sizeRow
            LazyVGrid(columns: columns, spacing: Tokens.Spacing.s3) {
                ForEach(ReaderPrefs.Theme.cards, id: \.self) { theme in
                    card(theme)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L10n.themeHeading)
            ActionButton(L10n.customize, systemImage: "gearshape", size: .compact, fill: true, action: onCustomize)
        }
        .padding(.horizontal, Tokens.Spacing.s5)
        .padding(.vertical, Tokens.Spacing.s4)
        .foregroundStyle(Tokens.Colors.label)
        // fixed-size cards: the labels would truncate beyond this
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var header: some View {
        ZStack {
            Text(L10n.themesAndSettings)
                .font(Tokens.Typography.subsection)
                .accessibilityAddTraits(.isHeader)
            HStack {
                Spacer()
                IconButton(systemImage: "xmark", label: L10n.close, size: .compact, action: onClose)
            }
        }
    }

    /// «A−» | «A+» in one capsule, like Books.
    private var sizeRow: some View {
        HStack(spacing: 0) {
            sizeButton("A\u{2212}", font: Tokens.Typography.textSizeSmaller, label: L10n.smallerText, enabled: prefs.canShrink) {
                onChange(prefs.scaled(by: -1))
            }
            Rectangle().fill(Tokens.Colors.separator).frame(width: Tokens.Stroke.regular, height: Tokens.Control.dividerHeight)
            sizeButton("A+", font: Tokens.Typography.textSizeLarger, label: L10n.largerText, enabled: prefs.canGrow) {
                onChange(prefs.scaled(by: 1))
            }
        }
        .background(Tokens.Colors.fill3, in: Capsule(style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.textSize)
        .accessibilityValue(Self.sizeText(prefs.fontScale))
    }

    private func sizeButton(_ text: String, font: Font, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: text)
                .font(font)
                .frame(maxWidth: .infinity, minHeight: Tokens.Control.minHit)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : Tokens.Opacity.disabled)
        .accessibilityLabel(label)
    }

    private func card(_ theme: ReaderPrefs.Theme) -> some View {
        let selected = prefs.theme == theme
        let shown = theme.rendered(dark: dark)
        let shape = RoundedRectangle(cornerRadius: Tokens.Radius.swatch, style: .continuous)
        return Button { set { $0.theme = theme } } label: {
            VStack(spacing: Tokens.Spacing.s0_5) {
                Text(L10n.aa)
                    .font(Self.cardFont(theme))
                Text(L10n.themeLabel(theme))
                    .font(Tokens.Typography.badge)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(Color(hex: shown.foreground))
            .frame(maxWidth: .infinity, minHeight: Tokens.Control.swatchHeight)
            .background(Color(hex: shown.background), in: shape)
            .overlay(shape.strokeBorder(selected ? Tokens.Colors.accent : Tokens.Colors.hairline, lineWidth: selected ? Tokens.Stroke.selection : Tokens.Stroke.regular))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.themeLabel(theme))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// The card's «Aa» in the theme's type (bold heavier, «Фокус» serif).
    static func cardFont(_ theme: ReaderPrefs.Theme) -> Font {
        switch theme {
        case .bold: Tokens.Typography.themeAa(.heavy)
        case .focus: Tokens.Typography.themeAaSerif
        case .quiet: Tokens.Typography.themeAa(.regular)
        default: Tokens.Typography.themeAa(.semibold)
        }
    }

    private func set(_ change: (inout ReaderPrefs) -> Void) {
        var p = prefs
        change(&p)
        onChange(p)
    }
}

/// «Настроить»: «Шрифт», «Поля», «Межстрочный интервал», on wide screens
/// «Колонки», and the «Жирный текст» and «Выравнивание по ширине» switches.
/// Applies at once. A leaf composite like the themes panel.
struct ReaderCustomizePanel: View {
    var prefs: ReaderPrefs
    var showColumns: Bool
    /// A phone-width column (set ragged unless justified explicitly).
    var compact: Bool
    var onChange: (ReaderPrefs) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s3) {
            heading(L10n.fontHeading)
            InsetGroup {
                ForEach(Array(ReaderPrefs.Font.allCases.enumerated()), id: \.element) { i, font in
                    if i > 0 { divider }
                    MenuRow(title: L10n.fontLabel(font), checked: prefs.font == font, titleFont: fontPreview(font)) { set { $0.font = font } }
                }
            }
            heading(L10n.marginsHeading)
            SegmentedControl(L10n.marginsHeading, options: ReaderPrefs.Margin.allCases, selected: prefs.margin, title: L10n.marginLabel) { m in set { $0.margin = m } }
            heading(L10n.lineSpacingHeading)
            SegmentedControl(L10n.lineSpacingHeading, options: ReaderPrefs.LineSpacing.allCases, selected: prefs.lineSpacing, title: L10n.lineSpacingLabel) { l in set { $0.lineSpacing = l } }
            if showColumns {
                heading(L10n.columnsHeading)
                SegmentedControl(L10n.columnsHeading, options: ReaderPrefs.Columns.allCases, selected: prefs.columns, title: L10n.columnsLabel) { c in set { $0.columns = c } }
            }
            InsetGroup {
                toggle(L10n.boldText, isOn: prefs.bold || prefs.theme == .bold) { v in set { $0.bold = v } }
                    .disabled(prefs.theme == .bold)
                divider
                toggle(L10n.justifyText, isOn: prefs.justify ?? !compact) { v in set { $0.justify = v } }
            }
            .padding(.top, Tokens.Spacing.s2)
        }
        .padding(.horizontal, Tokens.Spacing.s5)
        .padding(.vertical, Tokens.Spacing.s4)
        .foregroundStyle(Tokens.Colors.label)
    }

    private func set(_ change: (inout ReaderPrefs) -> Void) {
        var p = prefs
        change(&p)
        onChange(p)
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(Tokens.Typography.captionStrong)
            .foregroundStyle(Tokens.Colors.label2)
            .padding(.top, Tokens.Spacing.s1)
            .accessibilityAddTraits(.isHeader)
    }

    private var divider: some View {
        RowSeparator().padding(.leading, Tokens.Spacing.s4)
    }

    private func fontPreview(_ font: ReaderPrefs.Font) -> Font {
        switch font {
        case .system: .body
        case .georgia: .custom("Georgia", size: Tokens.Typography.bodySize, relativeTo: .body)
        case .iowan: .custom("Iowan Old Style", size: Tokens.Typography.bodySize, relativeTo: .body)
        }
    }

    private func toggle(_ title: String, isOn: Bool, set: @escaping (Bool) -> Void) -> some View {
        Toggle(title, isOn: Binding(get: { isOn }, set: { set($0) }))
            .padding(.horizontal, Tokens.Spacing.s4)
            .frame(minHeight: Tokens.Control.minHit)
            .tint(Tokens.Colors.green)
    }
}

/// «Темы и настройки» in a sheet (medium detent); «Настроить» pushes the
/// customize page.
struct ReaderSettingsSheet: View {
    @Bindable var reader: ReaderModel
    /// A phone-width screen: no «Колонки», ragged text by default.
    var compact: Bool
    /// The themes panel's height, for the sheet's detent.
    var onHeight: (CGFloat) -> Void = { _ in }
    @State private var path: [Page] = []

    enum Page: Hashable { case customize }

    #if os(iOS)
    static let showsPanelHeader = false
    /// The grabber and the inline bar above the panel.
    static let barHeight = Tokens.Control.readerSettingsBar
    #else
    static let showsPanelHeader = true
    static let barHeight = Tokens.Control.readerSettingsBarInline
    #endif

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                ReaderThemesPanel(prefs: reader.prefs, dark: reader.systemDark, onChange: { reader.prefs = $0 },
                                  onCustomize: { path.append(.customize) }, onClose: { reader.sheet = nil },
                                  showsHeader: Self.showsPanelHeader)
                    // and the system bar's and grabber's room above it
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onHeight(ceil($0) + Self.barHeight) }
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(Tokens.Colors.bgElevated)
            #if os(iOS)
            .navigationTitle(L10n.themesAndSettings)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetCloseButton { reader.sheet = nil }
                }
            }
            #endif
            .navigationDestination(for: Page.self) { _ in
                ScrollView {
                    ReaderCustomizePanel(prefs: reader.prefs, showColumns: !compact, compact: compact) { reader.prefs = $0 }
                }
                .scrollBounceBehavior(.basedOnSize)
                .background(Tokens.Colors.bgElevated)
                .navigationTitle(L10n.customize)
                .inlineTitle()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.themesAndSettings)
    }
}
