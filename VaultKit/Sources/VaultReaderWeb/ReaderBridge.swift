import Foundation
import os
import VaultCore
import WebKit

/// The bundle's messages (`webkit.messageHandlers.vault`) to Swift. The
/// user content controller keeps its handlers strongly; `ReaderWebHost`
/// removes the bridge when it goes away.
public final class ReaderBridge: NSObject, WKScriptMessageHandler {
    public static let name = "vault"

    public var onMessage: (ReaderMessage) -> Void
    private let log = Logger(subsystem: AppIdentifiers.logSubsystem, category: "reader")

    public init(onMessage: @escaping (ReaderMessage) -> Void = { _ in }) {
        self.onMessage = onMessage
    }

    public func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        // only the bundle's page speaks; a book's section frame never does
        guard message.name == Self.name, message.frameInfo.isMainFrame else { return }
        do {
            onMessage(try ReaderMessage(body: message.body))
        } catch {
            log.error("reader message not understood: \(String(describing: error), privacy: .public)")
        }
    }
}

/// Calls into the bundle's `window.vault` in a web view.
public final class WebReaderControl: ReaderControl {
    private weak var webView: WKWebView?
    private let log = Logger(subsystem: AppIdentifiers.logSubsystem, category: "reader")

    public init(webView: WKWebView) {
        self.webView = webView
    }

    public func send(_ call: ReaderCall) {
        guard let webView else { return }
        var arguments: [String: Any] = [:]
        if let arg = call.argument { arguments["arg"] = arg }
        let log = log
        webView.callAsyncJavaScript(call.script, arguments: arguments, in: nil, in: .page) { result in
            if case .failure(let error) = result {
                log.error("reader call failed: \(String(describing: error), privacy: .public)")
            }
        }
    }
}
