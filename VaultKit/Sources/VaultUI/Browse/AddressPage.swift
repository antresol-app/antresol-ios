import SwiftUI
import VaultCore

/// «Адрес вне дома», a page SettingsSheet pushes: a second address of the
/// same server (checked by its serverId), saved with `AppModel.addAddress`;
/// a saved one goes back to the settings.
struct AddressPage: View {
    @Bindable var model: AppModel
    @State private var address = ""
    @State private var saving = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section {
                TextField(L10n.serverAddress, text: $address, prompt: Text(verbatim: "https://"))
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif
                    .onSubmit { Task { await save() } }
            }
            if let error = model.addressError {
                Section { Text(error).font(Tokens.Typography.caption).foregroundStyle(Tokens.Colors.red) }
            } else if AppModel.isInsecureRemote(address) {
                Section { InsecureAddressNote() }
            }
            if let account = model.account, !account.addresses.isEmpty {
                Section {
                    ForEach(account.addresses, id: \.self) { url in
                        Label(url.absoluteString, systemImage: "checkmark.circle")
                            .font(Tokens.Typography.caption)
                            .foregroundStyle(Tokens.Colors.label2)
                    }
                }
            }
        }
        .navigationTitle(L10n.addressAwayTitle)
        .inlineTitle()
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if saving {
                    ProgressView()
                } else {
                    SheetConfirmButton(label: L10n.save) { Task { await save() } }
                        .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .announces(model.addressError)
        .onAppear { model.addressError = nil }
    }

    /// What the settings row says: the away address's host, or that none is set. The first
    /// address of the account is the one it was connected with (at home); the later ones are away.
    static func awayValue(_ addresses: [URL]) -> String {
        guard addresses.count > 1, let away = addresses.last else { return L10n.addressAwayNone }
        return away.host(percentEncoded: false) ?? away.absoluteString
    }

    private func save() async {
        saving = true
        defer { saving = false }
        await model.addAddress(address)
        if model.addressError == nil { dismiss() }
    }
}
