import SwiftUI
import VaultCore
#if os(iOS)
import UIKit
#endif

#if os(iOS)
/// The phone's full screen is its side: the button turns the window to
/// landscape (the picture over the whole screen), and back.
enum PhoneRotation {
    static var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    static func request(landscape: Bool) {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes where scene.activationState == .foregroundActive {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: landscape ? .landscapeRight : .portrait)) { _ in }
        }
    }
}
#endif

/// The controls on the upright picture (AVKit's inline player): ✕ on the
/// leading side and «Аудио и субтитры», AirPlay and Picture in Picture on
/// the trailing one at the top; play / pause in the middle; «Во весь экран»
/// at the bottom. LIVE and the programme's progress are in the info right under
/// the picture (`LiveBanner`), not here a second time. Shown on a tap, gone 3 s later while it plays (the film player's).
struct LiveVideoControls<RouteButton: View>: View {
    var state: LiveChromeState
    var actions: LiveActions
    var playing: Bool
    /// The play / pause circle (not while the channel starts or fails).
    var transport: Bool
    var togglePlay: () -> Void
    @ViewBuilder var routeButton: () -> RouteButton

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                LinearGradient(colors: [Tokens.Colors.scrim, .clear], startPoint: .top, endPoint: .bottom)
                Spacer(minLength: 0)
                LinearGradient(colors: [.clear, Tokens.Colors.scrim], startPoint: .top, endPoint: .bottom)
            }
            .allowsHitTesting(false)
            VStack(spacing: 0) {
                top
                Spacer(minLength: 0)
                bottom
            }
            .padding(.horizontal, Tokens.Spacing.s2)
            .padding(.vertical, Tokens.Spacing.s1)
            if transport {
                LiveTransport(playing: playing, action: togglePlay)
            }
        }
        .buttonStyle(.plain)
    }

    private var top: some View {
        HStack(spacing: Tokens.Spacing.s2) {
            Button(action: actions.close) { Image(systemName: "xmark").iconGlyph() }
                .mediaButtonStyle(.circle)
                .accessibilityLabel(L10n.closePlayer)
            Spacer(minLength: 0)
            GlassGroup(spacing: Tokens.Spacing.s1) {
                HStack(spacing: Tokens.Spacing.s2) {
                    LiveTracksMenu(tracks: state.tracks, chooseAudio: actions.chooseAudio,
                                   chooseSubtitle: actions.chooseSubtitle, chooseQuality: actions.chooseQuality,
                                   presented: actions.menuPresented)
                        .equatable()
                    routeButton()
                        .frame(width: Tokens.Control.minHit, height: Tokens.Control.minHit)
                        .glass(in: Circle())
                    if state.canPictureInPicture {
                        MediaCircleButton(systemImage: "pip.enter", label: L10n.pictureInPicture, action: actions.pictureInPicture)
                    }
                }
            }
        }
    }

    private var bottom: some View {
        HStack(spacing: Tokens.Spacing.s2) {
            Spacer(minLength: 0)
            LiveFullScreenButton(isFullScreen: false, action: actions.fullScreen)
        }
    }
}
