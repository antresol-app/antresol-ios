import SwiftUI
import VaultCore

/// «Кто смотрит?». A profile without a password signs in with one tap; a
/// protected one asks for its password in place (PasswordSheet), like the web.
public struct ProfilePickerView: View {
    @Bindable var model: AppModel
    @Environment(\.horizontalSizeClass) private var sizeClass

    public init(model: AppModel) {
        self.model = model
    }

    private var avatarSize: CGFloat { sizeClass == .compact ? Tokens.Control.avatarCompact : Tokens.Control.avatarRegular }

    public var body: some View {
        ZStack {
            if let profile = model.passwordFor {
                PasswordSheet(model: model, profile: profile)
                    .transition(.opacity)
            } else {
                picker.transition(.opacity)
            }
        }
        .motion(.easeOut(duration: Tokens.Duration.standard), value: model.passwordFor)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var picker: some View {
        // «Сменить профиль» opened over a live session: the app's own ‹ (the
        // system bar button every pushed page has) goes back to it, still signed in
        NavigationStack {
            FormScreen(spacing: Tokens.Spacing.s8, maxWidth: Tokens.Control.listWidth) {
                Text(L10n.whoIsWatching)
                    .font(Tokens.Typography.screenTitle)
                    .foregroundStyle(Tokens.Colors.label)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if model.profilesOffline {
                    offlinePicker
                } else if let error = model.profilesError {
                    EmptyStateView(message: error) { Task { await model.loadProfiles() } }
                } else if model.profiles.isEmpty {
                    LoadingView(label: L10n.loadingProfiles)
                        .frame(height: avatarSize)
                } else {
                    // every profile on screen: a centred grid that wraps (the TV
                    // app's and Netflix's), not a row cut at the screen's edge
                    ProfileGrid(profiles: model.profiles, size: avatarSize, onSelect: choose)
                        .disabled(model.busy)
                }
                if let error = model.signInError, model.passwordFor == nil {
                    Text(error)
                        .font(Tokens.Typography.callout)
                        .foregroundStyle(Tokens.Colors.red)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, Tokens.Spacing.s6)
                }
            }
            // «Изменить адрес сервера»: quiet, at the bottom, out of the profiles' way
            .safeAreaInset(edge: .bottom, spacing: 0) {
                ChangeServerAddressButton(model: model, quiet: true)
                    .padding(.bottom, Tokens.Spacing.s2)
            }
            .background(Tokens.Colors.bg)
            .toolbar {
                if model.switchingFrom != nil {
                    ToolbarItem(placement: .navigation) {
                        SheetBackButton { model.cancelSwitch() }
                            .keyboardShortcut(.cancelAction)
                    }
                }
            }
            #if os(iOS)
            .toolbarBackground(.hidden, for: .navigationBar)
            #endif
        }
        #if os(iOS)
        // the picker replaces the app rather than being pushed on a stack, so the system's edge
        // swipe had nothing to pop: a swipe in from the left edge goes back as ‹ does
        .simultaneousGesture(DragGesture(minimumDistance: Tokens.Spacing.s5, coordinateSpace: .global).onEnded { v in
            guard model.switchingFrom != nil, v.startLocation.x < Tokens.Spacing.s8,
                  v.translation.width > Tokens.Control.zapSwipe, abs(v.translation.height) < v.translation.width else { return }
            model.cancelSwitch()
        })
        #endif
    }

    /// Signed out and the server does not answer: the profiles this device
    /// knows, disabled, with «Нет связи с сервером» and «Повторить».
    private var offlinePicker: some View {
        VStack(spacing: Tokens.Spacing.s6) {
            if !model.knownProfiles.isEmpty {
                AvatarRow(profiles: model.knownProfiles, size: avatarSize)
                    .opacity(Tokens.Opacity.disabled)
                    .accessibilityHidden(true)
            }
            Label(L10n.offlineTitle, systemImage: "wifi.slash")
                .font(Tokens.Typography.subsection)
                .foregroundStyle(Tokens.Colors.label2)
            ActionButton(L10n.retry, size: .compact, busy: model.busy) { Task { await model.refreshAddress() } }
        }
        .padding(.horizontal, Tokens.Spacing.s6)
    }

    private func choose(_ p: ProfileSummary) {
        model.signInError = nil
        if let from = model.switchingFrom, from.userId == p.id {
            // the profile being switched from: back without a password
            model.cancelSwitch()
        } else if p.hasPassword {
            model.passwordFor = p
        } else {
            Task { await model.signIn(p, password: nil, deviceName: model.suggestedDeviceName) }
        }
    }
}

/// «Изменить адрес сервера»: the way back to the address screen once a
/// server is connected (its home address changed, or it is the wrong one).
struct ChangeServerAddressButton: View {
    var model: AppModel
    /// A quiet grey link (the profile picker's bottom), not the accent one.
    var quiet = false

    var body: some View {
        TextButton(title: L10n.changeServerAddress, font: quiet ? Tokens.Typography.callout : Tokens.Typography.body,
                   color: quiet ? Tokens.Colors.label2 : Tokens.Colors.accent) { model.changeServerAddress() }
            .disabled(model.busy)
    }
}
