import SwiftUI

extension EnvironmentValues {
    /// False inside a tab the TabView keeps alive but does not show (MainView sets it).
    @Entry var tabShown = true
}

extension View {
    /// Runs `reload` when the library changed (`AppModel.libraryVersion`), for a screen
    /// that is shown: a tab behind another waits until it is on screen again, and a
    /// change that comes while a reload runs cancels it for the newer one. The screen's
    /// own first load is not repeated.
    func reloadOnLibraryChange(_ model: AppModel, _ reload: @escaping () async -> Void) -> some View {
        modifier(LibraryReload(model: model, reload: reload))
    }
}

private struct LibraryReload: ViewModifier {
    var model: AppModel
    var reload: () async -> Void
    @Environment(\.tabShown) private var shown
    /// The library version the screen's data is as of.
    @State private var seen: Int

    init(model: AppModel, reload: @escaping () async -> Void) {
        self.model = model
        self.reload = reload
        _seen = State(initialValue: model.libraryVersion)
    }

    private struct Key: Equatable {
        var version: Int
        var shown: Bool
    }

    func body(content: Content) -> some View {
        content.task(id: Key(version: model.libraryVersion, shown: shown)) {
            let version = model.libraryVersion
            guard shown, seen != version else { return }
            await reload()
            // cancelled (hidden, or a newer change): the data is not as of this version
            if !Task.isCancelled { seen = version }
        }
    }
}
