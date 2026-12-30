import SwiftUI

/// The clock of the one small part of a page that moves with time (a programme's
/// progress, the guide's now line): its content is built again every `every`
/// seconds, the page around it is not. A whole list or grid in a
/// `TimelineView` rebuilt every row for a progress bar.
struct NowClock<Content: View>: View {
    var every: TimeInterval
    @ViewBuilder var content: (Date) -> Content

    var body: some View {
        TimelineView(.periodic(from: .now, by: every)) { context in
            content(context.date)
        }
    }
}
