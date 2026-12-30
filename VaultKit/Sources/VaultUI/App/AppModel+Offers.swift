import Foundation
import VaultCore

/// The server's offers for a title the library lacks, wired to the session, the ways and the player.
extension AppModel {
    /// The offers of one title's page. `page`: the title's words and poster, for the player.
    func makeOffers(page: @escaping () -> (title: String, poster: String?)) -> BestOffer {
        let choices = TitleChoices(defaults: defaults, scope: me.map { String($0.id) } ?? "")
        return BestOffer(deps: OfferDependencies(
            owner: { [weak self] in
                guard let self, let api = self.api else { return "" }
                return "\(self.account.map { String(describing: $0) } ?? "")|\(ObjectIdentifier(api).hashValue)"
            },
            caps: { [defaults] in
                VideoCaps.offers(quality: defaults.string(forKey: VideoPlayerController.qualityPref), dataSaver: DataSaver.isOn(defaults))
            },
            offers: { [weak self] target, request in
                guard let api = self?.api else { throw CancellationError() }
                return try await api.titleOffers(kind: target.kind, tmdbId: target.tmdbId, request)
            },
            inContinue: { [weak self] target in
                guard let api = self?.api else { throw CancellationError() }
                let shelves = try await api.home(online: true).shelves
                return (shelves.first { $0.id == "continue" }?.cards ?? []).contains {
                    // a Family's card of a member is their place, not this profile's
                    $0.viewer == nil && $0.titleKind == target.kind && $0.tmdbId == target.tmdbId
                }
            },
            choice: { choices.choice(kind: $0.kind, tmdbId: $0.tmdbId) },
            remember: { [weak self] choice, target in
                choices.remember(choice, kind: target.kind, tmdbId: target.tmdbId)
                // a row picked by hand is the title's way too (its episodes, and «Смотреть» without offers)
                if case .offer(let row) = choice {
                    self?.wayDefaults.remember("\(row.addonId)/\(row.way)", kind: target.kind, tmdbId: target.tmdbId)
                }
            },
            run: { [weak self] row, subject, start in
                guard let self else { return .failed(stop: true) }
                let words = page()
                return await self.runOffer(
                    row.way, subject: WaySubject(target: subject.target, title: words.title, inLibrary: false, poster: words.poster),
                    ref: row.offer.ref, byHand: start.byHand, voices: start.voices, instead: start.instead)
            },
            todayWay: { [weak self] target in self?.wayDefaults.id(kind: target.kind, tmdbId: target.tmdbId) },
            say: { [weak self] words in self?.notifyWay(words ?? L10n.actionFailed, isError: true) }
        ))
    }
}
