import SwiftUI
#if os(iOS)
import UIKit
#endif

/// iPadOS windowed apps: the window's close / minimise / full-screen
/// controls float in the top-leading corner over the app's content. A row
/// of the player's chrome reads how far it must start to clear them (0 in
/// full screen and on iPhone): the corner-adapted safe area
/// (`UIView.LayoutRegion.safeArea(cornerAdaptation:)`) of where the row is.
struct WindowControlsProbe: View {
    var onChange: (CGFloat) -> Void

    var body: some View {
        #if os(iOS)
        Probe(onChange: onChange).allowsHitTesting(false).accessibilityHidden(true)
        #else
        Color.clear
        #endif
    }

    #if os(iOS)
    private struct Probe: UIViewRepresentable {
        var onChange: (CGFloat) -> Void

        func makeUIView(context: Context) -> ProbeView {
            let v = ProbeView()
            v.isUserInteractionEnabled = false
            v.onChange = onChange
            return v
        }

        func updateUIView(_ v: ProbeView, context: Context) { v.onChange = onChange }
    }

    final class ProbeView: UIView {
        var onChange: ((CGFloat) -> Void)?
        private var last: CGFloat = -1

        override func layoutSubviews() {
            super.layoutSubviews()
            report()
        }

        override func safeAreaInsetsDidChange() {
            super.safeAreaInsetsDidChange()
            report()
        }

        private func report() {
            let adapted = layoutGuide(for: .safeArea(cornerAdaptation: .horizontal)).layoutFrame
            let plain = safeAreaLayoutGuide.layoutFrame
            let inset = max(0, adapted.minX - plain.minX)
            guard inset != last else { return }
            last = inset
            let call = onChange
            DispatchQueue.main.async { call?(inset) }
        }
    }
    #endif
}

/// A Mac window keeps its close / minimise / zoom buttons over a player
/// that covers it (the window's toolbar hides, MainView): the player's top
/// row starts under them. Full screen has none; nothing on iOS.
enum MacTitlebar {
    static func clearance(fullScreen: Bool) -> CGFloat {
        #if os(macOS)
        fullScreen ? 0 : Tokens.Control.titlebarHeight
        #else
        0
        #endif
    }
}

extension View {
    /// Starts the row clear of an iPad window's controls (see WindowControlsProbe).
    func clearsWindowControls(_ inset: Binding<CGFloat>) -> some View {
        padding(.leading, inset.wrappedValue)
            .background { WindowControlsProbe { inset.wrappedValue = $0 } }
    }
}
