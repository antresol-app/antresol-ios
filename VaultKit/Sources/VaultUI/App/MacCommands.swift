import SwiftUI
#if os(macOS)
import AppKit
#endif

/// The player or reader on screen: it takes Space, ←/→
/// and ⌘W. It registers with `AppModel.commandTarget = self` and must set it
/// back to nil when it closes. The player maps `step(±1)` to ±10 s, the reader to the
/// previous/next page.
@MainActor
public protocol CommandTarget: AnyObject {
    func togglePlay()
    func step(_ direction: Int)
    func close()
    /// Space and ←/→ go to the target (false while it shows a sheet whose
    /// text field needs those keys). The target calls
    /// `AppModel.commandTargetChanged()` when this changes.
    var takesPlainKeys: Bool { get }
}

extension CommandTarget {
    public var takesPlainKeys: Bool { true }
}

#if os(macOS)
/// SwiftUI re-evaluates `MacCommands` when `hasCommandTarget` changes, but
/// it applies a changed `.disabled` to the menu items only when a menu is
/// about to open (`menuNeedsUpdate`). Key equivalents use the items as they
/// are, so without this Space and ←/→ stay disabled after the player opens
/// (and stay enabled, swallowing spaces typed in the search field, after it
/// closes) until the user happens to open a menu.
@MainActor
enum MenuBarRefresh {
    /// Updates the menus after SwiftUI has re-evaluated the commands.
    static func soon() {
        Task { @MainActor in
            for delay in [0.05, 0.3] {
                try? await Task.sleep(for: .seconds(delay))
                now()
            }
        }
    }

    static func now() {
        // nil outside an app (swift test)
        guard let app = NSApp else { return }
        for top in app.mainMenu?.items ?? [] {
            guard let menu = top.submenu else { continue }
            menu.delegate?.menuNeedsUpdate?(menu)
        }
    }
}
#endif

/// One keyboard command: a menu item with a shortcut.
public struct MacCommandBinding {
    public var title: String
    public var key: KeyEquivalent
    public var modifiers: EventModifiers
    public var enabled: Bool
    public var action: @MainActor () -> Void
}

/// The keyboard commands (attached with `.commands` in VaultApp): ⌘F «Поиск»,
/// ⌘1…⌘5 the tabs, Space play/pause, ←/→ step, ↑/↓ switch a live channel, ⌘W close the player or
/// reader (or the window when neither is open).
public struct MacCommands: Commands {
    var model: AppModel

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some Commands {
        let all = Self.bindings(model: model)
        let tabs = Array(all.prefix(MainTab.numbered.count + 1))
        let playback = Array(all.dropFirst(MainTab.numbered.count + 1).dropLast())
        let close = all[all.count - 1]
        CommandGroup(after: .sidebar) {
            ForEach(tabs.indices, id: \.self) { i in item(tabs[i]) }
        }
        CommandGroup(after: .toolbar) {
            ForEach(playback.indices, id: \.self) { i in item(playback[i]) }
        }
        // replaces the standard Close (⌘W); without a player it closes the window
        CommandGroup(replacing: .saveItem) {
            item(close)
        }
        // one window: AppModel is one per process (no File › New Window, ⌘N)
        CommandGroup(replacing: .newItem) {}
        #if os(macOS)
        // the standard About panel, with the attributions (TMDB, MusicBrainz, …)
        CommandGroup(replacing: .appInfo) {
            Button(L10n.aboutVault) { Self.showAboutPanel() }
        }
        #endif
        // instead of «Help isn't available for Vault»
        CommandGroup(replacing: .help) {
            if let url = model.supportURL {
                Button(L10n.vaultHelp) { model.openLink(url) }
            }
            if let url = model.privacyPolicyURL {
                Button(L10n.privacyPolicy) { model.openLink(url) }
            }
        }
    }

    #if os(macOS)
    /// The About panel's credits: what Vault is, its privacy note, the
    /// metadata and artwork sources and the reader's open-source parts.
    static var aboutCredits: String {
        ([L10n.aboutTagline, L10n.aboutPrivacy, L10n.attributionsHeading, L10n.tmdbAttribution, L10n.tmdbNotice,
          L10n.musicAttribution, L10n.booksAttribution, L10n.licensesHeading] + L10n.readerLicenses)
            .joined(separator: "\n\n")
    }

    static func showAboutPanel() {
        let credits = NSAttributedString(string: aboutCredits, attributes: [
            .font: NSFont.preferredFont(forTextStyle: .footnote),
            .foregroundColor: NSColor.secondaryLabelColor,
        ])
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
        NSApp.activate()
    }
    #endif

    private func item(_ b: MacCommandBinding) -> some View {
        Button(b.title) { b.action() }
            .keyboardShortcut(b.key, modifiers: b.modifiers)
            .disabled(!b.enabled)
    }

    /// Every command, in menu order: the tabs (⌘F, ⌘1…⌘5), playback (Space,
    /// ←, →, ↑, ↓), then ⌘W.
    public static func bindings(model: AppModel) -> [MacCommandBinding] {
        var out = [MacCommandBinding(title: L10n.tabSearch, key: "f", modifiers: .command, enabled: true) { model.select(.search) }]
        for (i, tab) in MainTab.numbered.enumerated() {
            out.append(MacCommandBinding(title: tab.title, key: KeyEquivalent(Character(String(i + 1))), modifiers: .command, enabled: true) {
                model.select(tab)
            })
        }
        let target = model.hasCommandTarget
        out.append(MacCommandBinding(title: L10n.play, key: .space, modifiers: [], enabled: target) { model.commandTarget?.togglePlay() })
        out.append(MacCommandBinding(title: L10n.back, key: .leftArrow, modifiers: [], enabled: target) { model.commandTarget?.step(-1) })
        out.append(MacCommandBinding(title: L10n.nextUp, key: .rightArrow, modifiers: [], enabled: target) { model.commandTarget?.step(1) })
        // a channel live: ↑ the next channel, ↓ the previous (web LivePlayer)
        let zaps = target && model.live?.canZap == true
        out.append(MacCommandBinding(title: L10n.tvNextChannel, key: .upArrow, modifiers: [], enabled: zaps) { model.live?.zap(1) })
        out.append(MacCommandBinding(title: L10n.tvPreviousChannel, key: .downArrow, modifiers: [], enabled: zaps) { model.live?.zap(-1) })
        out.append(MacCommandBinding(title: L10n.close, key: "w", modifiers: .command, enabled: true) {
            if let t = model.commandTarget {
                t.close()
            } else if model.nowPlayingOpen {
                // «Сейчас играет» collapses first (the grabber's ⌘W)
                model.nowPlayingOpen = false
            } else {
                #if os(macOS)
                NSApp.keyWindow?.performClose(nil)
                #endif
            }
        })
        return out
    }
}
