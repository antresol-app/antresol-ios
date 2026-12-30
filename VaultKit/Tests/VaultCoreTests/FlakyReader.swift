import Foundation
import Synchronization
@testable import VaultCore

/// A store's reader that fails with `error` until `heal()`: a file that is
/// there but cannot be read for now (protected data before the first unlock
/// after a restart, a process out of file descriptors).
final class FlakyReader: Sendable {
    /// The two errors that pass: no permission (protected data), too many open files.
    static let passing: [any Error] = [CocoaError(.fileReadNoPermission), POSIXError(.EMFILE)]

    private let error: Mutex<(any Error)?>

    init(_ error: any Error) {
        self.error = Mutex(error)
    }

    func heal() { error.withLock { $0 = nil } }

    var read: AtomicFile.Reader {
        { url in
            if let error = self.error.withLock({ $0 }) { throw error }
            return try AtomicFile.contents(of: url)
        }
    }
}
