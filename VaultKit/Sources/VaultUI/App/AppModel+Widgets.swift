import Foundation
import VaultCore

/// The home screen widgets as the app sees them (the app target gives the
/// real one, with the Keychain and WidgetKit; the demo and tests have none).
public protocol WidgetBridge: AnyObject {
    /// The profile the widgets show from now on; nil: nobody is signed in.
    func show(_ session: WidgetSession?)
    /// What they show may have changed (something was watched or read).
    func refresh()
}

extension AppModel {
    /// Tells the widgets who is signed in.
    func publishWidgetSession() {
        guard let widgets else { return }
        guard let account else { return widgets.show(nil) }
        // the Keychain read blocks: off the main actor, as at launch
        let store = tokens
        let language = L10n.interfaceLanguage
        Task { [weak self] in
            let token = try? await Task.detached(priority: .utility) { try store.token(for: account) }.value
            // another profile meanwhile publishes itself
            guard let self, self.account == account else { return }
            self.widgets?.show(token.map { WidgetSession(account: account, token: $0, language: language) })
        }
    }

    /// A widget's tap. Before the main screen is up it waits for it.
    public func open(widget url: URL) {
        guard let link = WidgetLink(url: url) else { return }
        guard phase == .main else {
            pendingWidgetLink = link
            return
        }
        follow(link)
    }

    func followPendingWidgetLink() {
        guard let link = pendingWidgetLink else { return }
        pendingWidgetLink = nil
        follow(link)
    }

    private func follow(_ link: WidgetLink) {
        // the widget showed another profile: its titles are not this one's to open (an invitation's link names
        // none: the server answers the join for whoever is signed in)
        guard link.user == account?.storageKey || (link.user.isEmpty && link.target.isTogether) else { return }
        // the pages open under the players
        nowPlayingOpen = false
        queueOpen = false
        switch link.target {
        case let .page(kind, id):
            video?.close()
            live?.close()
            open(Route.of(Card(id: id, kind: kind, title: "")))
        case let .title(kind, tmdbId):
            video?.close()
            live?.close()
            open(.title(kind: kind, tmdbId: tmdbId))
        case .play(let id):
            perform(.playVideo(itemId: id, fileId: nil, fromStart: false))
        case .together(let id):
            Task { await joinTogether(id: id) }
        case .channel(let id):
            guard let api else { return }
            Task { [weak self] in
                do {
                    let list = try await api.channels().channels
                    // signed out or switched while the list was on its way
                    guard let self, self.api === api, let channel = list.first(where: { $0.id == id }) else { return }
                    self.select(.tv)
                    self.perform(.watchChannel(channel, among: list))
                } catch {
                    _ = self?.consume(error)
                }
            }
        }
    }
}
