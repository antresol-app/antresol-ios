import SwiftUI
import VaultCore

/// «Язык интерфейса», a row of SettingsSheet's form with its choice in a menu:
/// «Автоматически» (by the profile's audio languages), Russian or English, the
/// current one shown in the row. Saved on the server for the profile (it follows
/// the profile to every device) and applied at once: the app is rebuilt in the
/// language.
struct UILanguageSection: View {
    @Bindable var model: AppModel
    @State private var saving = false

    /// "" automatic, then the languages in their own names.
    private var choices: [(value: String, title: String)] {
        [("", L10n.uiLanguageProfile), ("ru", L10n.languageRussianNative), ("en", L10n.languageEnglishNative)]
    }

    private var chosen: String { model.uiLanguage?.language ?? "" }

    var body: some View {
        Section {
            Picker(L10n.interfaceLanguageRow, selection: Binding(get: { chosen }, set: choose)) {
                ForEach(choices, id: \.value) { choice in
                    Text(verbatim: choice.title).tag(choice.value)
                }
            }
            .pickerStyle(.menu)
            .disabled(saving)
            .accessibilityIdentifier("settings-language")
        }
        .task { await model.refreshUILanguage() }
    }

    private func choose(_ value: String) {
        guard value != chosen, !saving else { return }
        saving = true
        Task {
            await model.setUILanguage(value)
            saving = false
        }
    }
}
