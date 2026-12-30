import SwiftUI
import Testing
@testable import VaultUI

/// Drags the system takes away (Notification Center, a call), and how far a zoomed page goes.
@MainActor
@Suite struct DragTests {
    /// A slider lets go once: where the finger lifted, or when the touch is over without that.
    @Test func aHeldDragLetsGoOnce() {
        var hold = DragHold()
        hold.moved()
        hold.moved()
        let taken = hold.over()
        #expect(taken, "a touch the system took left the slider held")
        let again = hold.over()
        #expect(!again)

        hold.moved()
        hold.ended()
        let lifted = hold.over()
        #expect(!lifted, "a finger that lifted was cancelled too")
    }

    @Test func aSwipeTheSystemTookSpringsBack() {
        let swipe = SwipeDown()
        swipe.down = true
        swipe.drag = 80
        #expect(swipe.cancelled())
        // the next drag decides its own direction
        #expect(swipe.down == nil)

        // one that ended (it closes the player, still pulled down) is left alone
        #expect(!swipe.cancelled())

        // a sideways one never moved the player, but is forgotten too
        swipe.drag = 0
        swipe.down = false
        #expect(!swipe.cancelled())
        #expect(swipe.down == nil)
    }

    /// The page's edges in stage points after a zoom about `anchor` and a pan.
    private func edges(_ offset: CGFloat, scale: CGFloat, anchor: CGFloat, length: CGFloat) -> (start: CGFloat, end: CGFloat) {
        let start = anchor * length * (1 - scale) + offset
        return (start, start + length * scale)
    }

    /// Pulled as far as it goes, the zoomed page stops with its edge at the stage's edge, wherever the double tap was.
    @Test(arguments: [0, 0.1, 0.5, 1]) func aZoomedPageReachesItsEdges(at: Double) {
        let size = CGSize(width: 400, height: 800), anchor = UnitPoint(x: at, y: 1 - at)
        for scale in [2.5, 1.4] as [CGFloat] {
            let far = ComicStage.panned(CGSize(width: -9999, height: -9999), scale: scale, anchor: anchor, size: size)
            #expect(abs(edges(far.width, scale: scale, anchor: anchor.x, length: 400).end - 400) < 0.01)
            #expect(abs(edges(far.height, scale: scale, anchor: anchor.y, length: 800).end - 800) < 0.01)
            let near = ComicStage.panned(CGSize(width: 9999, height: 9999), scale: scale, anchor: anchor, size: size)
            #expect(abs(edges(near.width, scale: scale, anchor: anchor.x, length: 400).start) < 0.01)
            #expect(abs(edges(near.height, scale: scale, anchor: anchor.y, length: 800).start) < 0.01)
        }
        // inside, it stays where the finger put it
        let still = ComicStage.panned(.zero, scale: 2.5, anchor: anchor, size: size)
        #expect(still == .zero)
    }

    /// Pinched smaller, a page pulled aside comes back with it.
    @Test func aPinchBringsThePageBack() {
        let size = CGSize(width: 400, height: 800)
        let pulled = ComicStage.panned(CGSize(width: -300, height: 0), scale: 2.5, anchor: .center, size: size)
        #expect(pulled.width == -300)
        #expect(abs(ComicStage.panned(pulled, scale: 1.5, anchor: .center, size: size).width + 100) < 0.01)
        #expect(ComicStage.panned(pulled, scale: 1, anchor: .center, size: size) == .zero)
    }
}
