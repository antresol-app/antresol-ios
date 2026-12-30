import Foundation
import Observation
import SwiftUI
import VaultCore

/// «Смотреть вместе» from the player: the profiles that may be asked to watch this title (asked when the sheet
/// opens), which of them are marked, and the start. Nobody is marked when it opens: «Позвать» waits,
/// disabled, for the first pick. A grey profile is not markable; a tap on it says why.
@MainActor @Observable
final class TogetherInviteModel: Identifiable {
    struct Services {
        var people: (Int64) async throws -> [TogetherPerson]
        var start: (Int64, [Int64]) async throws -> Void
        /// A 401 reaches the app.
        var consume: (Error) -> Bool = { _ in false }
    }

    let id = UUID()
    let itemId: Int64
    let title: String
    /// Where the title is now (seconds): the others come in there.
    let place: Double
    private(set) var phase: TogetherInviteSheet.Phase = .loading
    private(set) var selection: Set<Int64> = []
    private(set) var explained: Int64?
    private(set) var starting = false
    private(set) var error: String?
    @ObservationIgnored private let services: Services

    init(itemId: Int64, title: String, place: Double, services: Services) {
        self.itemId = itemId
        self.title = title
        self.place = place
        self.services = services
    }

    func load() async {
        phase = .loading
        do {
            let people = try await services.people(itemId)
            guard !Task.isCancelled else { return }
            phase = .people(people)
            // nobody is asked until he is picked
            selection = []
        } catch {
            if error is CancellationError || Task.isCancelled { return }
            if services.consume(error) { return }
            phase = .failed
        }
    }

    /// A face: marks or unmarks a profile that may watch it; a grey one explains itself.
    func tap(_ person: TogetherPerson) {
        error = nil
        guard person.ok else {
            explained = explained == person.id ? nil : person.id
            return
        }
        explained = nil
        if selection.contains(person.id) { selection.remove(person.id) } else { selection.insert(person.id) }
    }

    /// «Позвать (N)»: true when the session started.
    func invite() async -> Bool {
        guard !selection.isEmpty, !starting else { return false }
        starting = true
        error = nil
        defer { starting = false }
        do {
            try await services.start(itemId, selection.sorted())
            return true
        } catch {
            if !services.consume(error) { self.error = AppModel.message(for: error, fallback: L10n.togetherInviteFailed) }
            return false
        }
    }
}

extension TogetherInviteModel {
    /// The sheet for the title that plays.
    convenience init?(controller: VideoPlayerController, model: AppModel) {
        guard let item = controller.item, let api = model.api else { return nil }
        self.init(itemId: item.id, title: [controller.subtitle, controller.title].compactMap { $0 }.joined(separator: " · "),
                  place: controller.currentAbsolute(), services: .init(
                    people: { try await api.togetherPeople(itemId: $0) },
                    start: { [weak model] itemId, invite in try await model?.startTogether(itemId: itemId, invite: invite) },
                    consume: { [weak model] in model?.consume($0) ?? false }))
    }
}

/// The invitation sheet of a title that plays: the model's state in the sheet's parts.
struct TogetherInviteSheetHost: View {
    var model: TogetherInviteModel
    var onStarted: () -> Void
    var onClose: () -> Void

    var body: some View {
        TogetherInviteSheet(title: model.title, place: L10n.togetherFrom(L10n.clock(model.place)), phase: model.phase,
                            selection: model.selection, explained: model.explained, starting: model.starting, error: model.error,
                            onTap: { model.tap($0) },
                            onInvite: { Task { if await model.invite() { onStarted() } } },
                            onRetry: { Task { await model.load() } },
                            onClose: onClose)
            .task { await model.load() }
    }
}
