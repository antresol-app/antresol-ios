import SwiftUI
import VaultCore
import WebKit

/// The reader bundle in a WKWebView: the `vault-reader` scheme handler serves
/// the bundle and the book, the bridge carries the bundle's messages, and
/// `control` calls into it. Used by `EpubReaderView` and the WKWebView tests.
public final class ReaderWebHost {
    public let webView: WKWebView
    public let control: WebReaderControl
    public let schemeHandler: ReaderSchemeHandler
    public let navigation = ReaderNavigation()
    private let bridge: ReaderBridge

    /// The bundle's messages.
    public var onMessage: (ReaderMessage) -> Void {
        get { bridge.onMessage }
        set { bridge.onMessage = newValue }
    }

    /// `language` ("ru" / "en"): the app's interface language. The bundle words
    /// its one label (a chapter without a title) by the web view's own
    /// languages, which are the system's, so they are set to it.
    public init(source: BookSource, language: String? = nil) {
        let config = WKWebViewConfiguration()
        schemeHandler = ReaderSchemeHandler(source: source)
        config.setURLSchemeHandler(schemeHandler, forURLScheme: ReaderSchemeHandler.scheme)
        bridge = ReaderBridge()
        config.userContentController.add(bridge, name: ReaderBridge.name)
        if let script = Self.languageScript(language) {
            config.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        }
        // the book is local: nothing to fetch from the network, and no data store to keep
        config.websiteDataStore = .nonPersistent()
        config.suppressesIncrementalRendering = true
        #if os(iOS)
        config.allowsInlineMediaPlayback = true
        #endif
        webView = WKWebView(frame: .zero, configuration: config)
        control = WebReaderControl(webView: webView)
        #if os(iOS)
        webView.isOpaque = false
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        #endif
        webView.allowsBackForwardNavigationGestures = false
        webView.navigationDelegate = navigation
        webView.uiDelegate = navigation
        // a crashed page comes back: the bundle posts `ready` again and the
        // reader reopens the book where it is now
        navigation.onProcessTerminated = { [weak self] in self?.load() }
    }

    /// The script that makes the page's `navigator` report `language` first;
    /// nil for anything but a plain two-letter code.
    public static func languageScript(_ language: String?) -> String? {
        guard let language, language.count == 2, language.allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }
        let tag = language.lowercased()
        return "Object.defineProperty(navigator,'languages',{get:function(){return ['\(tag)']},configurable:true});"
            + "Object.defineProperty(navigator,'language',{get:function(){return '\(tag)'},configurable:true});"
    }

    /// Loads the bundle (it posts `ready` when `window.vault` is there).
    public func load() {
        webView.load(URLRequest(url: ReaderSchemeHandler.indexURL))
    }

    /// Sets the colour shown before the book draws (the theme's page).
    public func setBackground(_ color: Color) {
        #if os(iOS)
        webView.backgroundColor = UIColor(color)
        webView.scrollView.backgroundColor = UIColor(color)
        #endif
        webView.underPageBackgroundColor = PlatformColor(color)
    }

    isolated deinit {
        // the user content controller keeps the bridge (and its closure) alive otherwise
        webView.configuration.userContentController.removeScriptMessageHandler(forName: ReaderBridge.name)
    }
}

#if os(iOS)
typealias PlatformColor = UIColor
#else
typealias PlatformColor = NSColor
#endif

/// The EPUB/FB2/MOBI/AZW3 page (foliate in a WKWebView). `onReady` hands
/// out the control once the web view exists; the bundle's `ready` message
/// then asks for `open`.
public struct EpubReaderView {
    let source: BookSource
    let background: Color
    let onMessage: (ReaderMessage) -> Void
    let onBookError: (Error) -> Void
    let onControl: (ReaderControl) -> Void
    let onExternalLink: (URL) -> Void
    let language: String?

    public init(source: BookSource, background: Color, language: String? = nil, onMessage: @escaping (ReaderMessage) -> Void,
                onBookError: @escaping (Error) -> Void = { _ in }, onExternalLink: @escaping (URL) -> Void = { _ in },
                onControl: @escaping (ReaderControl) -> Void) {
        self.onExternalLink = onExternalLink
        self.language = language
        self.source = source
        self.background = background
        self.onMessage = onMessage
        self.onBookError = onBookError
        self.onControl = onControl
    }

    public final class Coordinator {
        var host: ReaderWebHost?
    }

    public func makeCoordinator() -> Coordinator { Coordinator() }

    private func makeHost(_ coordinator: Coordinator) -> WKWebView {
        let host = ReaderWebHost(source: source, language: language)
        host.onMessage = onMessage
        host.schemeHandler.onBookError = onBookError
        host.navigation.onExternalLink = onExternalLink
        host.setBackground(background)
        coordinator.host = host
        onControl(host.control)
        host.load()
        return host.webView
    }

    private func update(_ coordinator: Coordinator) {
        coordinator.host?.onMessage = onMessage
        coordinator.host?.setBackground(background)
    }
}

#if os(iOS)
extension EpubReaderView: UIViewRepresentable {
    public func makeUIView(context: Context) -> WKWebView { makeHost(context.coordinator) }
    public func updateUIView(_ view: WKWebView, context: Context) { update(context.coordinator) }
}
#else
extension EpubReaderView: NSViewRepresentable {
    public func makeNSView(context: Context) -> WKWebView { makeHost(context.coordinator) }
    public func updateNSView(_ view: WKWebView, context: Context) { update(context.coordinator) }
}
#endif
