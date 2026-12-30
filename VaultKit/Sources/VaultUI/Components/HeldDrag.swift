import SwiftUI

/// Whether a drag still has to let go of what it took hold of.
struct DragHold: Equatable {
    private(set) var held = false

    mutating func moved() { held = true }

    /// The finger lifted: the drag let go itself.
    mutating func ended() { held = false }

    /// The touch is over. True when `ended` never came (the system took the
    /// touch: Notification Center, Control Center, a call): let go now.
    mutating func over() -> Bool {
        defer { held = false }
        return held
    }
}

/// A drag that holds something from the first touch (a slider, a timeline).
/// SwiftUI calls no `onEnded` for a touch the system took, so `onCancel` is
/// called instead; one of the two always comes.
private struct HeldDrag: ViewModifier {
    var onChanged: (DragGesture.Value) -> Void
    var onEnded: (DragGesture.Value) -> Void
    var onCancel: () -> Void
    /// Resets on its own when the touch is over, however it went.
    @GestureState private var active = false
    @State private var hold = DragHold()

    func body(content: Content) -> some View {
        content
            .gesture(DragGesture(minimumDistance: 0)
                .updating($active) { _, on, _ in on = true }
                .onChanged {
                    hold.moved()
                    onChanged($0)
                }
                .onEnded {
                    hold.ended()
                    onEnded($0)
                })
            .onChange(of: active) { _, on in
                // a turn later: `onEnded` of the same touch comes first
                if !on { Task { @MainActor in letGo() } }
            }
            // taken off the screen under the finger
            .onDisappear { letGo() }
    }

    private func letGo() {
        if hold.over() { onCancel() }
    }
}

extension View {
    /// A drag from the first touch that always lets go: `onEnded` where the
    /// finger lifted, or `onCancel` when the system took the touch.
    func heldDrag(onChanged: @escaping (DragGesture.Value) -> Void, onEnded: @escaping (DragGesture.Value) -> Void,
                  onCancel: @escaping () -> Void) -> some View {
        modifier(HeldDrag(onChanged: onChanged, onEnded: onEnded, onCancel: onCancel))
    }
}
