import SwiftUI

extension EnvironmentValues {
    /// Closes «Сейчас играет»; set by NowPlayingView for the lists in it.
    @Entry var closeNowPlaying: CloseNowPlaying?
}

/// The close action as an environment value: always equal, so setting it
/// on every update does not invalidate the lists that read it (a bare
/// closure is never equal to the previous one).
struct CloseNowPlaying: Equatable {
    var action: () -> Void
    func callAsFunction() { action() }
    static func == (_: Self, _: Self) -> Bool { true }
}

/// A list inside «Сейчас играет» (lyrics, queue): pulled down past its top
/// and let go, it closes the player, as the card's own swipe does — the
/// list owns the drag there, so the card's gesture never sees it.
struct PullDownToClose: ViewModifier {
    /// How far past the top the list must be pulled.
    static let threshold: CGFloat = 70

    @Environment(\.closeNowPlaying) private var close
    @State private var overscroll: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: CGFloat.self) { -($0.contentOffset.y + $0.contentInsets.top) } action: { _, pulled in
                overscroll = pulled
            }
            .onScrollPhaseChange { old, new in
                if old == .interacting, new != .interacting, overscroll > Self.threshold { close?() }
            }
    }
}

extension View {
    func pullDownToClose() -> some View { modifier(PullDownToClose()) }
}
