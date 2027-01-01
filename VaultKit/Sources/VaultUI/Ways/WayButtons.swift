import SwiftUI
import VaultCore

/// What a page's action row shows of the addons' ways, and what a tap does.
/// Where the page has no «Смотреть» of its own, the main button is the split
/// «Смотреть ▾» (`WaySplitButton`): its way is the title's default and its
/// menu lists the ways to watch and the step-by-step choice.
struct WayBar {
    var watch: [WayEntry]
    var keep: [WayEntry]
    /// A transfer under way, by way.
    var look: (WayEntry) -> WayProgressLook? = { _ in nil }
    /// The way whose run is under way for this very title (`WayEntry.id`): its button shows the spinner.
    var busy: String?
    /// A run is under way somewhere (one at a time): the buttons wait, none but `busy` spins.
    var locked = false
    /// The way picked for this title last (`WayEntry.id`); nil: none was.
    var remembered: String?
    /// A tap: `choose` false runs it at once (the addon's remembered or best
    /// choice), true opens the step-by-step choice.
    var run: (WayEntry, _ choose: Bool) -> Void = { _, _ in }
    /// A row of the main button's menu: the way becomes this title's default and runs at once.
    var pick: (WayEntry) -> Void = { _ in }
    var cancel: (WayEntry) -> Void = { _ in }
    /// What can start the title, best first, when the server says (a title the library lacks).
    var offers: BestOffer?

    var isEmpty: Bool { watch.isEmpty && keep.isEmpty }

    /// The way the main button runs: the one picked for the title, else the first to watch.
    var current: WayEntry? { watch.first { $0.id == remembered } ?? watch.first }

    /// A tap on a way's button. A «watch» way runs at once (the addon's
    /// remembered or best choice; it asks for a choice itself when it needs
    /// one). A «keep» way puts something on the server, so its tap always
    /// opens the choice (quality, release) first, as the web's button does:
    /// «quick» is never used for it.
    func tap(_ entry: WayEntry) {
        run(entry, entry.way.role == .keep)
    }

}

/// The page's main button where the library has no file for the title:
/// «Смотреть» runs the title's default way at once, and the round chevron beside it
/// opens a system menu: what can start the title when the server says (`OfferMenuItems`), else
/// each way to watch with its few words (`WayChoiceItems`); the default ticked, a pick making it
/// the default and running it, then «Озвучка и качество…», the step-by-step
/// choice. A long press on the main button opens the same menu. The button itself says only
/// «Смотреть»: what it starts is the menu's ticked row.
struct WaySplitButton: View {
    var bar: WayBar
    var fill = true
    /// The main button's words: «Смотреть», or the Family's place («Продолжить с 12:00 · Семья»).
    var title = L10n.watch

    /// What the chevron's menu had at the touch that opened it, and the row ticked. An open menu grows upwards: a row that came then
    /// would push the others from under the finger. The next touch takes the rows anew.
    @State private var held: (rows: [OfferRow], ticked: String?)?

    /// Offers start from «Смотреть» only: a button that names a place goes on from it.
    private var offers: BestOffer? { title == L10n.watch ? bar.offers : nil }

    var body: some View {
        if let current = bar.current {
            let busy = bar.busy == current.id || offers?.busy == true
            let waiting = bar.locked || bar.busy != nil || offers?.busy == true
            PlayRow {
                ActionButton(title, systemImage: "play.fill", role: .primary, fill: fill, busy: busy) { play(current) }
                    .disabled(waiting)
                    .contextMenu { items(current, now) }
                    .accessibilityIdentifier("way-primary")
            } circles: {
                Menu { items(current, held ?? now) } label: { Image(systemName: "chevron.down").iconGlyph() }
                    .menuIndicator(.hidden)
                    // best first from the top, wherever the menu opens
                    .menuOrder(.fixed)
                    .iconButtonStyle()
                    .tint(Tokens.Colors.label)
                    // the touch that opens it (a tap never ends here: the menu takes it)
                    .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in held = now })
                    // a press that only waits: a row can still be picked
                    .disabled(bar.locked || bar.busy != nil || offers?.locked == true)
                    .help(L10n.waysMenu)
                    .accessibilityLabel(L10n.waysMenu)
                    .accessibilityIdentifier("item-ways")
            }
        }
    }

    private func play(_ current: WayEntry) {
        guard let offers else { return bar.run(current, false) }
        offers.press {
            // a way picked by hand for this title, else the one the button runs
            bar.run(bar.watch.first { $0.id == offers.chosenWay } ?? current, false)
        }
    }

    private var now: (rows: [OfferRow], ticked: String?) { (offers?.rows ?? [], offers?.shown?.id) }

    @ViewBuilder private func items(_ current: WayEntry, _ list: (rows: [OfferRow], ticked: String?)) -> some View {
        if let offers, !list.rows.isEmpty {
            OfferMenuItems(offers: offers, rows: list.rows, ticked: list.ticked, ways: bar.watch, choose: choose)
        } else {
            WayChoiceItems(ways: bar.watch, current: current, pick: pick, choose: choose)
        }
    }

    /// «Озвучка и качество…»: a way's own choice by steps.
    private func choose(_ entry: WayEntry) {
        offers?.stopWaiting()
        bar.run(entry, true)
    }

    private func pick(_ entry: WayEntry) {
        offers?.chose(way: entry.id)
        bar.pick(entry)
    }
}

/// «Включить онлайн · <voice>» beside a slow start: the main button once `mainAfter` has passed without a picture.
/// Nothing starts by itself.
struct InsteadButton: View {
    var instead: OfferInstead
    var fill = false
    var action: () -> Void

    @State private var main = false

    var body: some View {
        ActionButton(instead.title, role: main ? .primary : .secondary, fill: fill, action: action)
            .lineLimit(1)
            .task(id: instead.since) {
                let left = OfferInstead.mainAfter - Date().timeIntervalSince(instead.since)
                if left > 0 { try? await Task.sleep(for: .seconds(left)) }
                if !Task.isCancelled { main = instead.isMain(at: Date()) }
            }
            .accessibilityIdentifier("offer-instead")
    }
}

/// The rows of the main button's menu (and of an episode's long-press menu): a
/// row for each way to watch — its words and the few under them — the title's
/// default ticked; a row makes its way the default and runs it. Then
/// «Озвучка и качество…», the step-by-step choice of the default way.
struct WayChoiceItems: View {
    var ways: [WayEntry]
    var current: WayEntry?
    var pick: (WayEntry) -> Void
    var choose: (WayEntry) -> Void

    var body: some View {
        Section {
            ForEach(ways) { way in
                // a row always runs, the ticked one too (a tap on the default is «Смотреть»)
                Toggle(isOn: Binding(get: { way.id == current?.id }, set: { _ in pick(way) })) {
                    Text(way.way.label)
                    if let hint = way.way.hint { Text(hint) }
                }
                .accessibilityIdentifier("way-choice")
            }
        }
        if let current {
            Section {
                Button { choose(current) } label: { Text(L10n.wayAudioQuality) }
                    .accessibilityIdentifier("way-audio-quality")
            }
        }
    }
}

/// The rows of a way menu beside a page (or an episode) the library plays: `entries` run (a
/// «watch» way at once, a «keep» way through its choice), then a section with one
/// «Озвучка и качество…» row for each «watch» way of `choosing`, which opens that way's
/// step-by-step choice; the way's words follow it only where there are several ways.
struct WayMenuItems: View {
    var entries: [WayEntry]
    var choosing: [WayEntry]
    var run: (WayEntry, _ choose: Bool) -> Void

    /// The row that opens `entry`'s choice among `among` ways.
    static func chooseLabel(_ entry: WayEntry, among count: Int) -> String {
        count > 1 ? L10n.wayAudioQuality + " · " + entry.way.label : L10n.wayAudioQuality
    }

    var body: some View {
        if !entries.isEmpty {
            Section {
                ForEach(entries) { entry in
                    Button { run(entry, false) } label: {
                        Label(entry.way.label, systemImage: WayIcon.systemImage(entry.way.icon, role: entry.way.role))
                    }
                }
            }
        }
        // a «keep» way always opens the choice: its row above is that
        let manual = choosing.filter { $0.way.role == .watch }
        if !manual.isEmpty {
            Section {
                ForEach(manual) { entry in
                    Button { run(entry, true) } label: {
                        Label(Self.chooseLabel(entry, among: manual.count), systemImage: "list.bullet")
                    }
                }
            }
        }
    }
}
