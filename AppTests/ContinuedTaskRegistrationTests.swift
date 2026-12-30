#if os(iOS)
import BackgroundTasks
import Foundation
import Testing

/// TestFlight 1.3.0 (14.12) aborted at the first download: the launch handler
/// was registered for the Info.plist wildcard (`<bundle>.device-copy.*`) and
/// the request submitted with a composed identifier, which BGTaskScheduler
/// treats as a submission without registration (an Objective-C assertion).
/// The app now registers the composed identifier itself before submitting;
/// this checks that contract on the system API, in the app's own process.
@Suite struct ContinuedTaskRegistrationTests {
    @Test @MainActor func aComposedIdentifierRegistersAndSubmitsWithoutAborting() throws {
        let bundle = try #require(Bundle.main.bundleIdentifier)
        let id = bundle + ".device-copy." + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let ok = BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: .main) { task in
            task.setTaskCompleted(success: true)
        }
        #expect(ok)
        let request = BGContinuedProcessingTaskRequest(identifier: id, title: "Test", subtitle: "0 %")
        request.strategy = .fail
        // the simulator may refuse the request (unavailable); what matters is no abort
        do { try BGTaskScheduler.shared.submit(request) } catch {}
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: id)
    }
}
#endif
