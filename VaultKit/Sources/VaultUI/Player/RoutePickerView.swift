import AVKit
import SwiftUI

/// What the AirPlay list puts first: speakers (HomePod) for music and
/// audiobooks, TVs for video.
enum RouteStyle: Sendable {
    case audio, video

    var prioritizesVideoDevices: Bool { self == .video }
}

/// The AirPlay button. `AVRoutePickerView` is created only here, in
/// `make…View`. The Mac routes the given player; iOS routes the app's
/// audio session.
struct RoutePickerView {
    var player: AVPlayer?
    var style: RouteStyle = .video
}

#if os(iOS)
extension RoutePickerView: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = style.prioritizesVideoDevices
        picker.tintColor = UIColor(Tokens.Colors.label)
        picker.activeTintColor = UIColor(Tokens.Colors.accent)
        picker.accessibilityLabel = "AirPlay"
        return picker
    }

    func updateUIView(_ picker: AVRoutePickerView, context: Context) {
        let prioritizes = style.prioritizesVideoDevices
        if picker.prioritizesVideoDevices != prioritizes { picker.prioritizesVideoDevices = prioritizes }
    }
}
#else
extension RoutePickerView: NSViewRepresentable {
    func makeNSView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.isRoutePickerButtonBordered = false
        picker.player = player
        picker.setRoutePickerButtonColor(NSColor(Tokens.Colors.label), for: .normal)
        picker.setRoutePickerButtonColor(NSColor(Tokens.Colors.accent), for: .active)
        picker.setAccessibilityLabel("AirPlay")
        return picker
    }

    func updateNSView(_ picker: AVRoutePickerView, context: Context) {
        if picker.player !== player { picker.player = player }
    }
}
#endif
