import Foundation

/// Whole-file writes that never leave a half-written file behind.
public enum AtomicFile {
    /// Writes to a temporary file in the same directory, then swaps it in.
    /// `permissions` (e.g. 0o600) is set on the temporary file first, so the
    /// final file never exists with wider permissions.
    public static func write(_ data: Data, to url: URL, permissions: Int? = nil) throws {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let temp = dir.appending(path: ".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        var attributes: [FileAttributeKey: Any] = [:]
        if let permissions { attributes[.posixPermissions] = permissions }
        guard fm.createFile(atPath: temp.path(percentEncoded: false), contents: data, attributes: attributes) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: temp.path(percentEncoded: false)])
        }
        do {
            if fm.fileExists(atPath: url.path(percentEncoded: false)) {
                _ = try fm.replaceItemAt(url, withItemAt: temp)
            } else {
                try fm.moveItem(at: temp, to: url)
            }
        } catch {
            try? fm.removeItem(at: temp)
            throw error
        }
    }

    /// A stored file's bytes; nil when there is no such file. It throws when
    /// the file is there but cannot be read (an I/O error, protected data,
    /// no file descriptor left): see `Stored.unread`.
    public static func contents(of url: URL) throws -> Data? {
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return nil }
        return try Data(contentsOf: url)
    }

    /// How a store reads its file (`contents(of:)`; tests pass one that fails).
    public typealias Reader = @Sendable (URL) throws -> Data?

    /// What a store found in its file.
    public enum Stored<Value: Sendable>: Sendable {
        /// No file yet.
        case absent
        case value(Value)
        /// There, but it could not be read now: protected data before the
        /// first unlock after a restart, no file descriptor left, an I/O
        /// error. Such an error can pass, so the file stays where it is: the
        /// store starts empty in memory and writes nothing over the file
        /// until a later read succeeds (it reads again before each write).
        case unread(any Error)
        /// Read, but its bytes do not decode (damage, a newer build's
        /// schema): moved aside to `<name>.<suffix>`, so the next write does
        /// not replace it unseen.
        case damaged(any Error)
    }

    /// Reads and decodes a store's file by the rule of `Stored`.
    public static func load<Value: Sendable>(_ url: URL, aside suffix: String, read: Reader = { try AtomicFile.contents(of: $0) },
                                             decode: (Data) throws -> Value) -> Stored<Value> {
        let data: Data?
        do {
            data = try read(url)
        } catch {
            return .unread(error)
        }
        guard let data else { return .absent }
        do {
            return .value(try decode(data))
        } catch {
            setAside(url, suffix: suffix)
            return .damaged(error)
        }
    }

    /// Thrown by a write asked for while the store's file is `Stored.unread`.
    public struct Unread: Error {
        public init() {}
    }

    /// Moves a file that does not decode to `<name>.<suffix>` (replacing an
    /// older one), so the next write does not overwrite it unseen.
    public static func setAside(_ url: URL, suffix: String) {
        let aside = url.appendingPathExtension(suffix)
        try? FileManager.default.removeItem(at: aside)
        try? FileManager.default.moveItem(at: url, to: aside)
    }

    /// Keeps a file or directory out of iCloud/iTunes backups.
    public static func excludeFromBackup(_ url: URL) throws {
        var url = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }
}
