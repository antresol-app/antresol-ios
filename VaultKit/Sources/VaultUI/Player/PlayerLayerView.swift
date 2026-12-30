import AVKit
import Observation
import SwiftUI

/// Picture in Picture for the player's layer. iOS starts it by itself when
/// the app goes home (`canStartPictureInPictureAutomaticallyFromInline`);
/// the Mac chrome's button calls `toggle()`. Coming back to the app on iOS
/// ends it (`returnedToApp`), and the player, which never left the screen,
/// carries on where PiP was.
@MainActor @Observable
public final class PictureInPicture: NSObject, AVPictureInPictureControllerDelegate {
    public private(set) var isPossible = false
    public private(set) var isActive = false
    @ObservationIgnored private var controller: AVPictureInPictureController?
    @ObservationIgnored private var possibleObservation: NSKeyValueObservation?
    @ObservationIgnored private weak var layer: AVPlayerLayer?
    /// PiP ended with «back to the app»: show the chrome again.
    @ObservationIgnored var onRestore: (@MainActor () -> Void)?
    /// Ends PiP (tests record the call instead).
    @ObservationIgnored lazy var endPictureInPicture: @MainActor () -> Void = { [weak self] in
        self?.controller?.stopPictureInPicture()
    }

    /// The player whose layer PiP shows (the live player's picture on
    /// screen while another starts under it); nil: any layer offered.
    @ObservationIgnored private weak var followed: AVPlayer?
    @ObservationIgnored private var offered: [WeakLayer] = []

    private struct WeakLayer { weak var layer: AVPlayerLayer? }

    /// A layer view's layer (on creation and on every update): PiP takes
    /// it when it shows the followed player, or when none is followed.
    func offer(_ layer: AVPlayerLayer) {
        offered.removeAll { $0.layer == nil || $0.layer === layer }
        offered.append(WeakLayer(layer: layer))
        if followed == nil || layer.player === followed { attach(layer) }
    }

    /// PiP follows `player`'s layer from now on (the live player after a zap).
    func follow(_ player: AVPlayer?) {
        followed = player
        guard let player, let layer = offered.lazy.compactMap(\.layer).first(where: { $0.player === player }) else { return }
        attach(layer)
    }

    /// Called by the layer view once its `AVPlayerLayer` exists.
    func attach(_ layer: AVPlayerLayer) {
        guard self.layer !== layer, AVPictureInPictureController.isPictureInPictureSupported() else { return }
        self.layer = layer
        let c = AVPictureInPictureController(contentSource: .init(playerLayer: layer))
        #if os(iOS)
        c.canStartPictureInPictureAutomaticallyFromInline = true
        #endif
        c.delegate = self
        possibleObservation = c.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { @Sendable [weak self] c, _ in
            let possible = c.isPictureInPicturePossible
            Task { @MainActor in self?.isPossible = possible }
        }
        controller = c
    }

    public func toggle() {
        guard let controller else { return }
        if controller.isPictureInPictureActive {
            controller.stopPictureInPicture()
        } else {
            controller.startPictureInPicture()
        }
    }

    /// Coming back to the app while PiP shows the player: PiP ends and the
    /// video returns to the player on screen (position and play state kept).
    nonisolated static func endsOnReturn(pipActive: Bool, playerOpen: Bool) -> Bool {
        pipActive && playerOpen
    }

    /// The scene became active again (iOS: on the Mac PiP is a choice the
    /// user makes with the button and keeps while switching apps).
    func returnedToApp(playerOpen: Bool) {
        guard Self.endsOnReturn(pipActive: isActive, playerOpen: playerOpen) else { return }
        endPictureInPicture()
    }

    /// Ends PiP and drops the callbacks (the restore closure captures the
    /// player view, which holds the controller: kept, it would never be freed).
    func stop() {
        onRestore = nil
        if controller?.isPictureInPictureActive == true { controller?.stopPictureInPicture() }
    }

    public nonisolated func pictureInPictureControllerWillStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        MainActor.assumeIsolated { isActive = true }
    }

    public nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        MainActor.assumeIsolated { isActive = false }
    }

    public nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                                       restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        MainActor.assumeIsolated { onRestore?() }
        completionHandler(true)
    }
}

/// The picture: an `AVPlayerLayer` for the engine's player, handed to PiP.
/// The live player stacks two while a channel starts under the held one:
/// PiP stays on the one it follows (`PictureInPicture.follow`), and the new
/// one tells when it has a frame to show (`onReadyForDisplay`).
public struct PlayerLayerView {
    var player: AVPlayer?
    var pip: PictureInPicture
    var onReadyForDisplay: (@MainActor () -> Void)?

    public init(player: AVPlayer?, pip: PictureInPicture, onReadyForDisplay: (@MainActor () -> Void)? = nil) {
        self.player = player
        self.pip = pip
        self.onReadyForDisplay = onReadyForDisplay
    }

    /// Tells `onReadyForDisplay` once the layer has a frame (now, if it has).
    @MainActor
    fileprivate func watchReady(_ host: PlayerLayerHost) {
        host.onReady = onReadyForDisplay
        guard host.readyObservation == nil else {
            if host.playerLayer.isReadyForDisplay { host.onReady?() }
            return
        }
        host.readyObservation = host.playerLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { @Sendable [weak host] layer, _ in
            guard layer.isReadyForDisplay else { return }
            Task { @MainActor in host?.onReady?() }
        }
    }
}

#if os(iOS)
final class PlayerLayerHost: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    var readyObservation: NSKeyValueObservation?
    var onReady: (@MainActor () -> Void)?
}

extension PlayerLayerView: UIViewRepresentable {
    public func makeUIView(context: Context) -> UIView {
        let view = PlayerLayerHost()
        view.backgroundColor = .black
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        pip.offer(view.playerLayer)
        watchReady(view)
        return view
    }

    public func updateUIView(_ view: UIView, context: Context) {
        guard let host = view as? PlayerLayerHost else { return }
        if host.playerLayer.player !== player { host.playerLayer.player = player }
        pip.offer(host.playerLayer)
        watchReady(host)
    }
}
#else
final class PlayerLayerHost: NSView {
    let playerLayer = AVPlayerLayer()
    var readyObservation: NSKeyValueObservation?
    var onReady: (@MainActor () -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer = playerLayer
        playerLayer.backgroundColor = NSColor.black.cgColor
        playerLayer.videoGravity = .resizeAspect
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

extension PlayerLayerView: NSViewRepresentable {
    public func makeNSView(context: Context) -> NSView {
        let view = PlayerLayerHost()
        view.playerLayer.player = player
        pip.offer(view.playerLayer)
        watchReady(view)
        return view
    }

    public func updateNSView(_ view: NSView, context: Context) {
        guard let host = view as? PlayerLayerHost else { return }
        if host.playerLayer.player !== player { host.playerLayer.player = player }
        pip.offer(host.playerLayer)
        watchReady(host)
    }
}
#endif
