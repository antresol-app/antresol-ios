import Foundation
import SwiftUI
import Testing
@testable import VaultUI

/// The public links, the demo gate and the plain-http warning of App Store readiness.
@MainActor
@Suite struct AppLinksTests {
    /// `-VaultDemo 1` opens the demo in a Debug build (`swift test` is one);
    /// a Release build compiles it out.
    @Test func demoOnlyOnRequest() {
        let args = ["Vault", "-VaultDemo", "1", "-VaultScreen", "menu"]
        #expect(DemoMode.from(arguments: args) == DemoMode(route: "menu"))
        #expect(DemoMode.from(arguments: ["Vault"]) == nil)
        #expect(DemoMode.from(arguments: ["Vault", "-VaultDemo", "0"]) == nil)
    }

    @Test func linksComeFromTheInfoPlist() {
        let info: [String: Any] = ["VaultPrivacyPolicyURL": "https://example.com/vault/privacy", "VaultSupportURL": " ",
                                   "CFBundleShortVersionString": "1.0.0", "CFBundleVersion": "7"]
        #expect(AppLinks.privacyPolicy(in: info) == URL(string: "https://example.com/vault/privacy"))
        #expect(AppLinks.support(in: info) == nil)
        #expect(AppLinks.support(in: ["VaultSupportURL": "$(VAULT_SUPPORT_URL)"]) == nil)
        #expect(AppLinks.privacyPolicy(in: ["VaultPrivacyPolicyURL": "https:"]) == nil)
        // «Как установить сервер»: the install page, else the support page
        #expect(AppLinks.install(in: info) == nil)
        #expect(AppLinks.install(in: ["VaultSupportURL": "https://example.com/vault/support"]) == URL(string: "https://example.com/vault/support"))
        #expect(AppLinks.install(in: ["VaultSupportURL": "https://example.com/vault/support", "VaultInstallURL": "https://example.com/vault/install"])
            == URL(string: "https://example.com/vault/install"))
        #expect(AppLinks.version(in: info) == "1.0.0 (7)")
        #expect(L10n.version("1.0.0 (7)") == "Версия 1.0.0 (7)")
    }

    @Test func plainHttpOutsideHomeIsFlagged() {
        for address in ["http://vault.example.com", "vault.example.com:8420", "http://203.0.113.5:8420", "http://8.8.8.8", "http://[2001:db8::1]:8420",
                        "http://[fc::1]:8420"] { // 00fc::/16 is not unique-local
            #expect(AppModel.isInsecureRemote(address), "\(address)")
        }
        for address in ["https://vault.example.com", "http://192.168.1.10:8420", "192.168.1.10:8420", "http://10.0.0.2", "http://172.20.1.1",
                        "http://127.0.0.1:8420", "http://nas.local:8420", "http://nas:8420", "http://100.101.102.103",
                        "http://nas.tail1234.ts.net", "http://[fe80::1]:8420", "http://[fd00::5]", "http://[::1]:8420",
                        "http://[::ffff:192.168.1.5]:8420", "", "not a url"] {
            #expect(!AppModel.isInsecureRemote(address), "\(address)")
        }
    }

    @Test func aboutAndSignInFooter() throws {
        let about = AboutSheet(privacyPolicy: URL(string: "https://example.com/privacy"), install: URL(string: "https://example.com/install"),
                               version: "1.0.0 (1)", open: { _ in }, onClose: {})
        try SnapshotSupport.snapshot("about", about.content, width: 390)
        #expect(L10n.readerLicenses.count == 6)
        #expect(L10n.tmdbNotice.contains("not endorsed or certified by TMDB"))
    }

    /// The embedded trailer player's page says which app it is: `https://` +
    /// the bundle id in lower case, as the site asks of an app's web view.
    @Test func embeddedTrailerOriginIsTheAppsIdentifier() {
        #expect(TrailerPlayer.embedOrigin(bundleID: "com.Example.MyApp") == "https://com.example.myapp")
        #expect(TrailerPlayer.embedOrigin.hasPrefix("https://"))
        #expect(TrailerPlayer.embedOrigin == TrailerPlayer.embedOrigin.lowercased())
    }

    /// The embedded player's page never leaves: only its own document loads
    /// in the main frame, compared part by part (the origin is a host that
    /// may exist on the internet), and everything else opens outside.
    @Test func embeddedTrailerPageStaysOnItsOwnDocument() throws {
        let origin = "https://com.example.myapp"
        func go(_ s: String, main: Bool = true, link: Bool = false) -> TrailerEmbedView.Navigation {
            TrailerEmbedView.navigation(to: URL(string: s), mainFrame: main, link: link, origin: origin)
        }
        // the page itself (the base URL of the loaded HTML), and its blank start
        #expect(go("https://com.example.myapp/") == .allow)
        #expect(go("https://COM.example.MyApp") == .allow)
        #expect(go("about:blank") == .allow)
        // the player's frame, whatever it loads
        #expect(go("https://www.youtube-nocookie.com/embed/abc?autoplay=1", main: false) == .allow)
        // a host that only starts like the origin is another site: the browser
        for other in ["https://com.example.myapp.evil.example/", "https://com.example.myappx/", "https://www.youtube.com/watch?v=abc"] {
            #expect(go(other) == .outside(try #require(URL(string: other))), "\(other)")
        }
        // the origin's own host is not a place to go: neither a page of it, nor a link or a script's move to it
        #expect(go("https://com.example.myapp/login") == .cancel)
        #expect(go("https://com.example.myapp/?next=1") == .cancel)
        #expect(go("https://com.example.myapp/", link: true) == .cancel)
        // the page loads once: a script's move to its own document afterwards (`top.location`, a reload) goes nowhere
        let page = URL(string: "https://com.example.myapp/")
        let coordinator = TrailerEmbedView.Coordinator(origin: origin)
        #expect(coordinator.decide(URL(string: "about:blank"), mainFrame: true, link: false) == .allow)
        #expect(coordinator.decide(page, mainFrame: true, link: false) == .allow)
        #expect(coordinator.decide(page, mainFrame: true, link: false) == .cancel)
        #expect(coordinator.decide(page, mainFrame: true, link: false) == .cancel)
        // the player's frame still loads, and the site still opens outside
        #expect(coordinator.decide(URL(string: "https://www.youtube-nocookie.com/embed/abc"), mainFrame: false, link: false) == .allow)
        #expect(coordinator.decide(URL(string: "https://www.youtube.com/watch?v=abc"), mainFrame: true, link: true)
            == .outside(try #require(URL(string: "https://www.youtube.com/watch?v=abc"))))
        // another scheme, port or a user on the same host is not the page
        #expect(go("http://com.example.myapp/") == .outside(try #require(URL(string: "http://com.example.myapp/"))))
        #expect(go("https://com.example.myapp:8443/") == .outside(try #require(URL(string: "https://com.example.myapp:8443/"))))
        #expect(go("https://user@com.example.myapp/") == .outside(try #require(URL(string: "https://user@com.example.myapp/"))))
        #expect(TrailerEmbedView.navigation(to: nil, mainFrame: true, link: false, origin: origin) == .allow)
    }
}
