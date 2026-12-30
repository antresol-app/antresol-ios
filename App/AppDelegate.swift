import VaultCore
import VaultUI

/// Makes the download engine (and with it the background URLSession) when the
/// process starts, before any scene: a background relaunch for finished
/// transfers has no scene. Accounts come from `AccountStore`, transfers from
/// the session's task descriptions, never from `AppModel`. Demo mode
/// (screenshots) gets none.
private func makeDownloadEngine() -> DownloadEngine? {
    #if DEBUG
    guard DemoMode.from() == nil else { return nil }
    #endif
    let engine = DownloadEngine.makeDefault(defaults: .standard)
    Task { await engine.reattach() }
    return engine
}

#if os(iOS)
import Intents
import UIKit

/// The iOS app delegate (`UIApplicationDelegateAdaptor`).
final class AppDelegate: NSObject, UIApplicationDelegate, AppPlatform {
    private(set) var downloadEngine: DownloadEngine?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        downloadEngine = makeDownloadEngine()
        // a copy's preparation keeps being watched in the background, in the system's progress UI
        if let downloadEngine { CopyPreparationTasks.shared.install(downloadEngine) }
        AppPlatforms.register(self)
        // here, not at the window's appearance: the car may be the only scene
        VaultApp.shared.platform = self
        return true
    }

    /// Siri's «play … in Antresol», answered in the app's own process.
    func application(_ application: UIApplication, handlerFor intent: INIntent) -> Any? {
        intent is INPlayMediaIntent ? MediaIntentHandler(model: VaultApp.shared) : nil
    }

    /// iOS relaunched the app for the downloads session: the handler is
    /// called on the main queue once the session has delivered its events.
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        guard identifier == AppIdentifiers.downloadsSession, let downloadEngine else {
            completionHandler()
            return
        }
        // called once the engine has adopted every file of this launch
        let handler = MainThreadHandler(completionHandler)
        Task { await downloadEngine.setEventsCompletion { handler.call() } }
        // a finished episode may start the season's next one, whose copy the server then
        // makes: the wake's few seconds are stretched while it does (PreparationGrace)
        Task {
            try? await Task.sleep(for: .seconds(2))
            await PreparationGrace.hold(downloadEngine)
        }
    }
}

/// The system's completion handler, called back on the main thread (the
/// transport calls it from `DispatchQueue.main`).
private final class MainThreadHandler: @unchecked Sendable {
    private let handler: () -> Void

    init(_ handler: @escaping () -> Void) {
        self.handler = handler
    }

    nonisolated func call() {
        MainActor.assumeIsolated { handler() }
    }
}
#else
import AppKit

/// The macOS app delegate (`NSApplicationDelegateAdaptor`). macOS has no
/// background relaunch: the engine reattaches to the session's tasks at
/// the next launch.
final class AppDelegate: NSObject, NSApplicationDelegate, AppPlatform {
    private(set) var downloadEngine: DownloadEngine?

    func applicationWillFinishLaunching(_ notification: Notification) {
        // one window: no window tabs (their «+» would open a second one)
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        downloadEngine = makeDownloadEngine()
        AppPlatforms.register(self)
        VaultApp.shared.platform = self
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
#endif
