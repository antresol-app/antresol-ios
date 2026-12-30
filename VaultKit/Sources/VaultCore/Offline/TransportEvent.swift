import Foundation

/// Which asset a transfer is, written into the task's `taskDescription`
/// as `{"a":"<storageKey>","k":"<kind>:<id>","i":<assetIndex>,"p":"<localBase>"}`.
/// A relaunched app maps the background session's tasks back to the
/// manifest from it alone.
public struct TransferID: Codable, Hashable, Sendable, CustomStringConvertible {
    /// `ServerAccount.storageKey`.
    public var account: String
    public var key: DownloadKey
    /// The asset's index in the entry.
    public var asset: Int
    /// The asset's `localBase`.
    public var path: String

    public init(account: String, key: DownloadKey, asset: Int, path: String) {
        self.account = account
        self.key = key
        self.asset = asset
        self.path = path
    }

    private enum CodingKeys: String, CodingKey {
        case account = "a", key = "k", asset = "i", path = "p"
    }

    /// Parses a task description; nil for anything else.
    public init?(description: String) {
        guard let value = try? JSONDecoder().decode(TransferID.self, from: Data(description.utf8)) else { return nil }
        self = value
    }

    /// The JSON text.
    public var description: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}

/// What the background session reports, in the order it happened.
public enum TransportEvent: Sendable {
    /// `expected` is -1 when the size is unknown (a transcode).
    case progress(taskID: Int, written: Int64, expected: Int64)
    /// The body is at `movedTo` (moved there before the delegate returned),
    /// whatever the status: the engine decides what to keep.
    case finished(taskID: Int, description: String, httpStatus: Int, contentType: String?, retryAfter: TimeInterval?, movedTo: URL)
    /// No body. `forceQuit`: the user swiped the app away, so iOS cancelled
    /// the transfer.
    case failed(taskID: Int, description: String, code: URLError.Code?, resumeData: Data?, forceQuit: Bool)
    /// The session has delivered everything it had for a background launch.
    /// The engine calls the system's completion handler once it has handled
    /// every event before this one (so the files are adopted before iOS may
    /// suspend the app).
    case allEventsDelivered

    /// The `code` of a transfer whose file could not be written because the
    /// device is full (ENOSPC underneath): not one URLSession uses.
    public static let outOfSpace = URLError.Code(rawValue: -3_028)
}

/// A live task of the session, as it was made (maybe by an earlier run of the app).
public struct TransportTask: Sendable {
    public var id: Int
    public var description: String
    /// The address it asks (nil: not known).
    public var url: URL?
    public var allowsCellular: Bool?

    public init(id: Int, description: String, url: URL? = nil, allowsCellular: Bool? = nil) {
        self.id = id
        self.description = description
        self.url = url
        self.allowsCellular = allowsCellular
    }
}

/// The download transport: a background `URLSession` in the app, a fake in tests.
public protocol BackgroundTransport: Sendable {
    var events: AsyncStream<TransportEvent> { get }
    /// Starts a download task and returns its id. With `resumeData` the
    /// task continues where that one stopped, asking as `request` and
    /// `allowsCellular` say now; data that cannot be used so is dropped and
    /// the task starts from zero.
    /// `notBefore`: the session does not begin it earlier (a retry's wait).
    func start(_ request: URLRequest, description: String, resumeData: Data?, allowsCellular: Bool, notBefore: Date?) -> Int
    /// Cancels a task, with resume data when asked and possible (its
    /// `.failed` event carries the data too).
    func cancel(_ id: Int, produceResumeData: Bool) async -> Data?
    /// The session's live tasks.
    func allTasks() async -> [TransportTask]
}

/// What the transport writes next to a downloaded file in `.incoming`
/// (`<file>.json`), so a file whose `.finished` event was never handled (the
/// app was suspended or killed first) can still be adopted at the next launch.
public struct IncomingSidecar: Codable, Sendable, Hashable {
    public var description: String
    public var status: Int
    public var contentType: String?

    public init(description: String, status: Int, contentType: String?) {
        self.description = description
        self.status = status
        self.contentType = contentType
    }

    /// `<file>.json`.
    public static func url(for file: URL) -> URL {
        file.deletingLastPathComponent().appending(path: file.lastPathComponent + ".json")
    }
}
