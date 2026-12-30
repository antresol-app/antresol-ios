import Foundation
import Synchronization
import Testing
import VaultCore
@testable import VaultUI

@MainActor
private final class FakeTask: ContinuedTask {
    let progress = Progress()
    var onExpire: (@MainActor () -> Void)?
    var shown: [(title: String, subtitle: String)] = []
    var completed: [Bool] = []

    func update(title: String, subtitle: String) { shown.append((title, subtitle)) }
    func complete(success: Bool) { completed.append(success) }

    /// The system stops the task (the person's Stop or its own reasons).
    func expire() {
        let handler = onExpire
        onExpire = nil
        handler?()
    }
}

@MainActor
private final class FakeScheduler: ContinuedTaskScheduling {
    struct Refused: Error {}
    var refuse = false
    var submitted: [(identifier: String, title: String, subtitle: String)] = []
    var withdrawn: [String] = []

    func submit(identifier: String, title: String, subtitle: String) throws {
        if refuse { throw Refused() }
        submitted.append((identifier, title, subtitle))
    }

    func withdraw(identifier: String) { withdrawn.append(identifier) }
}

private final class Cancels: Sendable {
    private let keys = Mutex<[DownloadKey]>([])
    var all: [DownloadKey] { keys.withLock { $0 } }
    func add(_ key: DownloadKey) { keys.withLock { $0.append(key) } }
}

@MainActor
@Suite struct CopyPreparationTasksTests {
    private let scheduler = FakeScheduler()
    private let cancels = Cancels()

    private func make(now: @escaping () -> Date, pressure: Bool = false) -> CopyPreparationTasks {
        let tasks = CopyPreparationTasks(scheduler: scheduler, now: now, underPressure: { pressure })
        let cancels = cancels
        tasks.cancelSave = { cancels.add($0.key) }
        return tasks
    }

    private func preparation(_ id: Int64 = 1, _ title: String = "Дюна") -> Preparation {
        Preparation(account: "acc", key: DownloadKey(kind: .movie, id: id), title: title)
    }

    @Test func progressMapsToPerMilleUnits() {
        #expect(CopyPreparationTasks.progressUnits(0) == 0)
        #expect(CopyPreparationTasks.progressUnits(0.4567) == 457)
        #expect(CopyPreparationTasks.progressUnits(1) == 1000)
        #expect(CopyPreparationTasks.progressUnits(1.5) == 1000)
        #expect(CopyPreparationTasks.progressUnits(-0.1) == 0)
    }

    /// «Подготовка копии · 45 %» / "Preparing copy · 45 %", the app's own strings.
    @Test func subtitleIsThePreparingTextWithPercent() {
        #expect(CopyPreparationTasks.subtitle(0) == L10n.preparingCopy(0))
        #expect(CopyPreparationTasks.subtitle(0.456) == L10n.preparingCopy(45))
        #expect(CopyPreparationTasks.subtitle(1.2) == L10n.preparingCopy(100))
        #expect(L10n.translate("Подготовка копии", to: "en") == "Preparing copy")
    }

    @Test func oneTaskPerSaveFollowsItsProgressAndCompletes() {
        let tasks = make(now: { Date() })
        let a = preparation(1, "Дюна"), b = preparation(2, "Солярис")
        tasks.started(a)
        tasks.started(b)
        #expect(scheduler.submitted.map(\.title) == ["Дюна", "Солярис"])
        let ids = scheduler.submitted.map(\.identifier)
        #expect(Set(ids).count == 2)
        #expect(ids.allSatisfy { $0.hasPrefix(CopyPreparationTasks.identifierPrefix + ".") && !$0.hasSuffix("*") })
        tasks.progressed(a, fraction: 0.3)
        let task = FakeTask()
        tasks.run(task, identifier: ids[0])
        #expect(task.progress.totalUnitCount == 1000)
        #expect(task.progress.completedUnitCount == 300)
        #expect(task.shown.last?.title == "Дюна")
        tasks.progressed(a, fraction: 0.75)
        #expect(task.progress.completedUnitCount == 750)
        tasks.ended(a, .ready)
        #expect(task.completed == [true])
        #expect(task.progress.completedUnitCount == 1000)
        #expect(task.onExpire == nil)
        #expect(tasks.identifiers == [ids[1]])
    }

    @Test func endedBeforeTheSystemRanItWithdrawsTheRequest() {
        let tasks = make(now: { Date() })
        let a = preparation()
        tasks.started(a)
        let id = scheduler.submitted[0].identifier
        tasks.ended(a, .failed)
        #expect(scheduler.withdrawn == [id])
        // the system runs it anyway: it ends at once
        let task = FakeTask()
        tasks.run(task, identifier: id)
        #expect(task.completed == [false])
    }

    @Test func refusedSubmissionLeavesTheSaveAsBefore() {
        scheduler.refuse = true
        let tasks = make(now: { Date() })
        let a = preparation()
        tasks.started(a)
        tasks.progressed(a, fraction: 0.5)
        tasks.ended(a, .ready)
        #expect(tasks.identifiers.isEmpty)
        #expect(scheduler.withdrawn.isEmpty)
        #expect(cancels.all.isEmpty)
    }

    @Test func unknownTaskCompletesAtOnce() {
        let tasks = make(now: { Date() })
        let task = FakeTask()
        tasks.run(task, identifier: CopyPreparationTasks.identifierPrefix + ".leftover")
        #expect(task.completed == [false])
    }

    /// Stop in the system's UI while the progress moves: that save is cancelled.
    @Test func stopByPersonCancelsThatSave() async {
        let tasks = make(now: { Date() })
        let a = preparation(1), b = preparation(2)
        tasks.started(a)
        tasks.started(b)
        let task = FakeTask()
        tasks.run(task, identifier: scheduler.submitted[0].identifier)
        tasks.progressed(a, fraction: 0.2)
        task.expire()
        #expect(task.completed == [false])
        #expect(await eventually { cancels.all == [a.key] })
        // its end afterwards changes nothing; the other save is untouched
        tasks.ended(a, .cancelled)
        #expect(task.completed == [false])
        #expect(tasks.identifiers == [scheduler.submitted[1].identifier])
    }

    /// The system takes the time back (a stalled progress): the save goes on.
    @Test func expiryAfterStallKeepsTheSave() async {
        let now = Mutex(Date(timeIntervalSince1970: 1_000_000))
        let tasks = make(now: { now.withLock { $0 } })
        let a = preparation()
        tasks.started(a)
        let task = FakeTask()
        tasks.run(task, identifier: scheduler.submitted[0].identifier)
        now.withLock { $0 += ContinuedTaskStop.stallWindow + 1 }
        task.expire()
        #expect(task.completed == [false])
        try? await Task.sleep(for: .milliseconds(50))
        #expect(cancels.all.isEmpty)
        #expect(tasks.identifiers.isEmpty)
    }

    @Test func expiryUnderPressureKeepsTheSave() async {
        let tasks = make(now: { Date() }, pressure: true)
        let a = preparation()
        tasks.started(a)
        let task = FakeTask()
        tasks.run(task, identifier: scheduler.submitted[0].identifier)
        task.expire()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(cancels.all.isEmpty)
        #expect(task.completed == [false])
    }

    @Test func classifyStop() {
        #expect(ContinuedTaskStop.classify(progressCancelled: true, sinceLastProgress: 999, systemUnderPressure: true) == .byPerson)
        #expect(ContinuedTaskStop.classify(progressCancelled: false, sinceLastProgress: 3, systemUnderPressure: false) == .byPerson)
        #expect(ContinuedTaskStop.classify(progressCancelled: false, sinceLastProgress: 30, systemUnderPressure: false) == .bySystem)
        #expect(ContinuedTaskStop.classify(progressCancelled: false, sinceLastProgress: 3, systemUnderPressure: true) == .bySystem)
    }
}
