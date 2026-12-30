import VaultCore

/// What the car's Now Playing offers for what the player has (Apple Music for songs, Apple Podcasts for a book).
struct CarNowPlayingState: Equatable {
    enum Button { case shuffle, repeating, favorite, speed, sleep }

    var buttons: [Button]
    var upNextTitle: String
    var upNextEnabled: Bool
    /// The album or artist line opens the album.
    var albumButton: Bool
    /// Shown by the buttons that are ours: a change rebuilds them.
    var starred: Bool
    /// A star is written to the server only.
    var canStar: Bool
    var rate: Double
    var sleeping: Bool
    var shuffled: Bool
    var repeatMode: RepeatMode

    @MainActor init(player: AudioPlayer, serverUnavailable: Bool = false) {
        let book = player.content == .audiobook
        let track = player.content == .music ? player.currentTrack : nil
        let chapters = book && !(player.book?.chapters.isEmpty ?? true)
        buttons = switch player.content {
        case .music?: [.shuffle, .repeating, .favorite]
        case .audiobook?: [.speed, .sleep]
        case nil: []
        }
        upNextTitle = book ? L10n.chapters : L10n.queue
        upNextEnabled = chapters || (track != nil && player.queue.items.count > 1)
        albumButton = track.map { $0.albumId > 0 } ?? false
        starred = track?.starred ?? false
        canStar = !serverUnavailable
        rate = player.rate
        sleeping = player.sleep != nil
        shuffled = player.queue.isShuffled
        repeatMode = player.queue.repeatMode
    }

    /// The next speed of the car's one button: the presets in turn.
    static func nextRate(after rate: Double) -> Double {
        SpeedSteps.presets.first { $0 > rate + 0.01 } ?? SpeedSteps.presets[0]
    }
}
