#if canImport(CarPlay) && os(iOS)
import CarPlay
import Observation
import UIKit
import VaultCore

/// The buttons of the car's Now Playing and the lists over it: the queue, a book's chapters, the sleep timer.
@MainActor
final class CarNowPlaying: NSObject, CPNowPlayingTemplateObserver {
    private let model: AppModel
    private var shown: CarNowPlayingState?
    private var running = false
    /// Pushes a list over Now Playing.
    var push: (CPListTemplate) -> Void = { _ in }
    /// Returns to Now Playing from such a list.
    var back: () -> Void = {}
    var openAlbum: (Int64) -> Void = { _ in }

    private var player: AudioPlayer { model.audio }
    private var template: CPNowPlayingTemplate { .shared }

    init(model: AppModel) {
        self.model = model
    }

    func start() {
        running = true
        template.add(self)
        watch()
    }

    func stop() {
        running = false
        template.remove(self)
        shown = nil
    }

    private func watch() {
        guard running else { return }
        // the state reads no clock, so a tick rebuilds nothing
        let state = withObservationTracking {
            CarNowPlayingState(player: player, serverUnavailable: model.serverUnavailable)
        } onChange: { [weak self] in
            Task { @MainActor in self?.watch() }
        }
        apply(state)
    }

    private func apply(_ state: CarNowPlayingState) {
        guard state != shown else { return }
        shown = state
        template.upNextTitle = state.upNextTitle
        template.isUpNextButtonEnabled = state.upNextEnabled
        template.isAlbumArtistButtonEnabled = state.albumButton
        template.updateNowPlayingButtons(state.buttons.map { button($0, state) })
    }

    private func button(_ kind: CarNowPlayingState.Button, _ state: CarNowPlayingState) -> CPNowPlayingButton {
        switch kind {
        case .shuffle:
            return CPNowPlayingShuffleButton { [weak self] _ in
                guard let player = self?.player else { return }
                player.setShuffle(!player.queue.isShuffled)
            }
        case .repeating:
            return CPNowPlayingRepeatButton { [weak self] _ in self?.player.cycleRepeat() }
        case .favorite:
            let button = CPNowPlayingImageButton(image: Self.symbol(state.starred ? "star.fill" : "star")) { [weak self] _ in
                Task { await self?.player.toggleStar() }
            }
            button.isEnabled = state.canStar
            return button
        case .speed:
            return CPNowPlayingPlaybackRateButton { [weak self] _ in
                guard let player = self?.player else { return }
                player.setRate(CarNowPlayingState.nextRate(after: player.rate))
            }
        case .sleep:
            return CPNowPlayingImageButton(image: Self.symbol(state.sleeping ? "moon.zzz.fill" : "moon.zzz")) { [weak self] _ in
                self?.showSleep()
            }
        }
    }

    private static func symbol(_ name: String) -> UIImage {
        UIImage(systemName: name) ?? UIImage()
    }

    // MARK: the lists

    func nowPlayingTemplateUpNextButtonTapped(_ nowPlayingTemplate: CPNowPlayingTemplate) {
        if player.content == .audiobook { showChapters() } else { showQueue() }
    }

    func nowPlayingTemplateAlbumArtistButtonTapped(_ nowPlayingTemplate: CPNowPlayingTemplate) {
        guard let album = player.currentTrack?.albumId, album > 0 else { return }
        openAlbum(album)
    }

    private func list(_ title: String, _ items: [CPListItem]) {
        push(CPListTemplate(title: title, sections: [CPListSection(items: items)]))
    }

    private func item(_ text: String, detail: String?, playing: Bool = false, tap: @escaping () async -> Void) -> CPListItem {
        let item = CPListItem(text: text, detailText: detail)
        item.isPlaying = playing
        item.playingIndicatorLocation = .trailing
        item.handler = { [weak self] _, done in
            Task {
                await tap()
                self?.back()
                done()
            }
        }
        return item
    }

    /// The queue from the song that plays; a tap jumps there.
    private func showQueue() {
        let items = player.queue.items
        let from = player.queue.index
        guard items.indices.contains(from) else { return }
        list(L10n.queue, items.indices[from...].prefix(CPListTemplate.maximumItemCount).compactMap { i in
            guard let track = player.tracks[items[i].trackId] else { return nil }
            return item(track.title, detail: track.artist.isEmpty ? nil : track.artist, playing: i == from) { [weak self] in
                await self?.player.jump(to: i)
                self?.player.resume()
            }
        })
    }

    private func showChapters() {
        guard let book = player.book else { return }
        let current = player.chapterIndex
        list(L10n.chapters, book.chapters.enumerated().prefix(CPListTemplate.maximumItemCount).map { i, chapter in
            let title = chapter.title.isEmpty ? L10n.chapterOf(i + 1, of: book.chapters.count) : chapter.title
            let length = L10n.humanMinutes(max(1, Double(chapter.endMs - chapter.startMs) / 60_000))
            return item(title, detail: length, playing: i == current) { [weak self] in
                guard let self else { return }
                await CarCatalog(model: model).perform(.chapter(bookId: book.card.id, startMs: chapter.startMs))
            }
        })
    }

    private func showSleep() {
        let chosen = player.sleep?.option ?? .off
        list(L10n.sleepTimer, SleepOption.all.map { option in
            let row = item(L10n.sleepLabel(option), detail: nil) { [weak self] in self?.player.setSleep(option) }
            if option == chosen { row.setAccessoryImage(Self.symbol("checkmark")) }
            return row
        })
    }
}
#endif
