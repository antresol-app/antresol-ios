import SwiftUI

/// «Кэш · 85 МБ» and the red «Очистить кэш» (iOS Settings' storage rows): what the app keeps to open
/// screens at once and offline (the server's answers, covers); downloads are not in it and stay.
struct CacheSection: View {
    /// nil while counted.
    var bytes: Int64?
    /// After «Очистить кэш?» is confirmed.
    var onClear: () -> Void
    @State private var confirming = false

    var body: some View {
        Section {
            LabeledContent {
                Text(bytes.map(L10n.fileSize) ?? "").monospacedDigit()
            } label: {
                Text(L10n.cacheRow).foregroundStyle(Tokens.Colors.label)
            }
            .accessibilityIdentifier("settings-cache")
            Button(L10n.clearCache, role: .destructive) { confirming = true }
                .disabled(bytes == 0)
                .accessibilityIdentifier("settings-clear-cache")
                // on the row: iOS 26 points its popover at it
                .confirmationDialog(L10n.clearCacheQuestion, isPresented: $confirming, titleVisibility: .visible) {
                    Button(L10n.clearCache, role: .destructive, action: onClear)
                    Button(L10n.cancel, role: .cancel) {}
                } message: {
                    Text(L10n.clearCacheMessage)
                }
        }
    }
}
