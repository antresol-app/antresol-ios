import Foundation
import MediaPlayer
import VaultCore

/// The picture of a video or a channel's programme on the lock screen, in
/// Control Center and on AirPlay: loaded once for what plays, off the main
/// actor; `onChange` publishes the info again with it. Music and books have
/// their own (`NowPlayingBridge.setArtwork`).
@MainActor
final class NowPlayingArtwork {
    /// Where a picture is looked for: the image references in their order, and
    /// the saved title's own cover (before them when `localFirst`, else last).
    struct Source: Equatable {
        var refs: [String]
        var saved: String?
        var localFirst = false

        init(refs: [String?], saved: String? = nil, localFirst: Bool = false) {
            self.refs = refs.compactMap { $0 }.filter { !$0.isEmpty }
            self.saved = saved
            self.localFirst = localFirst
        }
    }

    private(set) var image: MPMediaItemArtwork?
    private var source: Source?
    private var task: Task<Void, Never>?

    /// The next episode has the same series' poster: the picture stays, nothing is loaded.
    func set(_ new: Source, local: LocalMedia, api: APIClient, onChange: @escaping @MainActor () -> Void) {
        if new == source || (image != nil && !new.refs.isEmpty && new.refs == source?.refs) { return }
        let had = image != nil
        source = new
        image = nil
        task?.cancel()
        if had { onChange() }
        task = Task { [weak self] in
            guard let found = await Self.load(new, local: local, api: api), !Task.isCancelled else { return }
            guard let self, self.source == new else { return }
            self.image = NowPlayingBridge.artwork(found)
            onChange()
        }
    }

    func clear() {
        task?.cancel()
        task = nil
        source = nil
        image = nil
    }

    /// Waits for the picture being loaded (tests).
    func settle() async { await task?.value }

    private static func load(_ source: Source, local: LocalMedia, api: APIClient) async -> PlatformImage? {
        if source.localFirst, let image = await saved(source, local: local, api: api) { return image }
        for ref in source.refs {
            guard !Task.isCancelled else { return nil }
            let url = imageURL(server: await api.resolver.ready(), ref: ref, width: NowPlayingBridge.artworkPixels)
            if let url, let image = await NowPlayingBridge.loadCover(.remote(url), api: api) { return image }
        }
        return source.localFirst ? nil : await saved(source, local: local, api: api)
    }

    private static func saved(_ source: Source, local: LocalMedia, api: APIClient) async -> PlatformImage? {
        guard let key = source.saved, let file = await local.localCover(key: key) else { return nil }
        return await NowPlayingBridge.loadCover(.local(file), api: api)
    }
}
