import Foundation
import Testing
@testable import VaultUI

/// The video player's controls: a tap brings them up, the side buttons do
/// not (the Apple TV app on iOS: only the system's volume HUD shows).
@MainActor
@Suite struct VideoChromeVisibilityTests {
    private func hidden() -> VideoChromeVisibility {
        var v = VideoChromeVisibility()
        v.hide()
        return v
    }

    @Test func tapOnHiddenPictureShowsControls() {
        var v = hidden()
        #expect(!v.shown(held: false))
        v.tapped(playing: true, held: false)
        #expect(v.shown(held: false))
    }

    @Test func tapWhilePlayingHidesControlsAndClosesVolume() {
        var v = VideoChromeVisibility()
        v.openVolume()
        v.tapped(playing: true, held: false)
        #expect(!v.shown(held: false))
        #expect(!v.volumeOpen)
    }

    @Test func sideButtonsLeaveHiddenControlsHidden() {
        var v = hidden()
        v.systemVolumeChanged()
        #expect(!v.shown(held: false), "a volume press brought the controls up")
        #expect(!v.volumeOpen, "a volume press opened the player's volume")
    }

    @Test func sideButtonsDoNotChangeShownControls() {
        var v = VideoChromeVisibility()
        let before = v
        v.systemVolumeChanged()
        #expect(v == before)
    }

    /// VoiceOver and Switch Control cannot reach hidden controls: neither the 3 s nor a tap takes them away.
    @Test func anAssistiveTechnologyKeepsTheControlsUp() {
        let held = VideoChromeVisibility.held(paused: false, menuOpen: false, assistive: true)
        var film = hidden()
        #expect(film.shown(held: held))
        film.tapped(playing: true, held: held)
        #expect(film.shown(held: held))

        var live = LiveOverlay()
        live.timedOut()
        #expect(live.showsBanner(held: held))
        live.tapped(playing: true, held: held)
        #expect(live.showsBanner(held: held))

        // without one they go
        let free = VideoChromeVisibility.held(paused: false, menuOpen: false, assistive: false)
        #expect(!hidden().shown(held: free) && !live.showsBanner(held: free))
    }

    // A track menu holds the controls; a close after the hold let go (iOS
    // tells it seconds late) changes nothing; the closing tap is swallowed.
    @Test func menuHoldIgnoresALateClose() {
        let t0 = Date(timeIntervalSince1970: 1000)
        var m = PlayerMenuHold()
        let opened = m.presented(true, now: t0)
        #expect(!opened)
        #expect(m.open && m.swallowsTap(now: t0))
        let closed = m.presented(false, now: t0)
        #expect(closed && !m.open)
        #expect(m.swallowsTap(now: t0.addingTimeInterval(0.3)))
        #expect(!m.swallowsTap(now: t0.addingTimeInterval(1)))
        _ = m.presented(true, now: t0)
        m.release()
        let late = m.presented(false, now: t0.addingTimeInterval(20))
        #expect(!late, "a late close brought the controls back")
        #expect(!m.swallowsTap(now: t0.addingTimeInterval(20)))
    }

    /// The simulator never reports a menu closing: the first tap to reach the picture was its
    /// closing tap, the next one hides the controls (it was swallowed too until `holdMax`).
    @Test func theFirstTapAfterAMenuOpenedClosesItAndTheNextHides() {
        let t0 = Date(timeIntervalSince1970: 1000)
        var m = PlayerMenuHold()
        _ = m.presented(true, now: t0)
        let closing = m.tapped(now: t0.addingTimeInterval(2))
        #expect(closing, "the closing tap hid the controls with the menu")
        #expect(!m.open)
        let behind = m.tapped(now: t0.addingTimeInterval(2.3))
        #expect(behind, "a tap right behind it is still the closing one")
        let hides = m.tapped(now: t0.addingTimeInterval(4))
        #expect(!hides, "the tap that hides the controls was swallowed")
        // the close iOS tells much later changes nothing
        let late = m.presented(false, now: t0.addingTimeInterval(9))
        #expect(!late)
        let after = m.tapped(now: t0.addingTimeInterval(9.1))
        #expect(!after)
    }

    @Test func aTapWithNoMenuIsNotSwallowed() {
        var m = PlayerMenuHold()
        let swallowed = m.tapped(now: Date(timeIntervalSince1970: 1000))
        #expect(!swallowed)
    }
}
