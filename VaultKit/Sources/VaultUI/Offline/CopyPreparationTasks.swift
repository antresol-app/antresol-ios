import Foundation
import os
import VaultCore

/// What `CopyPreparationTasks` needs of a running `BGContinuedProcessingTask`
/// (tests fake it).
@MainActor
public protocol ContinuedTask: AnyObject {
    var progress: Progress { get }
    func update(title: String, subtitle: String)
    /// Called once when the system stops the task: the person tapped Stop in
    /// its UI, or the system took the time back.
    var onExpire: (@MainActor () -> Void)? { get set }
    func complete(success: Bool)
}

/// Submits and withdraws continued-processing task requests (tests fake it).
@MainActor
public protocol ContinuedTaskScheduling: AnyObject {
    /// Throws when the system refuses (the app is not in the foreground, the
    /// person turned background work off, the simulator).
    func submit(identifier: String, title: String, subtitle: String) throws
    func withdraw(identifier: String)
}

/// Why a continued-processing task was stopped. The system says only that it
/// expired: the person tapping Stop in its UI and the system taking the time
/// back (a task that looks stalled, heat, Low Power Mode) reach the same
/// handler. The engine reports every change of the server's progress, so a
/// task whose progress moved recently and with no pressure on the system was
/// stopped by the person.
public enum ContinuedTaskStop: Equatable, Sendable {
    /// Stop in the system's UI: the save is cancelled.
    case byPerson
    /// The system took the time back: the save goes on as before the task
    /// (polls whenever iOS lets the process run, `PreparationGrace`).
    case bySystem

    /// Progress unchanged this long looks stalled to the system.
    public static let stallWindow: TimeInterval = 30

    public static func classify(progressCancelled: Bool, sinceLastProgress: TimeInterval, systemUnderPressure: Bool) -> Self {
        if progressCancelled { return .byPerson }
        if systemUnderPressure || sinceLastProgress >= stallWindow { return .bySystem }
        return .byPerson
    }
}

/// Keeps a device copy's preparation watched while the app is in the
/// background, with the system's progress UI («Подготовка копии · 45 %»
/// under the title being saved), so the file download starts as soon as the
/// copy is ready (iOS 26 `BGContinuedProcessingTask`).
///
/// One task per save: the wildcard identifier (`<bundle>.device-copy.*`)
/// lets each save submit its own, so the system UI names each title, Stop
/// cancels exactly that save, and saves beyond what the system runs at once
/// wait in its queue (`strategy = .queue`). A request can only be submitted
/// while the app is in the foreground: a save started in the background (the
/// season queue's next episode after a background wake) gets none and is
/// watched as before (`PreparationGrace`, background session wakes).
@MainActor
public final class CopyPreparationTasks {
    /// The identifier prefix; Info.plist permits `<prefix>.*` (and nothing else).
    public nonisolated static var identifierPrefix: String { AppIdentifiers.bundleID + ".device-copy" }
    /// Units of the task's `Progress` (per mille: the server's progress is a fraction).
    static let units: Int64 = 1000

    private struct Item {
        var preparation: Preparation
        var identifier: String
        var fraction: Double = 0
        var changedAt: Date
        var task: ContinuedTask?
    }

    private let scheduler: ContinuedTaskScheduling
    private let now: () -> Date
    private let underPressure: () -> Bool
    private var items: [UUID: Item] = [:]
    /// Ended before the system ran their task: completed as soon as it does.
    private var endedEarly: [String: PreparationEnd] = [:]
    /// The save to cancel (the engine's `cancelSave`).
    public var cancelSave: (@Sendable (Preparation) async -> Void)?
    private let log = Logger(subsystem: AppIdentifiers.logSubsystem, category: "copy-task")

    public init(scheduler: ContinuedTaskScheduling, now: @escaping () -> Date = Date.init,
                underPressure: @escaping () -> Bool = CopyPreparationTasks.systemUnderPressure) {
        self.scheduler = scheduler
        self.now = now
        self.underPressure = underPressure
    }

    /// Heat or Low Power Mode: the system may take the time back.
    public nonisolated static func systemUnderPressure() -> Bool {
        let info = ProcessInfo.processInfo
        return info.thermalState == .serious || info.thermalState == .critical || info.isLowPowerModeEnabled
    }

    /// The task's progress units for a fraction (0…1, clamped).
    static func progressUnits(_ fraction: Double) -> Int64 {
        Int64((min(max(fraction, 0), 1) * Double(units)).rounded())
    }

    /// The system UI's subtitle: «Подготовка копии · 45 %».
    static func subtitle(_ fraction: Double) -> String {
        L10n.preparingCopy(Int((min(max(fraction, 0), 1) * 100).rounded(.down)))
    }

    /// Identifiers with a submitted request or a running task (tests).
    var identifiers: [String] { items.values.map(\.identifier).sorted() }

    // MARK: the engine's preparations

    func started(_ p: Preparation) {
        let identifier = Self.identifierPrefix + "." + p.id.uuidString.replacingOccurrences(of: "-", with: "")
        do {
            try scheduler.submit(identifier: identifier, title: p.title, subtitle: Self.subtitle(0))
            items[p.id] = Item(preparation: p, identifier: identifier, changedAt: now())
        } catch {
            // not in the foreground, or background work is off: the copy is watched as before
            log.info("copy task not submitted: \(String(describing: error), privacy: .public)")
        }
    }

    func progressed(_ p: Preparation, fraction: Double) {
        guard var item = items[p.id] else { return }
        item.fraction = fraction
        item.changedAt = now()
        items[p.id] = item
        if let task = item.task { show(fraction, title: p.title, on: task) }
    }

    func ended(_ p: Preparation, _ end: PreparationEnd) {
        guard let item = items.removeValue(forKey: p.id) else { return }
        if let task = item.task {
            if end == .ready { task.progress.completedUnitCount = Self.units }
            task.onExpire = nil
            task.complete(success: end == .ready)
        } else {
            // not run yet: withdrawn; should the system run it anyway, it ends at once
            scheduler.withdraw(identifier: item.identifier)
            endedEarly[item.identifier] = end
        }
    }

    // MARK: the system's tasks

    /// The system runs the task submitted for a preparation.
    public func run(_ task: ContinuedTask, identifier: String) {
        if let end = endedEarly.removeValue(forKey: identifier) {
            task.complete(success: end == .ready)
            return
        }
        guard let id = items.first(where: { $0.value.identifier == identifier })?.key, var item = items[id] else {
            // a task left over from an earlier process: its preparation is not watched here
            task.complete(success: false)
            return
        }
        item.task = task
        item.changedAt = now()
        items[id] = item
        task.progress.totalUnitCount = Self.units
        show(item.fraction, title: item.preparation.title, on: task)
        task.onExpire = { [weak self, weak task] in
            guard let self, let task else { return }
            self.expired(id, task: task)
        }
    }

    private func show(_ fraction: Double, title: String, on task: ContinuedTask) {
        task.progress.completedUnitCount = Self.progressUnits(fraction)
        task.update(title: title, subtitle: Self.subtitle(fraction))
    }

    private func expired(_ id: UUID, task: ContinuedTask) {
        guard let item = items.removeValue(forKey: id) else {
            task.complete(success: false)
            return
        }
        let stop = ContinuedTaskStop.classify(progressCancelled: task.progress.isCancelled,
                                              sinceLastProgress: now().timeIntervalSince(item.changedAt),
                                              systemUnderPressure: underPressure())
        log.info("copy task stopped \(stop == .byPerson ? "by the person" : "by the system", privacy: .public)")
        task.complete(success: false)
        guard stop == .byPerson, let cancelSave else { return }
        let preparation = item.preparation
        Task { await cancelSave(preparation) }
    }
}

/// The engine's observer: hops to the main actor.
private struct MainActorObserver: PreparationObserver {
    let tasks: CopyPreparationTasks

    func preparationStarted(_ preparation: Preparation) async {
        await tasks.started(preparation)
    }

    func preparationProgressed(_ preparation: Preparation, fraction: Double) async {
        await tasks.progressed(preparation, fraction: fraction)
    }

    func preparationEnded(_ preparation: Preparation, _ end: PreparationEnd) async {
        await tasks.ended(preparation, end)
    }
}

extension CopyPreparationTasks {
    /// Follows `engine`'s preparations; Stop cancels the save in it.
    public func attach(to engine: DownloadEngine) async {
        cancelSave = { [weak engine] p in await engine?.cancelSave(p.key, accountKey: p.account) }
        await engine.setPreparationObserver(MainActorObserver(tasks: self))
    }
}

#if os(iOS)
import BackgroundTasks
import UIKit

/// `BGContinuedProcessingTask` as a `ContinuedTask`.
@MainActor
private final class SystemContinuedTask: ContinuedTask {
    private let task: BGContinuedProcessingTask
    var onExpire: (@MainActor () -> Void)?

    init(_ task: BGContinuedProcessingTask) {
        self.task = task
        task.expirationHandler = { [weak self] in
            Task { @MainActor [weak self] in self?.expire() }
        }
    }

    private func expire() {
        guard let handler = onExpire else { return }
        onExpire = nil
        handler()
    }

    var progress: Progress { task.progress }

    func update(title: String, subtitle: String) {
        task.updateTitle(title, subtitle: subtitle)
    }

    func complete(success: Bool) {
        task.expirationHandler = nil
        task.setTaskCompleted(success: success)
    }
}

/// `BGTaskScheduler` for continued-processing requests.
@MainActor
private final class SystemContinuedScheduler: ContinuedTaskScheduling {
    struct NotInForeground: Error {}
    struct NotRegistered: Error {}
    /// Identifiers with a launch handler (registering one twice is an assertion too).
    private var registered: Set<String> = []

    func submit(identifier: String, title: String, subtitle: String) throws {
        // the request is made on behalf of the foreground app only
        guard UIApplication.shared.applicationState == .active else { throw NotInForeground() }
        // A continued-processing handler is registered for the composed
        // identifier itself, when the work is asked for (WWDC25 «Finish tasks
        // in the background»); Info.plist's `<prefix>.*` only permits it. A
        // submit with no handler registered for that exact identifier is an
        // Objective-C assertion: the app aborts (TestFlight 1.3.0, 14.12), so
        // nothing is submitted unless the registration took.
        if !registered.contains(identifier) {
            let ok = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
                MainActor.assumeIsolated {
                    guard let task = task as? BGContinuedProcessingTask else {
                        task.setTaskCompleted(success: false)
                        return
                    }
                    CopyPreparationTasks.shared.run(SystemContinuedTask(task), identifier: task.identifier)
                }
            }
            guard ok else { throw NotRegistered() }
            registered.insert(identifier)
        }
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: title, subtitle: subtitle)
        request.strategy = .queue
        try BGTaskScheduler.shared.submit(request)
    }

    func withdraw(identifier: String) {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
    }
}

extension CopyPreparationTasks {
    /// The app's one instance (registered with the system once).
    public static let shared = CopyPreparationTasks(scheduler: SystemContinuedScheduler())

    /// Follows `engine`'s preparations (each one's launch handler is
    /// registered when its task is asked for: `SystemContinuedScheduler`).
    public func install(_ engine: DownloadEngine) {
        Task { await attach(to: engine) }
    }
}
#endif
