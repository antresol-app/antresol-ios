import SwiftUI

/// A full-window form before sign-in («Адрес сервера», «Кто смотрит?», the
/// password): the brand mark and an optional ‹ back in a bar at the top, the
/// form under it, scrolling once the text outgrows the window. At the
/// accessibility text sizes the primary action leaves the scrolling column for
/// a bar at the bottom; the footer (quiet links) stays under the form.
///
/// A form with a text field is laid out once and does not move when the
/// keyboard, its AutoFill bar or a paste changes the space (centring in what
/// the keyboard leaves made it jump). A phone-sized window starts the form at
/// the top, above the keyboard; a larger one (iPad) centres it as if there were
/// no keyboard. The scroll view ignores the keyboard's safe area and the
/// keyboard only adds a bottom content margin, so what it covers scrolls into
/// reach. «Кто смотрит?» (no text field) and the Mac stay centred.
struct FormScreen<Content: View, Action: View, Footer: View>: View {
    var spacing: CGFloat = Tokens.Spacing.s6
    var maxWidth: CGFloat = Tokens.Control.formWidth
    /// ‹ back to the previous step; nil shows none.
    var back: (() -> Void)?
    var backDisabled = false
    @ViewBuilder var content: () -> Content
    @ViewBuilder var action: () -> Action
    @ViewBuilder var footer: () -> Footer
    /// The form has a text field (all but «Кто смотрит?»): the keyboard never moves it.
    var editsText = true
    /// The brand mark in the top bar; «Кто смотрит?» keeps only its title,
    /// like the TV app's profile picker.
    var showsLogo = true
    @Environment(\.dynamicTypeSize) private var typeSize
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.verticalSizeClass) private var heightClass
    #endif
    /// The scrolling area's height (the keyboard never changes it: the
    /// scroll view ignores it) and the form's.
    @State private var areaHeight: CGFloat = 0
    @State private var formHeight: CGFloat = 0
    /// Where the scrolling area's visible part ends, and where the keyboard
    /// starts (window coordinates; infinity while it is down).
    @State private var areaBottom: CGFloat = 0
    @State private var keyboardTop = CGFloat.infinity

    private var pinsAction: Bool { typeSize.isAccessibilitySize }

    private enum Placement {
        /// Centred in the space the scroll view has (no keyboard: the Mac, «Кто смотрит?»).
        case centred
        /// At the top: a phone-sized window (either size class compact).
        case top
        /// Centred in the area the scroll view has without the keyboard (iPad).
        case centredIgnoringKeyboard
    }

    private var placement: Placement {
        #if os(iOS)
        guard editsText else { return .centred }
        return widthClass == .compact || heightClass == .compact ? .top : .centredIgnoringKeyboard
        #else
        return .centred
        #endif
    }

    /// The space above the form that centres it in the keyboard-free area.
    private var centringInset: CGFloat {
        placement == .centredIgnoringKeyboard ? max(0, ((areaHeight - formHeight) / 2).rounded()) : 0
    }

    /// Room under the form for the keyboard: what it covers scrolls into reach.
    private var keyboardMargin: CGFloat { max(0, (areaBottom - keyboardTop).rounded(.up)) }

    var body: some View {
        ScrollView {
            VStack(spacing: spacing) {
                content()
                if !pinsAction { action() }
                footer()
            }
            .padding(Tokens.Spacing.s6)
            .frame(maxWidth: maxWidth)
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { formHeight = $0 }
            .padding(.top, centringInset)
        }
        .scrollBounceBehavior(.basedOnSize)
        // the form's place is set while it fits (see Placement); the
        // keyboard's room is added under it, so it never moves the form
        .defaultScrollAnchor(placement == .centred ? .center : .top, for: .alignment)
        .defaultScrollAnchor(.top, for: .initialOffset)
        .contentMargins(.bottom, keyboardMargin, for: .scrollContent)
        .scrollDismissesKeyboard(.interactively)
        .onGeometryChange(for: CGFloat.self) { $0.size.height - $0.safeAreaInsets.top - $0.safeAreaInsets.bottom } action: {
            areaHeight = $0
        }
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY - $0.safeAreaInsets.bottom } action: {
            areaBottom = $0
        }
        // laid out as if there were no keyboard: centring (or anything else)
        // over the space it leaves made the form jump whenever it came up,
        // or its AutoFill / QuickType bar changed height. The keyboard's
        // frame comes from UIKit, not from the layout, so the room made for
        // it cannot feed back into what is measured.
        .ignoresSafeArea(.keyboard)
        #if os(iOS)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            keyboardTop = Self.keyboardTop(note)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardTop = .infinity
        }
        #endif
        .safeAreaBar(edge: .top) {
            if showsLogo || back != nil { FormTopBar(showsLogo: showsLogo, back: back, backDisabled: backDisabled) }
        }
        .safeAreaBar(edge: .bottom) {
            if pinsAction {
                action()
                    .padding(.horizontal, Tokens.Spacing.s6)
                    .padding(.vertical, Tokens.Spacing.s3)
                    .frame(maxWidth: maxWidth)
            }
        }
        // The keyboard's room gives the form a least height, more than a phone on
        // its side has left: centred there, the bar went off the screen. Held by
        // its top in the space without the keyboard. Both are needed: the frame
        // alone feeds the measured height back into itself and never settles.
        .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea(.keyboard)
    }

    #if os(iOS)
    /// The keyboard's top edge in the key window's coordinates (SwiftUI's
    /// global space), from a keyboard frame notification.
    private static func keyboardTop(_ note: Notification) -> CGFloat {
        guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return .infinity }
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
        guard let window else { return frame.minY }
        return window.convert(frame, from: window.screen.coordinateSpace).minY
    }
    #endif

}

/// The mark and the back button over a form.
struct FormTopBar: View {
    var showsLogo: Bool
    var back: (() -> Void)?
    var backDisabled = false

    var body: some View {
        ZStack {
            if showsLogo { LogoMark(size: Tokens.Control.logoSize) }
            if let back {
                IconButton(systemImage: "chevron.backward", label: L10n.back, size: .compact, action: back)
                    .disabled(backDisabled)
                    .keyboardShortcut(.cancelAction)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        // the whole width with the mark alone too, or its colour is a patch in the middle
        .frame(maxWidth: .infinity, minHeight: Tokens.Control.minHit)
        .padding(.horizontal, Tokens.Spacing.s4)
        .padding(.top, Tokens.Spacing.s2)
        // the page's own colour: a scrolled form goes under the bar, through the
        // soft edge alone its title ran into the mark
        .background { Tokens.Colors.bg.ignoresSafeArea() }
    }
}

extension FormScreen where Footer == EmptyView {
    /// A form without footer links (the password).
    init(spacing: CGFloat = Tokens.Spacing.s6, maxWidth: CGFloat = Tokens.Control.formWidth, back: (() -> Void)? = nil,
         backDisabled: Bool = false, @ViewBuilder content: @escaping () -> Content, @ViewBuilder action: @escaping () -> Action) {
        self.init(spacing: spacing, maxWidth: maxWidth, back: back, backDisabled: backDisabled, content: content, action: action,
                  footer: { EmptyView() })
    }
}

extension FormScreen where Action == EmptyView, Footer == EmptyView {
    /// A form without a primary action («Кто смотрит?»: a tap on a profile is
    /// the action), and without the brand mark above its title.
    init(spacing: CGFloat = Tokens.Spacing.s6, maxWidth: CGFloat = Tokens.Control.formWidth, back: (() -> Void)? = nil,
         @ViewBuilder content: @escaping () -> Content) {
        self.init(spacing: spacing, maxWidth: maxWidth, back: back, content: content, action: { EmptyView() }, footer: { EmptyView() },
                  editsText: false, showsLogo: false)
    }
}
