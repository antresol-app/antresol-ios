import SwiftUI
import VaultCore

/// The step-by-step choice of a way in a sheet (`WayPickerModel`): the
/// addon's own words for the title, the note, the rows and their badges;
/// «‹» goes back a step, ✕ closes.
struct WayPickerSheet: View {
    var picker: WayPickerModel
    var onClose: () -> Void

    var body: some View {
        SheetChrome(title: picker.title, subtitle: picker.subject.title, onCancel: onClose,
                    onBack: picker.canGoBack ? { picker.back() } : nil) {
            content
        }
        .task { await picker.start() }
        .accessibilityIdentifier("way-picker")
    }

    @ViewBuilder private var content: some View {
        if let step = picker.current, !picker.isGone {
            list(step)
        } else if let failure = picker.failure {
            if picker.isGone {
                EmptyStateView(systemImage: "exclamationmark.triangle", title: failure)
            } else {
                EmptyStateView(message: failure, retry: { Task { await picker.retry() } })
            }
        } else {
            LoadingView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// One grouped list, as the app's other sheets (Interface Language):
    /// the rows, then the addon's note and a failure as the footer under
    /// them, not as loose text floating above the list.
    private func list(_ step: WayStep) -> some View {
        List {
            Section {
                if step.rows.isEmpty {
                    Text(step.empty ?? L10n.wayNothing)
                        .foregroundStyle(Tokens.Colors.label2)
                } else {
                    ForEach(step.rows) { row in
                        Button { choose(row) } label: { WayRowView(row: row, busy: picker.running == row.ref) }
                            .disabled(picker.running != nil || picker.loading)
                    }
                }
            } footer: {
                if step.note != nil || picker.failure != nil {
                    VStack(alignment: .leading, spacing: Tokens.Spacing.s2) {
                        if let note = step.note {
                            Text(note)
                        }
                        if let failure = picker.failure {
                            Text(failure)
                                .foregroundStyle(Tokens.Colors.red)
                                .accessibilityIdentifier("way-picker-error")
                        }
                    }
                }
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        #endif
        .overlay { if picker.loading { LoadingView() } }
        .opacity(picker.loading ? Tokens.Opacity.disabled : 1)
    }

    private func choose(_ row: WayRow) {
        Task {
            switch await picker.choose(row) {
            case .played?, .done?: onClose()
            default: break
            }
        }
    }
}
