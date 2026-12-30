import SwiftUI

/// A section's title («Популярные песни», «Главы», a shelf), optionally
/// with a muted count beside it («Сезон 1  2 серии»).
struct SectionHeader: View {
    var title: String
    var detail: String?
    var style: Style = .section

    enum Style { case section, subsection }

    init(_ title: String, detail: String? = nil, style: Style = .section) {
        self.title = title
        self.detail = detail
        self.style = style
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Tokens.Spacing.s2) {
            Text(title)
                .font(style == .section ? Tokens.Typography.section : Tokens.Typography.subsection)
                .foregroundStyle(style == .section ? Tokens.Colors.label : Tokens.Colors.label2)
                .accessibilityAddTraits(.isHeader)
            if let detail, !detail.isEmpty {
                Text(detail).font(Tokens.Typography.meta).foregroundStyle(Tokens.Colors.label2)
            }
        }
    }
}

/// The meta line of a page: parts joined by « · » («Рок · 2019 · Lossless»),
/// empty parts dropped, plus outlined badges («12+», «HD»).
struct MetaLine: View {
    var parts: [String]
    var badges: [String] = []
    var tone: RowTone = .page

    static func text(_ parts: [String]) -> String {
        parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        let text = Self.text(parts)
        if !text.isEmpty || !badges.isEmpty {
            HStack(spacing: Tokens.Spacing.s2) {
                if !text.isEmpty {
                    Text(text).font(Tokens.Typography.meta).foregroundStyle(tone.label2)
                }
                ForEach(badges, id: \.self) { Badge($0, tone: tone) }
            }
        }
    }
}

/// How a badge is drawn.
enum BadgeStyle: Sendable {
    /// Outlined («12+», «HD», «Lossless»).
    case outline
    /// Filled with the label colour («ДАЛЕЕ»).
    case filled
    /// The web's accent badge: «Новое» on an episode of the guide.
    case accent
    /// The red pill of a channel on air («ПРЯМОЙ ЭФИР»).
    case live
    /// A larger capsule on a scrim, over artwork (the hero's «Новое»).
    case scrim
}

/// A small label (`BadgeStyle`). Audio and subtitle languages show an icon in
/// place of the word («Audio RU EN» → 🔈 RU EN), as on the web (ui/Badge.tsx);
/// VoiceOver still reads the word.
struct Badge: View {
    var text: String
    var style: BadgeStyle = .outline
    var tone: RowTone = .page

    init(_ text: String, style: BadgeStyle = .outline, tone: RowTone = .page) {
        self.text = text
        self.style = style
        self.tone = tone
    }

    /// «ПРЯМОЙ ЭФИР».
    static var live: Badge { Badge(L10n.tvLive.uppercased(with: L10n.locale), style: .live) }

    private var foreground: Color {
        switch style {
        case .outline: tone.label2
        case .filled: Tokens.Colors.labelInverse
        case .accent: Tokens.Colors.accent
        case .live: Tokens.Colors.onMedia
        case .scrim: Tokens.Colors.label
        }
    }

    @ViewBuilder private func fill(_ color: Color) -> some View {
        if style == .scrim {
            Capsule().fill(color)
        } else {
            RoundedRectangle(cornerRadius: Tokens.Radius.badge, style: .continuous).fill(color)
        }
    }

    @ViewBuilder private func ring(_ color: Color, _ width: CGFloat) -> some View {
        if style == .scrim {
            Capsule().strokeBorder(color, lineWidth: width)
        } else {
            RoundedRectangle(cornerRadius: Tokens.Radius.badge, style: .continuous).strokeBorder(color, lineWidth: width)
        }
    }

    var body: some View {
        let label = BadgeLabel(text)
        HStack(spacing: Tokens.Spacing.s1) {
            if let symbol = label.symbol {
                Image(systemName: symbol).imageScale(.small)
            }
            if !label.rest.isEmpty { Text(verbatim: label.rest) }
        }
        .font(style == .scrim ? Tokens.Typography.captionStrong : Tokens.Typography.badge)
        // one line: «Audio RU UK EN» never breaks inside its frame
        .lineLimit(1)
        .fixedSize()
        .foregroundStyle(foreground)
        .padding(.horizontal, style == .scrim ? Tokens.Spacing.s2 : Tokens.Spacing.s1)
        .padding(.vertical, Tokens.Spacing.s0_5)
        .background {
            switch style {
            case .filled: fill(tone.label)
            case .live: fill(Tokens.Colors.red)
            case .scrim: fill(Tokens.Colors.badgeScrim)
            case .outline, .accent: EmptyView()
            }
        }
        .overlay {
            switch style {
            case .accent: ring(Tokens.Colors.accent, Tokens.Stroke.regular)
            case .outline: ring(tone == .page ? Tokens.Colors.label3 : Tokens.Colors.onMedia3, Tokens.Stroke.regular)
            case .scrim: ring(Tokens.Colors.hairline, Tokens.Stroke.hairline)
            case .filled, .live: EmptyView()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: text))
    }
}

/// A badge's text split into an icon for the audio or subtitles word (the
/// server's, in either language, or «Субтитры: …») and the rest: the
/// languages, or the word itself (in the interface's language) when the
/// server gave none.
struct BadgeLabel: Equatable {
    var symbol: String?
    var rest: String

    init(symbol: String?, rest: String) {
        self.symbol = symbol
        self.rest = rest
    }

    init(_ text: String) {
        let kinds = [(L10n.badgeAudioWords, "speaker.wave.2", L10n.audioHeading),
                     (L10n.badgeSubtitleWords, "captions.bubble", L10n.subtitlesHeading)]
        for (words, symbol, heading) in kinds {
            for word in words where text == word || text.hasPrefix(word + " ") || text.hasPrefix(word + ":") {
                var rest = text.dropFirst(word.count)
                if rest.hasPrefix(":") { rest = rest.dropFirst() }
                let languages = rest.trimmingCharacters(in: .whitespaces)
                // a bare «Субтитры» (no languages) keeps its word beside the
                // icon, in the interface's language: an icon alone reads as
                // an empty, shorter badge next to «1080p»
                self.init(symbol: symbol, rest: languages.isEmpty ? heading : languages)
                return
            }
        }
        self.init(symbol: nil, rest: text)
    }
}

/// The title block of an item, album, artist, book or audiobook page:
/// eyebrow → title → subtitle (a link when it has an action) → meta.
/// Centred on a phone, leading beside the art on iPad and Mac.
struct PageTitleBlock: View {
    var eyebrow: String?
    var title: String
    var subtitle: String?
    var subtitleAction: (() -> Void)?
    var lines: [String] = []
    var alignment: HorizontalAlignment = .center

    var body: some View {
        VStack(alignment: alignment, spacing: Tokens.Spacing.s1) {
            if let eyebrow, !eyebrow.isEmpty {
                Text(eyebrow.uppercased(with: L10n.locale))
                    .font(Tokens.Typography.eyebrow)
                    .tracking(Tokens.Typography.eyebrowTracking)
                    .foregroundStyle(Tokens.Colors.label2)
            }
            Text(title)
                .font(Tokens.Typography.pageTitle)
                .foregroundStyle(Tokens.Colors.label)
                .accessibilityAddTraits(.isHeader)
            if let subtitle, !subtitle.isEmpty {
                if let subtitleAction {
                    Button(action: subtitleAction) {
                        Text(subtitle)
                            .frame(minHeight: Tokens.Control.minHit)
                            .contentShape(Rectangle())
                    }
                    .font(Tokens.Typography.pageSubtitle)
                    .foregroundStyle(Tokens.Colors.accent)
                    .buttonStyle(.plain)
                } else {
                    Text(subtitle).font(Tokens.Typography.pageSubtitle).foregroundStyle(Tokens.Colors.label)
                }
            }
            ForEach(lines.filter { !$0.isEmpty }, id: \.self) { line in
                Text(line).font(Tokens.Typography.meta).foregroundStyle(Tokens.Colors.label2)
            }
        }
        .multilineTextAlignment(alignment == .center ? .center : .leading)
    }
}

/// A short message floating over content (the mini player's «Не удалось
/// воспроизвести трек», «Нет связи с сервером»): a glass capsule.
struct Toast: View {
    var text: String
    var systemImage: String?

    var body: some View {
        Label { Text(text) } icon: { if let systemImage { Image(systemName: systemImage) } }
            .labelStyle(.titleAndIcon)
            .font(Tokens.Typography.captionStrong)
            .foregroundStyle(Tokens.Colors.label)
            .multilineTextAlignment(.center)
            .padding(.horizontal, Tokens.Spacing.s4)
            .padding(.vertical, Tokens.Spacing.s2)
            .glass(in: Capsule(style: .continuous))
            .accessibilityAddTraits(.isStaticText)
    }
}

/// The system chrome of a sheet: a NavigationStack with an inline title,
/// the close (✕) top-leading, a back chevron beside it on an inner step, and
/// the confirming action (✓) top-trailing; `trailing` is one more control
/// there (a programme's ★). Every toolbar action is an icon
/// (`SheetCloseButton`, `SheetBackButton`, `SheetConfirmButton`), its words
/// are the VoiceOver label. Liquid Glass comes from the system bars; the dark
/// scheme and the accent are the sheet's own, so every sheet is built here.
struct SheetChrome<Content: View, Trailing: View>: View {
    var title: String
    var subtitle: String?
    var onCancel: () -> Void
    /// An inner step (a release's tracks): the chevron goes back to the list.
    var onBack: (() -> Void)?
    var confirmTitle: String?
    /// The confirm button's symbol (🔍 «Найти» instead of ✓).
    var confirmSystemImage = "checkmark"
    var confirmBusy = false
    var confirmDisabled = false
    var onConfirm: () -> Void = {}
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder var content: () -> Content

    init(title: String, subtitle: String? = nil, onCancel: @escaping () -> Void, onBack: (() -> Void)? = nil,
         confirmTitle: String? = nil, confirmSystemImage: String = "checkmark", confirmBusy: Bool = false,
         confirmDisabled: Bool = false, onConfirm: @escaping () -> Void = {},
         @ViewBuilder trailing: @escaping () -> Trailing, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.onCancel = onCancel
        self.onBack = onBack
        self.confirmTitle = confirmTitle
        self.confirmSystemImage = confirmSystemImage
        self.confirmBusy = confirmBusy
        self.confirmDisabled = confirmDisabled
        self.onConfirm = onConfirm
        self.trailing = trailing
        self.content = content
    }

    var body: some View {
        NavigationStack {
            content()
                .navigationTitle(title)
                .navigationSubtitle(subtitle ?? "")
                .inlineTitle()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        SheetCloseButton(action: onCancel)
                    }
                    if let onBack {
                        ToolbarItem(placement: .navigation) {
                            SheetBackButton(action: onBack)
                        }
                    }
                    if Trailing.self != EmptyView.self {
                        ToolbarItem(placement: .primaryAction) { trailing() }
                    }
                    if let confirmTitle {
                        ToolbarItem(placement: .confirmationAction) {
                            if confirmBusy {
                                ProgressView()
                            } else {
                                SheetConfirmButton(label: confirmTitle, systemImage: confirmSystemImage, action: onConfirm)
                                    .disabled(confirmDisabled)
                            }
                        }
                    }
                }
        }
        .preferredColorScheme(.dark)
        .tint(Tokens.Colors.accent)
    }
}

extension SheetChrome where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil, onCancel: @escaping () -> Void, onBack: (() -> Void)? = nil,
         confirmTitle: String? = nil, confirmSystemImage: String = "checkmark", confirmBusy: Bool = false,
         confirmDisabled: Bool = false, onConfirm: @escaping () -> Void = {}, @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, subtitle: subtitle, onCancel: onCancel, onBack: onBack, confirmTitle: confirmTitle,
                  confirmSystemImage: confirmSystemImage, confirmBusy: confirmBusy, confirmDisabled: confirmDisabled,
                  onConfirm: onConfirm, trailing: { EmptyView() }, content: content)
    }
}

/// The ✕ of a sheet's or a screen's toolbar (the system close button).
struct SheetCloseButton: View {
    var action: () -> Void

    var body: some View {
        Button(role: .close, action: action)
            .accessibilityLabel(L10n.close)
            .barItem()
    }
}

/// The ‹ of an inner step in a sheet's toolbar.
struct SheetBackButton: View {
    var action: () -> Void

    var body: some View {
        Button(L10n.back, systemImage: "chevron.backward", action: action)
            .labelStyle(.iconOnly)
            .barItem()
    }
}

/// The ✓ (or another symbol, e.g. 🔍 «Найти») confirming a sheet: the
/// system's prominent confirm button; `label` is what VoiceOver reads.
struct SheetConfirmButton: View {
    var label: String
    var systemImage = "checkmark"
    var action: () -> Void

    var body: some View {
        Button(label, systemImage: systemImage, role: .confirm, action: action)
            .labelStyle(.iconOnly)
    }
}

/// A grouped block of rows on a solid surface (settings, the storage
/// summary, the quality choices): hairlines between the rows.
struct SurfaceGroup<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) { content() }
            .surface()
            .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous))
    }
}

/// A grouped block of rows on a sheet that is itself the elevated surface (the
/// reader's settings): a faint fill instead of `SurfaceGroup`'s, which would
/// vanish there.
struct InsetGroup<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) { content() }
            .background(Tokens.Colors.fill4, in: RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous))
    }
}

/// A centred symbol, a title, a message and an optional action: empty
/// lists, offline, blocked and failed loads.
public struct EmptyStateView: View {
    var title: String?
    var message: String?
    var systemImage: String
    var actionTitle: String?
    var action: (() -> Void)?
    /// Takes the whole space offered (an empty screen) instead of its own size.
    var fill = false

    /// An empty list or screen: no action; it fills the space it gets.
    init(systemImage: String, title: String, message: String? = nil, fill: Bool = true) {
        self.title = title
        self.message = message
        self.systemImage = systemImage
        self.fill = fill
    }

    /// A failure with one action («Повторить»).
    public init(title: String? = nil, message: String? = nil, retryTitle: String = L10n.retry, systemImage: String = "exclamationmark.triangle",
                retry: @escaping () -> Void) {
        self.title = title == message ? nil : title
        self.message = message
        self.systemImage = systemImage
        self.actionTitle = retryTitle
        self.action = retry
    }

    /// The system ContentUnavailableView (its layout, Dynamic Type and
    /// accessibility); a message without a title takes the title's place.
    public var body: some View {
        ContentUnavailableView {
            Label { Text(title ?? message ?? "") } icon: { Image(systemName: systemImage) }
        } description: {
            if title != nil, let message { Text(message) }
        } actions: {
            if let actionTitle, let action {
                ActionButton(actionTitle, size: .compact, action: action)
            }
        }
        .frame(maxWidth: Tokens.Control.emptyStateWidth)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: fill ? .infinity : nil, maxHeight: fill ? .infinity : nil)
    }
}

/// A text field of a form: a solid filled rounded rectangle (content, not
/// glass), one height with the buttons.
struct InputFieldStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(Tokens.Typography.body)
            .foregroundStyle(Tokens.Colors.label)
            .padding(.horizontal, Tokens.Spacing.s4)
            .frame(minHeight: Tokens.Control.height)
            .background(Tokens.Colors.fill3, in: RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous))
    }
}

extension View {
    func inputField() -> some View { modifier(InputFieldStyle()) }

    /// The page's title in the bar at its small size (iOS; a Mac window has one size).
    func inlineTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }

    /// A sheet that opens at half height on iPhone («Добавить в плейлист»):
    /// the system's floating glass sheet at the medium detent,
    /// solid once it is pulled to full height (Apple Music's Add to Playlist).
    /// Content that knows its own height (`contentFittedSheet`) gets a detent of that height instead of the half.
    func halfSheet() -> some View {
        modifier(HalfSheet())
    }

    /// A sheet as tall as the few rows it lists («Куда отправить»: two or three TVs) instead of a mostly empty half:
    /// a height detent of the sheet's bar plus `rows` menu rows (`MenuRow`, growing with the text size) and the list's
    /// padding, still pullable to full height. iPhone and iPad alike (iOS 26 fits the iPad's form sheet to it too).
    func fittedSheet(rows: Int) -> some View {
        modifier(FittedSheet(rows: rows))
    }
}

extension View {
    /// A sheet as tall as its measured content (`height`: the whole sheet, its bar included) instead of the medium
    /// detent's half with an empty band under it («Смотреть вместе»); taller than the screen, it scrolls. It sets the
    /// detent itself and tells a `halfSheet()` around it (where the sheet is presented, which wins) the same height.
    func contentFittedSheet(height: CGFloat) -> some View {
        preference(key: SheetContentHeight.self, value: height > 0 ? height : nil)
            .modifier(FittedDetent(height: height > 0 ? height : nil))
    }
}

/// The height a sheet's content asks for (`contentFittedSheet`); nil: none.
struct SheetContentHeight: PreferenceKey {
    static let defaultValue: CGFloat? = nil
    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) { value = nextValue() ?? value }
}

/// `halfSheet()`: the medium detent, or the content's own height when it says one.
struct HalfSheet: ViewModifier {
    @State private var fitted: CGFloat?

    func body(content: Content) -> some View {
        content
            .onPreferenceChange(SheetContentHeight.self) { height in
                MainActor.assumeIsolated { fitted = height }
            }
            .modifier(FittedDetent(height: fitted))
    }
}

/// One height detent of `height`, as a system sheet sized to its content has (no grabber: there is nowhere to pull
/// it); nil: the half, pullable to full height.
struct FittedDetent: ViewModifier {
    var height: CGFloat?

    func body(content: Content) -> some View {
        #if os(iOS)
        content.presentationDetents(height.map { [.height($0)] } ?? [.medium, .large])
        #else
        content
        #endif
    }
}

/// `fittedSheet(rows:)`: the height detent of a short list of menu rows.
struct FittedSheet: ViewModifier {
    var rows: Int
    @ScaledMetric(relativeTo: .body) private var rowHeight = Tokens.Control.minHit

    /// The sheet's height for `rows` rows of `rowHeight` under its bar, with the list's vertical padding.
    static func height(rows: Int, rowHeight: CGFloat) -> CGFloat {
        Tokens.Control.sheetBarHeight + CGFloat(max(rows, 1)) * rowHeight + Tokens.Spacing.s2 * 2
    }

    func body(content: Content) -> some View {
        #if os(iOS)
        content.presentationDetents([.height(Self.height(rows: rows, rowHeight: rowHeight)), .large])
        #else
        content
        #endif
    }
}

/// The scrim over a backdrop (the hero, the item page): darker at the top
/// for the status bar, clear in the middle, then into the page background
/// so the title reads over any picture.
struct BackdropScrim: View {
    var body: some View {
        LinearGradient(stops: [.init(color: Tokens.Colors.scrimLight, location: 0), .init(color: .clear, location: 0.28),
                               .init(color: Tokens.Colors.scrim, location: 0.68), .init(color: Tokens.Colors.bg, location: 1)],
                       startPoint: .top, endPoint: .bottom)
            .accessibilityHidden(true)
    }
}

extension View {
    /// VoiceOver reads a message (an error under a field) out when it
    /// appears or changes; static text alone is never announced.
    func announces(_ message: String?) -> some View {
        onChange(of: message) { _, message in
            if let message, !message.isEmpty { AccessibilityNotification.Announcement(message).post() }
        }
    }
}

/// A description that starts folded when long, with «Подробнее ⌄» /
/// «Свернуть ⌃» under it (never «Ещё», which is the page's actions menu).
struct ExpandableText: View {
    var text: String
    @Binding var expanded: Bool
    var lines = 4
    /// Longer than this folds (web FOLD_CHARS).
    var foldChars = 280
    /// «ЕЩЁ» at the end of the last folded line (Apple Podcasts).
    var inline = false

    var body: some View {
        let long = text.count > foldChars
        if inline && long && !expanded {
            Button { expanded = true } label: {
                HStack(alignment: .lastTextBaseline, spacing: Tokens.Spacing.s2) {
                    Text(text)
                        .font(Tokens.Typography.meta)
                        .foregroundStyle(Tokens.Colors.label2)
                        .lineLimit(lines)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(L10n.more.uppercased(with: L10n.locale))
                        .font(Tokens.Typography.captionStrong)
                        .foregroundStyle(Tokens.Colors.label)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(maxWidth: Tokens.Control.textWidth, alignment: .leading)
            .accessibilityLabel(text)
            .accessibilityHint(L10n.details)
        } else {
            folded(long)
        }
    }

    private func folded(_ long: Bool) -> some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s2) {
            Text(text)
                .font(Tokens.Typography.body)
                .foregroundStyle(Tokens.Colors.label2)
                .lineLimit(long && !expanded ? lines : nil)
                .fixedSize(horizontal: false, vertical: true)
            if long {
                Button { expanded.toggle() } label: {
                    Label(expanded ? L10n.collapse : L10n.details, systemImage: expanded ? "chevron.up" : "chevron.down")
                        .labelStyle(TrailingIconLabelStyle())
                }
                .font(Tokens.Typography.buttonSmall)
                .foregroundStyle(Tokens.Colors.label)
                .buttonStyle(.plain)
                .frame(minHeight: Tokens.Control.minHit)
            }
        }
        .frame(maxWidth: Tokens.Control.textWidth, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.descriptionHeading)
    }
}

/// A paragraph led by a bold phrase («С1, Э2 · Пилот: Тамар прилетает…», the
/// TV app's series page), held to `lines` lines with «ЕЩЁ» over the end of the
/// last one when it is cut; a tap opens the rest (and folds it back). Whether
/// it is cut is measured, not guessed from its length.
struct LeadText: View {
    var lead: String
    var text: String
    var lines = 2
    @State private var expanded = false
    @State private var fullHeight: CGFloat = 0
    @State private var shownHeight: CGFloat = 0

    private var cut: Bool { !expanded && fullHeight > shownHeight + 1 }

    private var paragraph: Text {
        var head = AttributedString(text.isEmpty ? lead : lead + ":")
        // the TV app: the lead is the paragraph's grey too, only heavier
        head.font = Tokens.Typography.body.weight(.semibold)
        head.foregroundColor = Tokens.Colors.label2
        var tail = AttributedString(text.isEmpty ? "" : " " + text)
        tail.foregroundColor = Tokens.Colors.label2
        return Text(head + tail)
    }

    var body: some View {
        Button { if cut || expanded { expanded.toggle() } } label: {
            paragraph
                .font(Tokens.Typography.body)
                .lineLimit(expanded ? nil : lines)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { shownHeight = $0 }
                .background {
                    // the whole paragraph, unseen: how tall it would be uncut
                    paragraph
                        .font(Tokens.Typography.body)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .hidden()
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
                }
                .overlay(alignment: .bottomTrailing) {
                    if cut {
                        // the TV app's «MORE»: a small capsule over the faded end of the last line
                        Text(L10n.more.uppercased(with: L10n.locale))
                            .font(Tokens.Typography.captionStrong)
                            .foregroundStyle(Tokens.Colors.label)
                            .padding(.horizontal, Tokens.Spacing.s2)
                            .padding(.vertical, Tokens.Spacing.s0_5)
                            .background(Tokens.Colors.fill1, in: Capsule())
                            .padding(.leading, Tokens.Spacing.s8)
                            .background {
                                LinearGradient(stops: [.init(color: Tokens.Colors.bg.opacity(0), location: 0),
                                                       .init(color: Tokens.Colors.bg, location: 0.45)],
                                               startPoint: .leading, endPoint: .trailing)
                            }
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: Tokens.Control.textWidth, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text.isEmpty ? lead : lead + ": " + text)
        .accessibilityIdentifier("lead-text")
    }
}

/// «Подробнее ⌄»: the title, then a small icon after it.
struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Tokens.Spacing.s1) {
            configuration.title
            configuration.icon.imageScale(.small)
        }
    }
}
