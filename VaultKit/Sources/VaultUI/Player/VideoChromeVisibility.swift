import Foundation

/// When the video player's controls show; VideoPlayerView keeps the timers
/// (the 3 s hide, the volume's 5 s hold) and asks this what each event does.
struct VideoChromeVisibility: Equatable {
    /// Up until the 3 s hide runs out.
    var visible = true
    /// The volume capsule is open: it holds the controls up.
    var volumeOpen = false

    /// The controls show; `held` is what else holds them up (paused, a
    /// scrub, an open track menu, an error, VoiceOver).
    func shown(held: Bool) -> Bool { visible || volumeOpen || held }

    /// What holds a player's controls up besides the timer (the film's and the
    /// channel's). `assistive`: VoiceOver or Switch Control is on, and hidden
    /// controls are out of its reach.
    static func held(paused: Bool, scrubbing: Bool = false, menuOpen: Bool, failed: Bool = false, assistive: Bool) -> Bool {
        paused || scrubbing || menuOpen || failed || assistive
    }

    /// Something asked for the controls (the view restarts the 3 s hide).
    mutating func show() { visible = true }

    /// The 3 s ran out.
    mutating func hide() { visible = false }

    /// A tap on the picture (touch screen): it hides the controls while
    /// playing, shows them otherwise; an open volume closes with them.
    mutating func tapped(playing: Bool, held: Bool) {
        let wasShown = shown(held: held)
        volumeOpen = false
        visible = !(wasShown && playing)
    }

    mutating func openVolume() { volumeOpen = true }

    /// Closes the volume; true when it was open (the controls then show again for 3 s).
    @discardableResult mutating func closeVolume() -> Bool {
        guard volumeOpen else { return false }
        volumeOpen = false
        visible = true
        return true
    }

    /// The side buttons (or Control Center) moved the volume: nothing here
    /// changes. As in the Apple TV app the picture stays clear and the
    /// system's own volume HUD shows the level; an open capsule's track
    /// follows it by itself (and keeps the HUD away while it shows).
    mutating func systemVolumeChanged() {}
}

/// A player's track menu and its controls (VideoPlayerView, LivePlayerView):
/// while open it holds them up. iOS does not always tell a menu went away —
/// the close can come many seconds late, or never —, so the hold lets go
/// after `holdMax` and a close that comes after that changes nothing (it
/// used to bring the controls back long after the menu was gone); the tap
/// that closed a menu is not a tap on the picture.
struct PlayerMenuHold: Equatable {
    /// The longest a menu keeps the controls up.
    static let holdMax: Duration = .seconds(10)
    /// A tap this soon after a menu closed was the tap that closed it (seconds).
    static let closeTap: TimeInterval = 0.6

    private(set) var open = false
    private(set) var closedAt = Date.distantPast

    /// The menu appeared (true) or went away (false); true when the
    /// controls should show again for their 3 s (a close that counts).
    mutating func presented(_ isOpen: Bool, now: Date = .now) -> Bool {
        if isOpen {
            open = true
            return false
        }
        // already let go (a pick, the hold ran out): a late close changes nothing
        guard open else { return false }
        open = false
        closedAt = now
        return true
    }

    /// A pick in the menu (it closes with it), or `holdMax` ran out.
    mutating func release() { open = false }

    /// A tap on the picture now only closes (or just closed) the menu.
    func swallowsTap(now: Date = .now) -> Bool {
        open || now.timeIntervalSince(closedAt) < Self.closeTap
    }

    /// A tap reached the picture: true when it was only the menu's closing
    /// tap (the controls stay). A menu that is really open takes every touch
    /// itself, so the first tap to arrive while `open` is the one that closed
    /// it: the menu is shut from then on, however late iOS reports it (it
    /// did not at all in the simulator: the next tap, the one that hides the
    /// controls, was swallowed as well until `holdMax` ran out).
    mutating func tapped(now: Date = .now) -> Bool {
        guard swallowsTap(now: now) else { return false }
        if open {
            open = false
            closedAt = now
        }
        return true
    }
}
