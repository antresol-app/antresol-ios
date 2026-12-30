import SwiftUI
import VaultCore

/// The fields of the password sheet, top to bottom. Password AutoFill needs
/// an explicit username field next to the password: without one, iOS runs
/// its two-step flow, which put the saved login into the password field.
/// The device name is not asked for: it is prefilled silently, as when a
/// profile without a password signs in.
nonisolated enum SignInField: CaseIterable, Hashable {
    /// The tapped profile's name: the AutoFill username, drawn as the
    /// sheet's title. Read-only — signing in always uses the tapped profile's id.
    case profile
    case password

    /// What a field is to Password AutoFill.
    enum Credential { case username, password }

    var title: String {
        switch self {
        case .profile: L10n.roleProfile
        case .password: L10n.password
        }
    }

    var credential: Credential? {
        switch self {
        case .profile: .username
        case .password: .password
        }
    }

    var isEditable: Bool { self != .profile }
}

/// The profile and its password.
public struct PasswordSheet: View {
    @Bindable var model: AppModel
    var profile: ProfileSummary
    @State private var login = ""
    @State private var password = ""
    @FocusState private var focus: SignInField?
    /// The password's focus on iOS, where it is a UIKit field (SecureInput)
    /// outside @FocusState.
    @State private var passwordFocused = false

    public init(model: AppModel, profile: ProfileSummary) {
        self.model = model
        self.profile = profile
    }

    public var body: some View {
        FormScreen(spacing: Tokens.Spacing.s5, back: {
            model.signInError = nil
            model.passwordFor = nil
        }) {
            Avatar(name: profile.name, avatar: profile.avatar, photo: profile.photo, size: Tokens.Control.avatarCompact)
            // the profile's name is AutoFill's username: a real field,
            // drawn as the title it is (read-only, see below)
            input(.profile)
            VStack(alignment: .leading, spacing: Tokens.Spacing.s3) {
                // the field's own text says «Пароль»
                ForEach(SignInField.allCases.filter(\.isEditable), id: \.self) { field in
                    input(field)
                }
                if let error = model.signInError {
                    Text(error)
                        .font(Tokens.Typography.caption)
                        .foregroundStyle(Tokens.Colors.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } action: {
            ActionButton(L10n.signIn, role: .accent, fill: true, busy: model.busy, action: submit)
                .keyboardShortcut(.defaultAction)
        }
        .announces(model.signInError)
        .onAppear {
            login = profile.name
            if model.isLive { focusPassword() }
        }
        // The profile field stays enabled so AutoFill sees it as the
        // username, but it is read-only: edits (and AutoFill's own login)
        // snap back, and focusing it moves on to the password.
        .onChange(of: login) { if login != profile.name { login = profile.name } }
        .onChange(of: focus) { if focus == .profile { focusPassword() } }
    }

    private func focusPassword() {
        #if os(iOS)
        passwordFocused = true
        #else
        focus = .password
        #endif
    }

    @ViewBuilder
    private func input(_ field: SignInField) -> some View {
        #if os(iOS)
        if field == .password {
            // the whole grey box is the text input (see SecureInput)
            SecureInput(placeholder: field.title, text: $password, isFocused: $passwordFocused, onSubmit: submit)
                .background(Tokens.Colors.fill3, in: RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous))
        } else {
            swiftUIInput(field)
        }
        #else
        swiftUIInput(field)
        #endif
    }

    @ViewBuilder
    private func swiftUIInput(_ field: SignInField) -> some View {
        let prompt = Text(field.title).foregroundStyle(Tokens.Colors.label3)
        Group {
            switch field {
            case .profile:
                TextField(field.title, text: $login)
            case .password:
                SecureField(field.title, text: $password, prompt: prompt)
                    .submitLabel(.go)
            }
        }
        .credential(field.credential)
        .autocorrectionDisabled()
        .noAutocapitalization()
        .focused($focus, equals: field)
        .onSubmit(submit)
        .modifier(SignInFieldStyle(field: field, name: profile.name))
    }

    private func submit() {
        guard !model.busy else { return }
        Task {
            await model.signIn(profile, password: password, deviceName: model.suggestedDeviceName)
            if model.signInError != nil {
                password = ""
                focusPassword()
            }
        }
    }
}

/// An editable field is a form input (the password on iOS is SecureInput,
/// drawn the same); the profile is plain title text (VoiceOver reads it as
/// the heading, not as a text field).
private struct SignInFieldStyle: ViewModifier {
    var field: SignInField
    var name: String

    func body(content: Content) -> some View {
        if field.isEditable {
            content.inputField()
        } else {
            content
                .textFieldStyle(.plain)
                .font(Tokens.Typography.pageTitle)
                .foregroundStyle(Tokens.Colors.label)
                .multilineTextAlignment(.center)
                .accessibilityRepresentation { Text(name).accessibilityAddTraits(.isHeader) }
        }
    }
}

private extension View {
    /// The AutoFill content type; nil sets none, so a plain field is never
    /// offered as a credential by this view.
    func credential(_ credential: SignInField.Credential?) -> some View {
        #if os(iOS)
        textContentType(credential.map { $0 == .username ? UITextContentType.username : .password })
        #else
        textContentType(credential.map { $0 == .username ? NSTextContentType.username : .password })
        #endif
    }

    @ViewBuilder
    func noAutocapitalization() -> some View {
        #if os(iOS)
        textInputAutocapitalization(.never)
        #else
        self
        #endif
    }
}
