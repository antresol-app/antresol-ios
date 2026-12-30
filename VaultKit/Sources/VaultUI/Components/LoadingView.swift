import SwiftUI

/// A centred spinner, announced as «Загрузка». `inline` is for a list or
/// the end of a page: a regular spinner of its own height, not the whole
/// space.
public struct LoadingView: View {
    var label: String
    /// The label appears under the spinner only after this long (a quick
    /// load stays a bare spinner, a slow one says what it waits for:
    /// «Открываем книгу»).
    var captionAfter: Duration?
    var color = Tokens.Colors.label2
    var inline = false
    @State private var late = false

    public init(label: String = L10n.loading) {
        self.label = label
    }

    init(inline: Bool) {
        label = L10n.loading
        self.inline = inline
    }

    init(label: String, captionAfter: Duration = .seconds(1), color: Color = Tokens.Colors.label2) {
        self.label = label
        self.captionAfter = captionAfter
        self.color = color
    }

    public var body: some View {
        VStack(spacing: Tokens.Spacing.s3) {
            ProgressView()
                .controlSize(inline ? .regular : .large)
                .tint(color)
            if late {
                Text(label)
                    .font(Tokens.Typography.body)
                    .foregroundStyle(color)
                    .transition(.opacity)
            }
        }
        .task {
            guard let captionAfter else { return }
            try? await Task.sleep(for: captionAfter)
            withAnimation { late = true }
        }
        .frame(maxWidth: .infinity, maxHeight: inline ? nil : .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }
}
