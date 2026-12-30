import SwiftUI

#if os(iOS)
import UIKit

/// The system page control (`UIPageControl`) as the TV app's hero has it: the
/// current page is a pill that fills while its time runs (`UIPageControlTimerProgress`),
/// a tap on either side or a drag over the dots turns the page, VoiceOver
/// reads «Страница 2 из 8» and adjusts it. The control is the system's, so the
/// dots look as the system draws them (it is given the width it asks for).
///
/// With `interval` the control keeps the clock: after that long on a page it
/// asks `onAdvance` for the next one (and starts over on the page it lands on,
/// whoever turned it: a dot, a swipe, the clock). `running` false (the page is
/// scrolled away) holds the clock where it is; no `interval` (Reduce Motion):
/// plain dots, nothing advances by itself.
struct PageDots: UIViewRepresentable {
    var count: Int
    var current: Int
    var interval: Duration?
    var running = true
    /// A tap or a drag on the dots chose this page.
    var onSelect: (Int) -> Void
    /// The clock ran out: this is the page that follows.
    var onAdvance: (Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIPageControl {
        let control = UIPageControl()
        control.backgroundStyle = .minimal
        control.allowsContinuousInteraction = true
        control.hidesForSinglePage = true
        control.pageIndicatorTintColor = UIColor(Tokens.Colors.label3)
        control.currentPageIndicatorTintColor = UIColor(Tokens.Colors.label)
        control.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        control.setContentCompressionResistancePriority(.required, for: .horizontal)
        return control
    }

    func updateUIView(_ control: UIPageControl, context: Context) {
        let c = context.coordinator
        c.onSelect = onSelect
        c.onAdvance = onAdvance
        if control.numberOfPages != count { control.numberOfPages = count }
        let page = min(max(current, 0), max(count - 1, 0))
        let moved = control.currentPage != page
        if moved { control.currentPage = page }
        guard let interval else {
            control.progress = nil
            c.progress = nil
            return
        }
        let progress = c.progress ?? c.makeProgress(interval)
        if control.progress !== progress { control.progress = progress }
        // a page turned from outside (a swipe): its time starts over
        if moved { progress.currentProgress = 0 }
        if running, !progress.isRunning { progress.resumeTimer() }
        if !running, progress.isRunning { progress.pauseTimer() }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIPageControl, context: Context) -> CGSize? {
        uiView.sizeThatFits(CGSize(width: proposal.width ?? .greatestFiniteMagnitude, height: Tokens.Control.pageDotsHeight))
    }

    final class Coordinator: NSObject, UIPageControlTimerProgressDelegate {
        var onSelect: (Int) -> Void = { _ in }
        var onAdvance: (Int) -> Void = { _ in }
        var progress: UIPageControlTimerProgress?

        func makeProgress(_ interval: Duration) -> UIPageControlTimerProgress {
            let seconds = Double(interval.components.seconds) + Double(interval.components.attoseconds) / 1e18
            let p = UIPageControlTimerProgress(preferredDuration: seconds)
            p.resetsToInitialPageAfterEnd = true
            p.delegate = self
            progress = p
            return p
        }

        @objc func changed(_ control: UIPageControl) {
            progress?.currentProgress = 0
            onSelect(control.currentPage)
        }

        func pageControlTimerProgress(_ progress: UIPageControlTimerProgress, shouldAdvanceToPage page: Int) -> Bool {
            onAdvance(page)
            return true
        }
    }
}
#endif
