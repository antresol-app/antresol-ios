import Foundation

/// A save whose device copy the server is preparing (the entry is
/// `.preparing`): one per save, a new one when the save starts over.
public struct Preparation: Sendable, Hashable {
    /// This preparation alone (a save started again gets another).
    public let id: UUID
    /// `ServerAccount.storageKey`.
    public let account: String
    public let key: DownloadKey
    /// The title being saved (`DownloadRequest.title`).
    public let title: String

    public init(id: UUID = UUID(), account: String, key: DownloadKey, title: String) {
        self.id = id
        self.account = account
        self.key = key
        self.title = title
    }
}

/// How a preparation ended.
public enum PreparationEnd: Sendable, Hashable {
    /// Every copy is ready: the file download has begun.
    case ready
    /// The copy failed (the entry shows the error).
    case failed
    /// The save was cancelled or removed.
    case cancelled
}

/// Follows the engine's device-copy preparations (the app shows them in the
/// system's background-task UI: `CopyPreparationTasks`).
public protocol PreparationObserver: Sendable {
    func preparationStarted(_ preparation: Preparation) async
    /// `fraction`: 0…1 over all the save's copies, as `OfflineEntry.prepareProgress`.
    func preparationProgressed(_ preparation: Preparation, fraction: Double) async
    func preparationEnded(_ preparation: Preparation, _ end: PreparationEnd) async
}
