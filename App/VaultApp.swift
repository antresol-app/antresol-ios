import SwiftUI
import VaultUI
#if os(iOS)
import VaultVoice
#endif

@main
struct VaultApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    #else
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    #endif
    /// The process's one model: the window and the CarPlay screen share it.
    static let shared: AppModel = makeModel()
    @State private var model: AppModel = VaultApp.shared

    /// The demo's model (Debug builds with `-VaultDemo 1`), or the real one.
    private static func makeModel() -> AppModel {
        #if DEBUG
        if let demo = DemoMode.from() { return demo.makeModel() }
        #endif
        let model = AppModel(defaults: .standard, responseCache: .standard())
        model.widgets = HomeScreenWidgets()
        #if os(iOS)
        // «Смотреть вместе»: the voice room (LiveKit); the package alone never loads it
        model.togetherRoom = LiveKitRoom.connect
        #endif
        return model
    }

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
                #if os(macOS)
                .frame(minWidth: 720, minHeight: 520)
                #endif
        }
        .commands { MacCommands(model: model) }
        #if os(macOS)
        .defaultSize(width: 1280, height: 800)
        #endif
    }
}
