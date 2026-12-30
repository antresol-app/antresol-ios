import Foundation
import VaultCore
#if os(iOS)
import UIKit
#endif

/// Holds the process up while the server is still making device copies, as
/// long as iOS allows a background task (about 30 s), so a copy that becomes
/// ready right after the person leaves the app, or right after a background
/// wake started the next episode of a season, starts its download then
/// instead of when the app is opened again. The polls themselves run whenever
/// the process runs (`DeviceCopyPreparer`); this only keeps it running a
/// little longer. Nothing on macOS (the app is not suspended there).
@MainActor
public enum PreparationGrace {
    #if os(iOS)
    private static var task: UIBackgroundTaskIdentifier = .invalid
    private static var watcher: Task<Void, Never>?
    #endif

    /// Begins the grace if `engine` is preparing copies (idempotent); it ends
    /// when the preparations end or iOS says the time is up.
    public static func hold(_ engine: DownloadEngine) async {
        #if os(iOS)
        guard await engine.hasPreparations, task == .invalid else { return }
        task = UIApplication.shared.beginBackgroundTask(withName: "device-copy") { end() }
        guard task != .invalid else { return }
        watcher = Task { @MainActor in
            while !Task.isCancelled, await engine.hasPreparations {
                try? await Task.sleep(for: .seconds(1))
            }
            end()
        }
        #endif
    }

    private static func end() {
        #if os(iOS)
        watcher?.cancel()
        watcher = nil
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
        #endif
    }
}
