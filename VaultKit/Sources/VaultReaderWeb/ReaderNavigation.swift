import Foundation
import os
import VaultCore
import WebKit

/// Where the reader's web view may go.
public enum ReaderNavigationDecision: Equatable, Sendable {
    case allow
    case cancel
    /// A book's link to the web or mail: the system opens it, the reader stays.
    case openExternally(URL)

    /// The page stays the bundle (`vault-reader://app`). Section frames may
    /// load foliate's `blob:`/`about:` documents. A book's http(s) or mailto
    /// link opens in the system browser or mail app (the web reader opens a
    /// new tab) when the reader tapped it (`userInitiated`; a redirect, a
    /// `<meta refresh>` or a script asking for one is cancelled); everything
    /// else is cancelled.
    public static func decide(url: URL?, mainFrame: Bool, userInitiated: Bool = true) -> ReaderNavigationDecision {
        guard let url, let scheme = url.scheme?.lowercased() else { return .cancel }
        switch scheme {
        case ReaderSchemeHandler.scheme:
            return url.host() == "app" ? .allow : .cancel
        case "blob", "about", "data":
            return mainFrame ? .cancel : .allow
        case "http", "https", "mailto":
            return userInitiated ? .openExternally(url) : .cancel
        default:
            return .cancel
        }
    }
}

/// The web view's navigation and UI delegate: enforces the decision above,
/// sends `window.open` (foliate's external links) to the same rule, and
/// reports a crashed web content process (iOS jettisons it in the background).
public final class ReaderNavigation: NSObject, WKNavigationDelegate, WKUIDelegate {
    public var onExternalLink: (URL) -> Void = { _ in }
    public var onProcessTerminated: () -> Void = {}
    private let log = Logger(subsystem: AppIdentifiers.logSubsystem, category: "reader")

    public func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        let mainFrame = navigationAction.targetFrame?.isMainFrame ?? true
        let tapped = navigationAction.navigationType == .linkActivated
        switch ReaderNavigationDecision.decide(url: navigationAction.request.url, mainFrame: mainFrame, userInitiated: tapped) {
        case .allow:
            return .allow
        case .cancel:
            log.info("reader navigation cancelled")
            return .cancel
        case .openExternally(let url):
            onExternalLink(url)
            return .cancel
        }
    }

    public func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction,
                        windowFeatures: WKWindowFeatures) -> WKWebView? {
        if case .openExternally(let url) = ReaderNavigationDecision.decide(url: navigationAction.request.url, mainFrame: true) {
            onExternalLink(url)
        }
        return nil
    }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        log.error("reader web content process terminated: reloading")
        onProcessTerminated()
    }
}
