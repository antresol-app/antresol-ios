#if DEBUG && os(macOS)
import AppKit
import os
import VaultCore

/// `-VaultSnapshotPath <png>`: after 2 s and the next idle run-loop pass,
/// writes the key window's content view as a PNG and quits
/// (on a Mac). Next to it, `<png>.menu.txt` lists the
/// playback menu items (Space, ←, →, ⌘W) with their enabled state, so a
/// shot of the player shows that the keyboard commands are live.
@MainActor
enum WindowSnapshot {
    static func capture(to path: String, model: AppModel? = nil) async {
        let log = Logger(subsystem: AppIdentifiers.logSubsystem, category: "snapshot")
        // a menu bar and focused values exist only for the active app
        NSApp.activate(ignoringOtherApps: true)
        (NSApp.windows.first { $0.isVisible })?.makeKeyAndOrderFront(nil)
        try? await Task.sleep(for: .seconds(2))
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            RunLoop.main.perform(inModes: [.default]) { done.resume() }
        }
        guard let window = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible }),
              let view = window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else {
            log.error("snapshot: no window")
            exit(2)
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        await writeMenuState(to: path + ".menu.txt", model: model)
        guard let png = rep.representation(using: .png, properties: [:]) else {
            log.error("snapshot: PNG encoding failed")
            exit(3)
        }
        do {
            try png.write(to: URL(fileURLWithPath: path), options: .atomic)
        } catch {
            log.error("snapshot: \(String(describing: error), privacy: .public)")
            exit(4)
        }
        NSApp.terminate(nil)
    }

    /// One line per playback command: title, key, enabled.
    private static func writeMenuState(to path: String, model: AppModel?) async {
        let keys: [String: String] = [" ": "space", String(UnicodeScalar(NSLeftArrowFunctionKey)!): "left",
                                      String(UnicodeScalar(NSRightArrowFunctionKey)!): "right", "w": "cmd-w"]
        var lines = model.map { ["command target: \($0.hasCommandTarget)"] } ?? []
        lines.append("app active: \(NSApp.isActive), key window: \(NSApp.keyWindow != nil)")
        func items() {
            for top in NSApp.mainMenu?.items ?? [] {
                guard let menu = top.submenu else { continue }
                for item in menu.items where item.keyEquivalentModifierMask.subtracting(.function).isEmpty || item.keyEquivalent == "w" {
                    guard let key = keys[item.keyEquivalent] else { continue }
                    lines.append("\(item.title)\t\(key)\t\(item.isEnabled ? "enabled" : "disabled")")
                }
            }
        }
        items()
        // a real Space through the main menu, as the keyboard sends it
        if let model, let video = model.video,
           let space = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                        windowNumber: NSApp.keyWindow?.windowNumber ?? 0, context: nil,
                                        characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49) {
            let before = video.wantsPlay
            NSApp.sendEvent(space)
            lines.append("space key: playing \(before) -> \(video.wantsPlay)")
            // and after the player closes, Space belongs to text fields again
            video.close()
            try? await Task.sleep(for: .milliseconds(600))
            lines.append("after close: command target \(model.hasCommandTarget)")
            items()
        }
        try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
    }
}
#endif
