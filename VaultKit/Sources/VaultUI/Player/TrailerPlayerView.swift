import AVKit
import SwiftUI
import WebKit

/// The trailer full screen (`TrailerPlayer`): its name under a spinner while
/// the server gets it ready, then the system player; the site's embedded
/// player for a trailer the server does not play; the error with
/// «Повторить». ✕ (and Escape on the Mac) closes it.
struct TrailerPlayerView: View {
    var player: TrailerPlayer
    @State private var isFullScreen = false
    /// How far the ✕ starts to clear an iPad window's controls.
    @State private var windowControls: CGFloat = 0

    var body: some View {
        ZStack {
            Tokens.Colors.stage.ignoresSafeArea()
            switch player.state {
            case .loading:
                LoadingView(label: player.title, captionAfter: .zero, color: Tokens.Colors.label2)
                    .accessibilityIdentifier("trailer-loading")
            case .playing:
                TrailerVideoView(player: player.player)
                    .ignoresSafeArea()
                    .accessibilityIdentifier("trailer-video")
            case .embedded(let url):
                TrailerEmbedView(url: url, origin: TrailerPlayer.embedOrigin)
                    .ignoresSafeArea(edges: .bottom)
                    .accessibilityIdentifier("trailer-embed")
            case .failed(let message):
                PlayerErrorPanel(detail: message, onRetry: { player.retry() }, onClose: { player.close() })
                    .padding(Tokens.Spacing.gutter)
                    .accessibilityIdentifier("trailer-error")
            }
        }
        .overlay(alignment: .topLeading) {
            // the error panel has its own ✕
            if !isFailed {
                HStack(spacing: 0) {
                    Button { player.close() } label: { Image(systemName: "xmark").iconGlyph() }
                        .mediaButtonStyle(.circle)
                        .accessibilityLabel(L10n.closePlayer)
                        .accessibilityIdentifier("trailer-close")
                    Spacer(minLength: 0)
                }
                // an iPad window's own controls sit in the top-leading corner
                .clearsWindowControls($windowControls)
                .padding(.horizontal, Tokens.Spacing.gutter)
                // under a Mac window's own buttons
                .padding(.top, Tokens.Spacing.s3 + MacTitlebar.clearance(fullScreen: isFullScreen))
            }
        }
        // a swipe down closes it as ✕ does
        .swipeDownToClose { player.close() }
        .preferredColorScheme(.dark)
        #if os(macOS)
        .onExitCommand { player.close() }
        #endif
        .tracksMacFullScreen($isFullScreen)
        .task { if player.state == .loading { player.start() } }
    }

    private var isFailed: Bool {
        if case .failed = player.state { return true }
        return false
    }
}

/// A trailer the server plays, in the system player with its own controls:
/// a tap shows play / pause, the scrubber with the time, skip, mute, AirPlay
/// and picture in picture, and they hide by themselves. SwiftUI's
/// `VideoPlayer` showed none of them on iOS 26 (only our ✕ was left over the
/// picture), so the player's own view controller is used on iOS; the Mac
/// keeps `VideoPlayer` (an AVPlayerView with its controls).
struct TrailerVideoView {
    var player: AVPlayer
}

#if os(iOS)
extension TrailerVideoView: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.showsPlaybackControls = true
        controller.allowsPictureInPicturePlayback = true
        controller.videoGravity = .resizeAspect
        controller.view.backgroundColor = .clear
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        if controller.player !== player { controller.player = player }
    }
}
#else
extension TrailerVideoView: View {
    var body: some View { VideoPlayer(player: player) }
}
#endif

/// The site's privacy-enhanced embedded player in a web view. The page is
/// our own HTML on an https origin, so the player's request carries a
/// referrer (the site refuses embeds without one: player error 153). Video
/// plays inline at once; a link out of the player opens in the browser.
struct TrailerEmbedView {
    var url: URL
    var origin: String

    /// The page around the player: black, the player filling it.
    static func page(_ url: URL) -> String {
        let src = url.absoluteString
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
        return """
        <!doctype html><html><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
        <meta name="referrer" content="strict-origin-when-cross-origin">
        <style>html,body{margin:0;height:100%;background:#000;overflow:hidden}
        iframe{position:fixed;inset:0;width:100%;height:100%;border:0}</style></head>
        <body><iframe src="\(src)" allow="autoplay; encrypted-media; picture-in-picture; fullscreen"
        allowfullscreen referrerpolicy="strict-origin-when-cross-origin"></iframe></body></html>
        """
    }

    func makeWebView(coordinator: Coordinator) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.mediaTypesRequiringUserActionForPlayback = []
        config.websiteDataStore = .nonPersistent()
        #if os(iOS)
        config.allowsInlineMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = true
        #endif
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = coordinator
        web.uiDelegate = coordinator
        #if os(iOS)
        web.isOpaque = false
        web.backgroundColor = .black
        web.scrollView.backgroundColor = .black
        web.scrollView.isScrollEnabled = false
        #else
        web.underPageBackgroundColor = .black
        #endif
        web.loadHTMLString(Self.page(url), baseURL: URL(string: origin + "/"))
        return web
    }

    func makeCoordinator() -> Coordinator { Coordinator(origin: origin) }

    /// What a navigation of the web view comes to.
    enum Navigation: Equatable {
        case allow
        /// Not here: the browser opens it.
        case outside(URL)
        case cancel
    }

    /// The player's frame loads freely; the page itself never leaves. In the
    /// main frame only the page's own document loads (`origin` + "/", the
    /// base URL of `loadHTMLString`, which is not a link's navigation), and
    /// only once: `loaded` says it already has, so a script's move to it
    /// (`top.location`, a reload) is not taken for that first load; a tap
    /// on the site's logo or title opens the browser instead. The origin is
    /// the app's identifier written as a host (the site asks for that), and
    /// such a host may exist on the internet: the URL's parts are compared,
    /// so neither a longer host that starts the same nor a page of that host
    /// loads in here, and a link to that host goes nowhere.
    static func navigation(to url: URL?, mainFrame: Bool, link: Bool, origin: String, loaded: Bool = false) -> Navigation {
        guard mainFrame, let url, url.scheme?.lowercased() != "about" else { return .allow }
        guard let own = URLComponents(string: origin), let c = URLComponents(url: url, resolvingAgainstBaseURL: true),
              c.scheme?.lowercased() == own.scheme?.lowercased(), let host = c.host?.lowercased(), host == own.host?.lowercased(),
              c.port == own.port, c.user == nil, c.password == nil else { return .outside(url) }
        let page = (c.path.isEmpty || c.path == "/") && c.query == nil
        return page && !link && !loaded ? .allow : .cancel
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        let origin: String
        /// The page's own document was let in (it loads once).
        private var loaded = false

        init(origin: String) { self.origin = origin }

        /// What a navigation comes to; the page's own document is allowed once.
        func decide(_ url: URL?, mainFrame: Bool, link: Bool) -> Navigation {
            let decision = TrailerEmbedView.navigation(to: url, mainFrame: mainFrame, link: link, origin: origin, loaded: loaded)
            if decision == .allow, mainFrame, url?.scheme?.lowercased() != "about" { loaded = true }
            return decision
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            switch decide(action.request.url, mainFrame: action.targetFrame?.isMainFrame ?? true, link: action.navigationType != .other) {
            case .allow:
                decisionHandler(.allow)
            case .outside(let url):
                openOutside(url)
                decisionHandler(.cancel)
            case .cancel:
                decisionHandler(.cancel)
            }
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = action.request.url { openOutside(url) }
            return nil
        }

        private func openOutside(_ url: URL) {
            guard url.scheme == "https" else { return }
            #if os(iOS)
            UIApplication.shared.open(url)
            #else
            NSWorkspace.shared.open(url)
            #endif
        }
    }
}

#if os(iOS)
extension TrailerEmbedView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView { makeWebView(coordinator: context.coordinator) }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
#else
extension TrailerEmbedView: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView { makeWebView(coordinator: context.coordinator) }
    func updateNSView(_ view: WKWebView, context: Context) {}
}
#endif
