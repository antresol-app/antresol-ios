import Foundation

public enum DeviceIdentity {
    static let idKey = "vault.device.id"

    /// The kind of device, as `UIDevice.current.userInterfaceIdiom` tells it (VaultUI reads it).
    public enum Idiom: Sendable {
        case phone, pad, other
    }

    /// What the app tells the server it runs on (`DeviceInfo.platform`): an iPhone is `ios`, an iPad `ipados`.
    /// Anything else is `other`, which the server keeps and never offers as a TV.
    public static func platform(idiom: Idiom) -> String {
        switch idiom {
        case .phone: "ios"
        case .pad: "ipados"
        case .other: "other"
        }
    }

    /// This install as the server sees it. The id is a UUID kept in
    /// `defaults`; `name` comes from VaultUI (the device model on iOS, the
    /// Mac's name, or what the user typed as «Имя устройства»); `platform`
    /// is `platform(idiom:)`.
    public static func current(defaults: UserDefaults, name: String, platform: String) -> DeviceInfo {
        let id: String
        if let saved = defaults.string(forKey: idKey), !saved.isEmpty {
            id = saved
        } else {
            id = UUID().uuidString
            defaults.set(id, forKey: idKey)
        }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        return DeviceInfo(id: id, name: name, model: hardwareModel(), version: version ?? "0.0.0", platform: platform)
    }

    /// `hw.machine` on iOS (e.g. iPhone17,3), `hw.model` on macOS (e.g. Mac15,3).
    public static func hardwareModel() -> String {
        #if os(iOS)
        let key = "hw.machine"
        #else
        let key = "hw.model"
        #endif
        var size = 0
        guard sysctlbyname(key, nil, &size, nil, 0) == 0, size > 0 else { return "unknown" }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(key, &buffer, &size, nil, 0) == 0 else { return "unknown" }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}
