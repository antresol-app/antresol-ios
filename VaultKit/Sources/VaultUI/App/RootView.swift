import SwiftUI
import VaultCore

/// The window's content: one screen per `AppModel.Phase`.
public struct RootView: View {
    @Bindable var model: AppModel
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        ZStack {
            Tokens.Colors.bg.ignoresSafeArea()
            content
                // a new interface language: every screen built anew in it
                .id(model.uiLanguageVersion)
        }
        // dates and numbers in the interface language, by the device's region and clock (12 or 24 hours)
        .environment(\.locale, L10n.locale)
        .overlay(alignment: .top) {
            // the brand mark above the error screen, like the web's Auth pages
            // (the sign-in forms draw their own, FormScreen)
            if showsLogo {
                LogoMark(size: Tokens.Control.logoSize)
                    .padding(.top, Tokens.Spacing.s6)
            }
        }
        .preferredColorScheme(.dark)
        .tint(Tokens.Colors.accent)
        .environment(\.apiClient, model.api)
        .onOpenURL { model.open(widget: $0) }
        .task {
            let open = openURL
            model.openURL = { open($0) }
            await model.start()
        }
        .onChange(of: model.phase) { _, phase in
            // a new sign-in (resetBrowse closed the previous profile's stream)
            if phase == .main, model.isLive { model.startEvents() }
        }
        // `initial`: a window that is active from its first frame is on screen too
        .onChange(of: scenePhase, initial: true) { _, phase in
            switch phase {
            case .active:
                Task { await model.windowBecameActive() }
            case .background:
                Task { await model.windowWentBackground() }
            default:
                break
            }
        }
    }

    @ViewBuilder private var content: some View {
        #if DEBUG
        if model.demo?.route == "components" {
            ComponentsCatalog()
        } else if model.demo?.route == "together-ui" {
            #if os(iOS)
            TogetherHarness()
            #endif
        } else {
            phaseContent
        }
        #else
        phaseContent
        #endif
    }

    @ViewBuilder private var phaseContent: some View {
        switch model.phase {
        case .launching:
            LoadingView()
        case .address:
            ServerAddressView(model: model)
        case .profiles:
            ProfilePickerView(model: model)
        case .main:
            MainView(model: model)
        case .offline:
            OfflineHomeView(model: model, blocked: nil)
        case .failed(let message):
            // the old address may now answer as something else (404, HTML)
            VStack(spacing: Tokens.Spacing.s5) {
                EmptyStateView(message: message) { Task { await model.retry() } }
                ChangeServerAddressButton(model: model)
            }
        case .blocked(let message):
            OfflineHomeView(model: model, blocked: message)
        }
    }

    /// The error screen; the sign-in forms and the offline home have their own header.
    private var showsLogo: Bool {
        #if DEBUG
        if model.demo?.route == "components" || model.demo?.route == "together-ui" { return false }
        #endif
        if case .failed = model.phase { return true }
        return false
    }
}
