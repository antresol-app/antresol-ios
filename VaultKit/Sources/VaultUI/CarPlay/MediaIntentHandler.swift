#if canImport(Intents) && os(iOS)
import Intents
import VaultCore

/// «Play … in Antresol», «continue … in Antresol»: handled in the app, which
/// iOS starts in the background for it.
@MainActor
public final class MediaIntentHandler: NSObject, INPlayMediaIntentHandling {
    private let model: AppModel

    public init(model: AppModel) {
        self.model = model
    }

    public func handle(intent: INPlayMediaIntent) async -> INPlayMediaIntentResponse {
        await model.start()
        let search = intent.mediaSearch
        let catalog = CarCatalog(model: model)
        let item = intent.mediaItems?.first ?? intent.mediaContainer
        let action = await catalog.resolve(name: search?.mediaName ?? item?.title, kind: Self.kind(search?.mediaType ?? item?.type ?? .unknown),
                                           artist: search?.artistName ?? item?.artist)
        guard let action else { return INPlayMediaIntentResponse(code: .failureUnknownMediaType, userActivity: nil) }
        let started = await catalog.perform(action)
        return INPlayMediaIntentResponse(code: started ? .success : .failure, userActivity: nil)
    }

    static func kind(_ type: INMediaItemType) -> MediaKind {
        switch type {
        case .song: .song
        case .album: .album
        case .artist: .artist
        case .playlist: .playlist
        case .audioBook: .audiobook
        default: .any
        }
    }
}
#endif
