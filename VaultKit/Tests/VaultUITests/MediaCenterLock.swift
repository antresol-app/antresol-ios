import Testing

/// `MPRemoteCommandCenter` and `MPNowPlayingInfoCenter` are process-wide.
/// Every suite that drives a player (audio or video) carries `.mediaCenter`,
/// so their tests run one at a time across suites, and a test can read the
/// real centers back without another suite's player switching them between
/// two awaits.
struct MediaCenterLock: TestTrait, SuiteTrait, TestScoping {
    var isRecursive: Bool { true }

    func provideScope(for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void) async throws {
        // the suite's own scope passes through; each test case takes the lock
        guard testCase != nil else { return try await function() }
        await Self.gate.acquire()
        do {
            try await function()
        } catch {
            await Self.gate.release()
            throw error
        }
        await Self.gate.release()
    }

    private static let gate = Gate()

    /// A FIFO lock for async code.
    private actor Gate {
        private var busy = false
        private var waiters: [CheckedContinuation<Void, Never>] = []

        func acquire() async {
            guard busy else {
                busy = true
                return
            }
            await withCheckedContinuation { waiters.append($0) }
        }

        func release() {
            if waiters.isEmpty {
                busy = false
            } else {
                waiters.removeFirst().resume()
            }
        }
    }
}

extension Trait where Self == MediaCenterLock {
    /// Runs the test alone among the suites that touch the shared media centers.
    static var mediaCenter: Self { MediaCenterLock() }
}
