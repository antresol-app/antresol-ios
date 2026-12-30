import SwiftUI

/// Where the swipe is: shared by the part that moves (the whole player) and
/// the part that takes the finger (all of it, or only the picture where a
/// list under it scrolls: the upright live player).
@MainActor @Observable
final class SwipeDown {
    var drag: CGFloat = 0
    /// The drag started downward (decided by its first movement).
    var down: Bool?
    /// The safe area around the player's frame (the status bar, the home indicator).
    var insets = EdgeInsets()

    /// The touch is over. True when the swipe itself never ended (the system
    /// took the touch: Notification Center, Control Center, a call) and the
    /// player has to spring back.
    func cancelled() -> Bool {
        guard down != nil else { return false }
        down = nil
        return drag > 0
    }
}

/// The player's card: the whole screen, not its frame, which is the safe
/// area's rectangle. Clipped to the frame, the picture and its black stage
/// (both bleed under the bars) left the bars' bands to the app under the cover.
private nonisolated struct ScreenCard: Shape {
    var insets: EdgeInsets
    var radius: CGFloat

    var animatableData: CGFloat {
        get { radius }
        set { radius = newValue }
    }

    func path(in frame: CGRect) -> Path {
        let screen = CGRect(x: frame.minX - insets.leading, y: frame.minY - insets.top,
                            width: frame.width + insets.leading + insets.trailing,
                            height: frame.height + insets.top + insets.bottom)
        return RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: screen)
    }
}

/// The player following the swipe: lower, smaller, rounded.
struct SwipeDownMotion: ViewModifier {
    var state: SwipeDown

    func body(content: Content) -> some View {
        #if os(iOS)
        let progress = min(max(state.drag, 0) / Tokens.Control.playerDismissTravel, 1)
        let scale = 1 - (1 - Tokens.Control.playerDismissScale) * progress
        let card = ScreenCard(insets: state.insets, radius: progress > 0 ? Tokens.Radius.card * 2 : 0)
        content
            // the bars' insets as they are at rest: once the player is moved and
            // scaled, what bleeds under the bars (`ignoresSafeArea`) has none left to
            // use, so the stage is drawn here, over the whole card
            .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { if state.drag == 0 { state.insets = $0 } }
            .background { card.fill(Tokens.Colors.stage) }
            .clipShape(card)
            .scaleEffect(scale, anchor: .center)
            .offset(y: max(state.drag, 0))
        #else
        content
        #endif
    }
}

/// The swipe itself, on the part that takes it.
struct SwipeDownGesture: ViewModifier {
    var state: SwipeDown
    var enabled: Bool
    var onClose: () -> Void
    /// Resets on its own when the touch is over, however it went.
    @GestureState private var swiping = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        #if os(iOS)
        content.simultaneousGesture(
            DragGesture(minimumDistance: Tokens.Spacing.s5)
                .updating($swiping) { _, on, _ in on = true }
                .onChanged { v in
                    guard enabled else { return }
                    if state.down == nil { state.down = NowPlayingDismiss.starts(v.translation) }
                    guard state.down == true else { return }
                    state.drag = NowPlayingDismiss.offset(v.translation)
                }
                .onEnded { v in
                    defer { state.down = nil }
                    guard state.down == true else { return }
                    if enabled, NowPlayingDismiss.closes(translation: v.translation, predictedEnd: v.predictedEndTranslation) {
                        onClose()
                    } else {
                        springBack()
                    }
                }
        )
        .onChange(of: swiping) { _, on in
            guard !on else { return }
            // a turn later: `onEnded` of the same touch comes first
            Task { @MainActor in if state.cancelled() { springBack() } }
        }
        #else
        content
        #endif
    }

    private func springBack() {
        Motion.run(NowPlayingDismiss.settle, reduce: reduceMotion) { state.drag = 0 }
    }
}

/// A full-screen player (a film or an episode, a channel, a trailer) closed
/// by a swipe down, as the TV app's: the picture follows the finger, shrinks
/// a little and rounds its corners, the app shows through behind it; let go
/// far or fast enough and it closes the way ✕ does (the progress is saved by
/// `onClose`), else it springs back. The direction is the first movement's
/// (`NowPlayingDismiss`): a drag that starts sideways (the scrubber, a seek)
/// never moves the player; `enabled` is off while a control holds the
/// finger (scrubbing, a side panel that scrolls). The Mac has no swipe.
/// Both on one view (the film and the trailer players: the whole screen takes the swipe).
struct SwipeDownToClose: ViewModifier {
    var enabled: Bool
    var onClose: () -> Void
    @State private var state = SwipeDown()

    func body(content: Content) -> some View {
        content
            .modifier(SwipeDownMotion(state: state))
            .modifier(SwipeDownGesture(state: state, enabled: enabled, onClose: onClose))
    }
}

extension View {
    func swipeDownToClose(enabled: Bool = true, onClose: @escaping () -> Void) -> some View {
        modifier(SwipeDownToClose(enabled: enabled, onClose: onClose))
    }
}
