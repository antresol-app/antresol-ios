import Foundation

/// «Экономия трафика»: a per-device switch (a hotel's slow Wi-Fi, a thin
/// mobile link). On, every video the app asks the server for plays at 480p
/// (about 2 Мбит/с, the server's `480` preset, internal/api/playback_quality.go):
/// whatever «Качество» says, and whatever the file's own probed bitrate (a
/// file whose bitrate is unknown has no cap of its own, so the play caps
/// carry one too). The player's «Качество» choice is kept as it was: it
/// applies again when the switch goes off.
public enum DataSaver {
    /// The device's switch (UserDefaults, default off).
    public static let key = "vault.player.dataSaver"
    /// The server's quality preset the saver plays at.
    public static let quality = "480"
    /// The caps sent along with it: 480 lines, 2 Мбит/с.
    public static let maxHeight = 480
    public static let maxBitrate: Int64 = 2_000_000

    public static func isOn(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: key)
    }

    /// What is sent in place of `selected` («auto», «original», «1080», «720», «480»):
    /// with the saver on, the 480p preset (it stays 480p); off, the choice as it is.
    public static func effectiveQuality(_ selected: String, on: Bool) -> String {
        on ? quality : selected
    }

    public static func effectiveQuality(_ selected: String, defaults: UserDefaults = .standard) -> String {
        effectiveQuality(selected, on: isOn(defaults))
    }

    /// The play caps with the saver's: no taller than 480 lines, no faster than
    /// 2 Мбит/с (a cap the caps already had, if lower, stays). Off: as they are.
    public static func caps(_ caps: ClientCaps, on: Bool) -> ClientCaps {
        guard on else { return caps }
        var capped = caps
        capped.maxHeight = min(caps.maxHeight ?? maxHeight, maxHeight)
        capped.maxBitrate = min(caps.maxBitrate ?? maxBitrate, maxBitrate)
        return capped
    }
}
