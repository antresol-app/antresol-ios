import SwiftUI
#if os(macOS)
import AppKit
#endif

/// The Mac window a player is in (`tracksMacFullScreen` fills it in), for
/// the full-screen button and a double click on the picture: they act on
/// that window, not on the key one (a sheet or a popover the player was
/// opened from is still key as it closes).
final class MacWindowHost {
    #if os(macOS)
    weak var window: NSWindow?
    #endif

    func toggleFullScreen() {
        #if os(macOS)
        (window ?? NSApp.keyWindow)?.toggleFullScreen(nil)
        #endif
    }
}

extension View {
    /// Keeps `isFullScreen` in step with the Mac window the player is in
    /// (the one that hosts the view): its state when the player appears (it
    /// may already be full screen), then that window's own transitions;
    /// `host` gets that window. Nothing on iOS.
    func tracksMacFullScreen(_ isFullScreen: Binding<Bool>, host: MacWindowHost? = nil) -> some View {
        #if os(macOS)
        modifier(MacFullScreenTracking(isFullScreen: isFullScreen, host: host))
        #else
        self
        #endif
    }
}

#if os(macOS)
private struct MacFullScreenTracking: ViewModifier {
    @Binding var isFullScreen: Bool
    var host: MacWindowHost?
    /// The window the player is in (nil until it is in one).
    @State private var window: NSWindow?

    func body(content: Content) -> some View {
        content
            // the player's own window, not the key one: a sheet or a popover the
            // player was opened from is a window too, and still key as it closes
            .background(HostWindowReader { found in
                window = found
                host?.window = found
                if let found { isFullScreen = found.styleMask.contains(.fullScreen) }
            })
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { note in
                if let window, note.object as? NSWindow === window { isFullScreen = true }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { note in
                if let window, note.object as? NSWindow === window { isFullScreen = false }
            }
    }
}

/// Reports the window that hosts this (invisible) view: when it moves into
/// one, and nil when it leaves. The report comes on the next turn of the
/// main queue: AppKit moves the view while SwiftUI is updating, and state
/// written inside that update may be dropped.
struct HostWindowReader: NSViewRepresentable {
    var onChange: (NSWindow?) -> Void

    func makeNSView(context: Context) -> Probe {
        let view = Probe()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: Probe, context: Context) {
        view.onChange = onChange
    }

    final class Probe: NSView {
        var onChange: (NSWindow?) -> Void = { _ in }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.onChange(self.window)
            }
        }
    }
}
#endif
