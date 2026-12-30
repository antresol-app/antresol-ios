import Foundation
import VaultCore

/// The addons' ways on the pages: what a button runs, the step sheet, the
/// player for what comes back, the notices.
extension AppModel {
    /// Asks the server what the profile's addons offer, once per sign-in
    /// (a kid's profile is never asked: the core refuses it anyway).
    func ensureWays() async {
        await ways.ensure(api: api, enabled: me?.isKid == false)
    }

    /// «Потяните, чтобы обновить» on Главная: asks again.
    func refreshWays() async {
        await ways.refresh(api: api, enabled: me?.isKid == false)
    }

    /// The buttons of a page for a title: nil without addons, without the
    /// server, or when no way applies.
    func wayBar(for subject: WaySubject, states: WayStateModel) -> WayBar? {
        guard !serverUnavailable, subject.target.tmdbId > 0 else { return nil }
        let kind = subject.target.kind
        let all = ways.ways(kind: kind, inLibrary: subject.inLibrary)
        guard !all.isEmpty else { return nil }
        return WayBar(watch: all.filter { $0.way.role == .watch }, keep: all.filter { $0.way.role == .keep },
                      look: { states.look($0) }, busy: busyWay(for: subject.target), locked: wayBusy != nil,
                      remembered: wayDefaults.id(kind: kind, tmdbId: subject.target.tmdbId),
                      run: { [weak self] entry, choose in self?.startWay(entry, subject: subject, choose: choose) },
                      pick: { [weak self] entry in self?.pickWay(entry, subject: subject) },
                      cancel: { [weak self] entry in self?.cancelWay(entry, subject: subject) })
    }

    /// A row of the main button's menu: the way becomes the title's default (for its episodes too),
    /// and runs at once.
    func pickWay(_ entry: WayEntry, subject: WaySubject) {
        guard wayBusy == nil else { return }
        wayDefaults.remember(entry.id, kind: subject.target.kind, tmdbId: subject.target.tmdbId)
        startWay(entry, subject: subject, choose: false)
    }

    /// The way whose run is under way for `target` itself (its button shows the spinner): nil while
    /// no run is, or the run is another title's or episode's.
    func busyWay(for target: WayTarget) -> String? {
        guard let run = wayBusy, run.target == target else { return nil }
        return run.way
    }

    /// How long a page reads before it warms the ways (the web's pause), how long a warm-up holds
    /// (the server keeps what an addon looked up for hours), and how many ways it warms at most.
    static let warmDelay: Duration = .milliseconds(800)
    static let warmHold: TimeInterval = 600
    static let warmLimit = 2

    /// A title page of a title the library lacks asks each way to watch for its first list in the
    /// background, a moment after the page is up, so what the addon looks up (a search can take
    /// seconds) is ready by the time the sheet opens. Nothing shows and nothing fails out loud:
    /// the answer is dropped (the sheet asks again, and the addon answers from what it kept), and
    /// leaving the page (the task is cancelled) drops the request. The same list within
    /// `warmHold` is not asked twice. The web does the same for its sources.
    func warmWays(for subject: WaySubject, delay: Duration = AppModel.warmDelay) async {
        guard let api, !serverUnavailable, !subject.inLibrary, subject.target.tmdbId > 0 else { return }
        let entries = ways.ways(kind: subject.target.kind, inLibrary: false, role: .watch).prefix(Self.warmLimit)
        guard !entries.isEmpty else { return }
        try? await Task.sleep(for: delay)
        for entry in entries {
            guard !Task.isCancelled else { return }
            let key = "\(entry.id)|\(subject.target.kind)|\(subject.target.tmdbId)"
            if let at = warmedWays[key], Date().timeIntervalSince(at) < Self.warmHold { continue }
            warmedWays[key] = Date()
            do {
                _ = try await api.wayStep(addon: entry.addon, WayCall(way: entry.way.id, target: subject.target, ref: nil))
            } catch {
                // not warmed: the next visit tries again
                warmedWays[key] = nil
            }
        }
    }

    /// The way that watches the title of `target` for the addon `addon`: the one remembered for the title when that
    /// addon has it, else the addon's first. nil when it offers none (no addons, a kid, the server away).
    func watchWay(of addon: String, for target: WayTarget) -> WayEntry? {
        guard !serverUnavailable else { return nil }
        let theirs = ways.ways(kind: target.kind, inLibrary: false, role: .watch).filter { $0.addon == addon }
        let remembered = wayDefaults.id(kind: target.kind, tmdbId: target.tmdbId)
        return theirs.first { $0.id == remembered } ?? theirs.first
    }

    /// A tap on an online card of «Продолжить» (a title off the library an addon holds a place in): the addon that sent
    /// it plays the title on from its own record at once (`quick`, the title, not an episode); a member's card of the
    /// Family's «Продолжить» first takes their place as this profile's own (theirs is never written). An addon that needs
    /// a choice opens it (the step sheet; that is not a failure). `fallback` opens the title's page instead when nothing
    /// can start it from here: a card no addon sent, no way of that addon for it, or a start that failed (the addon or
    /// the server answered an error, or the member's place could not be taken): the page opens and the words of the
    /// failure show over it. An error the whole app answers (the session is gone, the profile is blocked from here, the
    /// server is out of reach) goes through `consume` and opens nothing: the page would meet the same wall.
    func playOnline(_ card: Card, fallback: @escaping () -> Void) {
        // a card no addon can start here opens its page, even while a way runs
        guard let online = card.onlineStart else { return fallback() }
        // one start at a time, taken before anything is awaited: a second tap until this one resolves does nothing
        guard wayBusy == nil, !onlineStarting else { return }
        onlineStarting = true
        Task {
            defer { onlineStarting = false }
            await ensureWays()
            guard let entry = watchWay(of: online.addonId, for: online.target), let api else { return fallback() }
            let subject = WaySubject(target: online.target, title: card.title, inLibrary: false,
                                     poster: card.poster.isEmpty ? nil : card.poster)
            if online.adoptFrom != nil {
                // the place is taken under the run's own slot: the way bars wait too
                guard wayBusy == nil else { return }
                wayBusy = WayRun(way: entry.id, target: online.target)
                do {
                    try await api.takePlace(of: online)
                } catch {
                    wayBusy = nil
                    if !consume(error) { notifyWay(Self.message(for: error, fallback: L10n.actionFailed), isError: true) }
                    if !Self.isAppWide(error) { fallback() }
                    return
                }
                wayBusy = nil
            }
            // the run holds `wayBusy` from here until it answers; a run that fails opens the page
            startWay(entry, subject: subject, choose: false, onFailed: fallback)
        }
    }

    /// The ways of one episode (the context menu of an episode tile).
    func episodeWays(for subject: WaySubject) -> [WayEntry] {
        guard !serverUnavailable, subject.target.isEpisode else { return [] }
        return ways.ways(kind: subject.target.kind, inLibrary: subject.inLibrary, episode: true)
    }

    /// A tap on a way's button: a way to watch runs the addon's remembered or
    /// best choice at once; when it says it needs one (`pick`), or `choose`
    /// is asked for, the step sheet opens. A «keep» way always opens it.
    /// `onFailed`: what an online card does when the run fails (its title's page opens), after the failure's words
    /// are shown; not for an error the whole app answers (see `isAppWide`). The buttons of a page pass nothing.
    func startWay(_ entry: WayEntry, subject: WaySubject, choose: Bool, onFailed: (() -> Void)? = nil) {
        guard wayBusy == nil else { return }
        // «quick» is for ways to watch; a way that keeps something on the server always asks first
        if choose || entry.way.role == .keep {
            openPicker(entry, subject: subject)
            return
        }
        wayBusy = WayRun(way: entry.id, target: subject.target)
        Task {
            let outcome = await runWay(entry, subject: subject, ref: nil, quick: true)
            wayBusy = nil
            switch outcome {
            case .pick: openPicker(entry, subject: subject)
            case .done(let text): wayDone(text)
            case .failed(let message, let appWide):
                notifyWay(message, isError: true)
                if !appWide { onFailed?() }
            case .played: break
            }
        }
    }

    /// Runs a way, with the row chosen in the sheet (`ref`) or at once
    /// (`quick`): a player opens for a stream; the rest is for the screen.
    /// `byHand`, `voices`: the viewer picked this voice, and what there was to choose from, told with the position.
    /// `replacing`: the player of this title is on screen (its «Озвучка и источник…»):
    /// the run starts where it is, and a stream that comes back takes its place.
    func runWay(_ entry: WayEntry, subject: WaySubject, ref: String?, quick: Bool,
                replacing player: VideoPlayerController? = nil,
                byHand: Bool = false, voices: [String] = [], instead: OfferInstead? = nil) async -> WayOutcome {
        guard let api else { return .failed(L10n.genericError) }
        // «Экономия трафика»: the addon's default pick is no taller than 480 lines (the run's `maxHeight`;
        // a quality the viewer chooses in the player still plays)
        var call = WayRunCall(call: WayCall(way: entry.way.id, target: subject.target, ref: ref),
                              maxHeight: DataSaver.isOn(defaults) ? DataSaver.maxHeight : nil, quick: quick)
        if let player { call.startSec = player.currentAbsolute() }
        do {
            switch try await api.wayRun(addon: entry.addon, call) {
            case .input(let id):
                let info = try await api.inputInfo(id: id)
                var stream = WayStream.input(api: api, info: info, title: subject.title, subtitle: subject.playerSubtitle)
                stream.poster = subject.poster
                stream.instead = instead
                // dropped for the stream offered instead: no player for this one
                if instead != nil { try Task.checkCancellation() }
                playStream(stream)
                return .played
            case .play(let play):
                var stream = WayStream.direct(api: api, addon: entry.addon, run: call, play: play, title: subject.title,
                                              subtitle: subject.playerSubtitle, poster: subject.poster,
                                              byHand: byHand, voices: voices)
                stream.instead = instead
                if instead != nil { try Task.checkCancellation() }
                // the player's «…» offers this way's choice again
                stream.chooseSource = { [weak self] player in self?.openPicker(entry, subject: subject, over: player) }
                if let player, !player.isClosed, video === player {
                    player.switchStream(to: stream)
                } else {
                    playStream(stream)
                }
                return .played
            case .done(let text):
                return .done(text)
            case .pick:
                return .pick
            }
        } catch {
            return wayFailed(error)
        }
    }

    /// Runs an offer's `ref`, holding the one run slot. A row picked `byHand` shows why it did not start, or opens
    /// the step sheet when the addon asks; a start made by itself leaves both to the next try.
    func runOffer(_ entry: WayEntry, subject: WaySubject, ref: String, byHand: Bool,
                  voices: [String] = [], instead: OfferInstead? = nil) async -> OfferStartEnd {
        guard wayBusy == nil, !onlineStarting else { return .failed(stop: true) }
        wayBusy = WayRun(way: entry.id, target: subject.target)
        let outcome = await runWay(entry, subject: subject, ref: ref, quick: false, byHand: byHand, voices: voices,
                                   instead: instead)
        wayBusy = nil
        // dropped for the stream offered instead: nothing is said of it
        guard !Task.isCancelled else { return .failed(stop: true) }
        switch outcome {
        case .played:
            return .started
        case .done(let text):
            wayDone(text)
            return .started
        case .pick:
            guard byHand else { return .failed(stop: false) }
            openPicker(entry, subject: subject)
            return .started
        case .failed(let message, let appWide):
            if byHand || appWide { notifyWay(message, isError: true) }
            return .failed(stop: appWide, words: byHand || appWide ? nil : message)
        }
    }

    /// An error the whole app answers (`handle`): the session is gone, the profile is blocked from here, the server is
    /// out of reach. The page of a title would meet the same wall, so a failed start does not open it.
    static func isAppWide(_ error: Error) -> Bool {
        switch error as? APIError {
        case .unauthorized?, .forbidden(_, remotePasswordless: true)?, .offline?: true
        default: false
        }
    }

    /// A run that did not work: the words to show.
    private func wayFailed(_ error: Error) -> WayOutcome {
        _ = consume(error)
        // a way the server no longer has: the buttons are asked for again
        if case APIError.notFound? = error as? APIError { wayGone() }
        return .failed(Self.message(for: error, fallback: L10n.actionFailed), appWide: Self.isAppWide(error))
    }

    /// The step sheet of a way. Over the player (`player`) when the choice is made from its «…»:
    /// the sheet then shows there (a sheet of the page cannot open under the full-screen player),
    /// and what it chooses replaces the stream that plays, from where it is.
    func openPicker(_ entry: WayEntry, subject: WaySubject, over player: VideoPlayerController? = nil) {
        guard let api else { return }
        let addon = entry.addon
        showPicker(WayPickerModel(
            entry: entry, subject: subject,
            fetch: { try await api.wayStep(addon: addon, $0) },
            run: { [weak self, weak player] ref in
                guard let self else { return .failed(L10n.genericError) }
                // a row of the sheet is the viewer's own pick
                let outcome = await self.runWay(entry, subject: subject, ref: ref, quick: false, replacing: player, byHand: true)
                if case .done(let text) = outcome { self.wayDone(text) }
                switch outcome {
                case .played, .done: self.chooserRun = ChooserRun(way: entry.id, target: subject.target)
                case .pick, .failed: break
                }
                return outcome
            }))
    }

    private func showPicker(_ picker: WayPickerModel) {
        picker.onGone = { [weak self] in self?.wayGone() }
        picker.consume = { [weak self] in self?.consume($0) ?? false }
        wayPicker = picker
    }

    /// The step sheet while no player is on screen (over a page).
    var pageWayPicker: WayPickerModel? { video == nil ? wayPicker : nil }

    /// The step sheet while a player is on screen: it shows over the player.
    var playerWayPicker: WayPickerModel? { video == nil ? nil : wayPicker }

    /// The step sheet closed (its ✕, or after a run).
    func closeWayPicker() {
        wayPicker?.close()
        wayPicker = nil
    }

    /// The step sheet is gone (its dismissal is done): a stream that was
    /// waiting for it opens now.
    func wayPickerDismissed() {
        guard wayPicker == nil, let stream = wayPendingStream else { return }
        wayPendingStream = nil
        playStream(stream)
    }

    /// «Отменить» on a ring.
    func cancelWay(_ entry: WayEntry, subject: WaySubject) {
        guard let api else { return }
        let call = WayCall(way: entry.way.id, target: WayTarget(kind: subject.target.kind, tmdbId: subject.target.tmdbId,
                                                                 season: subject.target.season))
        cancelling { try await api.wayCancel(addon: entry.addon, call) }
    }

    /// A cancel: its words or why it did not work, and the rings are asked again.
    private func cancelling(_ cancel: @escaping @Sendable () async throws -> String?) {
        Task {
            do {
                if let text = try await cancel() { notifyWay(text, isError: false) }
            } catch {
                _ = consume(error)
                notifyWay(Self.message(for: error, fallback: L10n.actionFailed), isError: true)
            }
            wayStamp += 1
        }
    }

    // MARK: search cards

    /// The button of a search card: the step sheet, from the card's own ref.
    /// A card has no title the protocol names: the sheet shows its words,
    /// and its calls carry the way and a ref only.
    func openCard(_ card: SearchCard, addon: String) {
        guard let api, !serverUnavailable else { return }
        let entry = WayEntry(addon: addon, way: AddonWay(id: card.way, label: card.label, role: .keep))
        let subject = WaySubject(target: WayTarget(kind: "card", tmdbId: 0), title: card.title, inLibrary: false)
        showPicker(WayPickerModel(
            entry: entry, subject: subject,
            fetch: { try await api.cardStep(addon: addon, CardCall(way: card.way, ref: $0.ref ?? card.ref)) },
            run: { [weak self] ref in
                guard let self else { return .failed(L10n.genericError) }
                return await self.runCard(CardCall(way: card.way, ref: ref), addon: addon)
            }))
    }

    /// The run of a card's final row: it only ever says it is done.
    private func runCard(_ call: CardCall, addon: String) async -> WayOutcome {
        guard let api else { return .failed(L10n.genericError) }
        do {
            guard case .done(let text) = try await api.cardRun(addon: addon, call) else { return .failed(L10n.actionFailed) }
            wayDone(text)
            return .done(text)
        } catch {
            return wayFailed(error)
        }
    }

    /// «Отменить» on a card.
    func cancelCard(_ card: SearchCard, addon: String) {
        guard let api else { return }
        cancelling { try await api.cardCancel(addon: addon, CardCall(way: card.way, ref: card.ref)) }
    }

    /// The addon did what was asked: its words, and the rings are asked again.
    private func wayDone(_ text: String) {
        if !text.isEmpty { notifyWay(text, isError: false) }
        wayStamp += 1
    }

    private func wayGone() {
        Task { await refreshWays() }
    }

    /// A toast over the page: gone by itself.
    func notifyWay(_ text: String, isError: Bool) {
        let notice = WayNotice(text: text, isError: isError)
        wayNotice = notice
        Task {
            try? await Task.sleep(for: .seconds(isError ? 7 : 4))
            if wayNotice?.id == notice.id { wayNotice = nil }
        }
    }
}
