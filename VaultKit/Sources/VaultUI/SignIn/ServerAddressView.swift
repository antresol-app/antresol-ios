import SwiftUI

/// «Адрес сервера»: the first screen on a new device. It says what the app
/// is and that it needs the user's own server, and links the support page
/// and the privacy policy (both shown before sign-in, App Review 2.1 / 5.1.1).
/// Servers found on the home network (Bonjour, `ServerBrowser`) are listed above the
/// field: a tap connects as if the address had been typed.
public struct ServerAddressView: View {
    @Bindable var model: AppModel
    @State private var address: String
    @State private var browser = ServerBrowser()
    /// Bonjour has had a few seconds without finding anything.
    @State private var searchSettled = false
    @FocusState private var focused: Bool

    public init(model: AppModel, address: String = "") {
        self.model = model
        _address = State(initialValue: address)
    }

    public var body: some View {
        FormScreen(back: model.canCancelAddress ? { Task { await model.retry() } } : nil, backDisabled: model.busy) {
            VStack(spacing: Tokens.Spacing.s3) {
                Text(L10n.serverAddress)
                    .font(Tokens.Typography.screenTitle)
                    .foregroundStyle(Tokens.Colors.label)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(L10n.serverIntro)
                    .font(Tokens.Typography.meta)
                    .foregroundStyle(Tokens.Colors.label2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.isLive { discovered }
            VStack(alignment: .leading, spacing: Tokens.Spacing.s2) {
                if model.isLive {
                    Text(L10n.orEnterAddress)
                        .font(Tokens.Typography.captionStrong)
                        .foregroundStyle(Tokens.Colors.label2)
                        .accessibilityAddTraits(.isHeader)
                }
                TextField(L10n.serverAddress, text: $address, prompt: Text(L10n.addressPlaceholder).foregroundStyle(Tokens.Colors.label3))
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif
                    .focused($focused)
                    .submitLabel(.go)
                    .onSubmit(connect)
                    .inputField()
                if let error = model.addressError {
                    Text(error)
                        .font(Tokens.Typography.caption)
                        .foregroundStyle(Tokens.Colors.red)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isStaticText)
                } else if AppModel.isInsecureRemote(address) {
                    InsecureAddressNote()
                }
            }
        } action: {
            ActionButton(L10n.connect, role: .accent, fill: true, busy: model.busy, action: connect)
                .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
        } footer: {
            // no server yet: the install page, then the policy, one per line
            VStack(spacing: 0) {
                if let url = model.installURL {
                    Text(L10n.noServerYet)
                        .font(Tokens.Typography.caption)
                        .foregroundStyle(Tokens.Colors.label2)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    TextLink(L10n.howToSetUpServer) { model.openLink(url) }
                }
                if let url = model.privacyPolicyURL {
                    TextLink(L10n.privacyPolicy) { model.openLink(url) }
                }
            }
        }
        .announces(model.addressError)
        .onAppear {
            focused = model.isLive
            if model.isLive { browser.start() }
        }
        .onDisappear { browser.stop() }
        .task {
            try? await Task.sleep(for: .seconds(5))
            searchSettled = true
        }
    }

    /// «В этой сети»: the servers found, or what the search says.
    private var discovered: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s2) {
            Text(L10n.serversOnNetwork)
                .font(Tokens.Typography.captionStrong)
                .foregroundStyle(Tokens.Colors.label2)
                .accessibilityAddTraits(.isHeader)
            if browser.servers.isEmpty {
                searchStatus
            } else {
                SurfaceGroup {
                    ForEach(Array(browser.servers.enumerated()), id: \.element.id) { index, server in
                        if index > 0 { RowSeparator().padding(.leading, Tokens.Spacing.s4) }
                        MenuRow(title: server.name, systemImage: "server.rack",
                                detail: [server.address, server.version].filter { !$0.isEmpty }.joined(separator: " · ")) {
                            address = server.baseURL.absoluteString
                            connect()
                        }
                        .disabled(model.busy)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var searchStatus: some View {
        Group {
            if browser.isDenied {
                Label(L10n.localNetworkOff, systemImage: "network.slash")
            } else if !searchSettled {
                Label { Text(L10n.lookingForServers) } icon: { ProgressView().controlSize(.small) }
            } else {
                Label(L10n.noServersFound, systemImage: "magnifyingglass")
            }
        }
        .font(Tokens.Typography.caption)
        .foregroundStyle(Tokens.Colors.label2)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func connect() {
        Task { await model.connect(address: address) }
    }
}

/// «Адрес без https вне домашней сети…» under an address field.
struct InsecureAddressNote: View {
    var body: some View {
        Label(L10n.insecureAddress, systemImage: "exclamationmark.triangle")
            .font(Tokens.Typography.caption)
            .foregroundStyle(Tokens.Colors.orange)
            .fixedSize(horizontal: false, vertical: true)
    }
}
