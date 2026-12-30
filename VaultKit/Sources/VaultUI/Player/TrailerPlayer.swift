import AVFoundation
import Foundation
import Observation
import VaultCore

/// A trailer on screen (full screen on iOS, over the window on the Mac).
/// One the server plays (`Trailer.play`) shows its name and a spinner while
/// the server gets it ready, then plays in the system player; any other
/// plays in the site's embedded player. Nothing is reported: no progress,
/// no «Продолжить», no next episode.
@Observable
final class TrailerPlayer: Identifiable {
    enum State: Equatable {
        case loading
        case playing
        /// The site's embedded player of this page URL.
        case embedded(URL)
        case failed(String)
    }

    let id = UUID()
    let trailer: Trailer
    private(set) var state: State = .loading
    /// The player of a trailer the server plays.
    let player = AVPlayer()
    var onClose: () -> Void = {}

    @ObservationIgnored private let api: APIClient?
    /// Where the player loads a `POST play` answer (the demo plays its clip).
    @ObservationIgnored private let resolve: (APIClient, TrailerPlayback) async -> URL?
    /// Signs out on a 401 (true: the player just closes).
    @ObservationIgnored private let consume: (Error) -> Bool
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var statusObserver: NSKeyValueObservation?
    @ObservationIgnored private(set) var isClosed = false

    init(trailer: Trailer, api: APIClient?,
         resolve: @escaping (APIClient, TrailerPlayback) async -> URL? = { await $0.trailerURL($1) },
         consume: @escaping (Error) -> Bool = { _ in false }) {
        self.trailer = trailer
        self.api = api
        self.resolve = resolve
        self.consume = consume
    }

    /// The trailer's name, else «Трейлер».
    var title: String { trailer.name.isEmpty ? L10n.trailer : trailer.name }

    /// The origin of the embedded player's page: the referrer the site
    /// asks an app's web view for, `https://` + the app's bundle id in lower
    /// case (YouTube API Services, Required Minimum Functionality: API
    /// Client Identity).
    static let embedOrigin = embedOrigin(bundleID: AppIdentifiers.bundleID)

    static func embedOrigin(bundleID: String) -> String { "https://" + bundleID.lowercased() }

    func start() {
        work?.cancel()
        state = .loading
        guard trailer.playsOnServer, let api else {
            if let url = trailer.embedURL(origin: Self.embedOrigin, language: L10n.interfaceLanguage) {
                state = .embedded(url)
            } else {
                state = .failed(L10n.trailerUnavailable)
            }
            return
        }
        work = Task { [weak self] in
            do {
                let playback = try await api.playTrailer(self?.trailer ?? Trailer(name: "", key: ""))
                guard let self, !Task.isCancelled, !self.isClosed else { return }
                guard let url = await self.resolve(api, playback) else { throw APIError.decoding("trailer url") }
                guard !Task.isCancelled, !self.isClosed else { return }
                self.play(url)
            } catch {
                guard let self, !Task.isCancelled, !self.isClosed else { return }
                if self.consume(error) {
                    self.close()
                } else {
                    self.state = .failed(Self.message(for: error))
                }
            }
        }
    }

    /// «Повторить».
    func retry() {
        start()
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        work?.cancel()
        teardown()
        player.pause()
        player.replaceCurrentItem(with: nil)
        AudioSessionConfig.deactivate()
        onClose()
    }

    private func play(_ url: URL) {
        teardown()
        AudioSessionConfig.activateForVideo()
        let item = AVPlayerItem(url: url)
        let title = AVMutableMetadataItem()
        title.identifier = .commonIdentifierTitle
        title.value = self.title as NSString
        title.extendedLanguageTag = "und"
        #if os(iOS)
        item.externalMetadata = [title]
        #endif
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.close() }
            },
            center.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.itemFailed() }
            },
        ]
        statusObserver = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            let failed = item.status == .failed
            Task { @MainActor in if failed { self?.itemFailed() } }
        }
        player.replaceCurrentItem(with: item)
        state = .playing
        player.play()
    }

    private func itemFailed() {
        guard state == .playing else { return }
        teardown()
        player.pause()
        player.replaceCurrentItem(with: nil)
        state = .failed(L10n.trailerPlayFailed)
    }

    private func teardown() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        statusObserver?.invalidate()
        statusObserver = nil
    }

    /// The server's (translated) message first; a busy server and an
    /// unknown trailer get their own.
    static func message(for error: Error) -> String {
        switch error as? APIError {
        case .server(status: 503, let message)?: return message ?? L10n.trailerBusy
        case .notFound(let message)?: return message ?? L10n.trailerUnavailable
        default: return AppModel.message(for: error)
        }
    }
}
