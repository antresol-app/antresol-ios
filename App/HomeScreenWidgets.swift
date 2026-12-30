import Foundation
import os
import VaultCore
import VaultUI
import WidgetKit

/// Leaves the session in the shared Keychain group and has the widgets drawn again.
final class HomeScreenWidgets: WidgetBridge {
    private let store = KeychainWidgetSessionStore.shared()
    private let log = Logger(subsystem: AppIdentifiers.logSubsystem, category: "widgets")

    func show(_ session: WidgetSession?) {
        guard let store else { return }
        do {
            if try store.load() == session { return }
            try store.save(session)
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            log.error("widget session: \(String(describing: error), privacy: .public)")
        }
    }

    func refresh() { WidgetCenter.shared.reloadAllTimelines() }
}
