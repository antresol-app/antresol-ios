import SwiftUI
import VaultCore

/// The words of an offer's sound: its name, else that it is the original, its studio, kind or language; "" when
/// unknown.
extension RankedOffer {
    var soundText: String {
        if !voice.isEmpty, !VoiceWords.sayNothing(voice) { return voice }
        if original { return L10n.offerOriginal }
        if !studio.isEmpty { return studio }
        switch dub {
        case "dub": return L10n.offerDubbed
        case "multi": return L10n.offerMultiVoice
        case "single": return L10n.offerSingleVoice
        default:
            guard !voiceLang.isEmpty else { return "" }
            let name = L10n.languageNames[voiceLang.lowercased()] ?? L10n.locale.localizedString(forLanguageCode: voiceLang) ?? ""
            return name.prefix(1).uppercased() + name.dropFirst()
        }
    }

    /// A row's words: «1080p HDR · Дубляж», of them what is known; where it comes from when nothing is.
    var rowTitle: String {
        let known = [quality, soundText].filter { !$0.isEmpty }.joined(separator: " · ")
        return known.isEmpty ? label : known
    }

    /// The quiet line under a row: where it comes from, or that it has to be fetched first; "" when the row's words say it.
    var sourceText: String {
        prepares ? L10n.offerPrepare : rowTitle == label ? "" : label
    }
}

/// The rows of the menu beside «Смотреть» where the server says what can start the title, best first: the one
/// «Смотреть» starts is ticked, a row plays and is the title's choice from now on. Then «Озвучка и качество…», the
/// choice by steps, of the one way or of each in a menu of its own. The system draws all of it (`Menu`): nothing here
/// has a size of its own.
struct OfferMenuItems: View {
    var offers: BestOffer
    /// What the menu shows: the model's rows, or those it was opened with.
    var rows: [OfferRow]
    /// The id of the row «Смотреть» starts.
    var ticked: String?
    var ways: [WayEntry]
    var choose: (WayEntry) -> Void

    var body: some View {
        // where every row comes from is said only where it tells the rows apart
        let sources = Set(rows.map(\.offer.sourceText)).count > 1
        Section {
            ForEach(rows) { row in
                Toggle(isOn: Binding(get: { row.id == ticked }, set: { _ in offers.pick(row) })) {
                    Text(row.offer.rowTitle)
                    if sources, !row.offer.sourceText.isEmpty { Text(row.offer.sourceText) }
                }
            }
        } header: {
            if !offers.missingVoice.isEmpty { Text(L10n.offerNoHabit(offers.missingVoice)) }
        }
        Section {
            if ways.count > 1 {
                Menu {
                    ForEach(ways) { way in Button(way.way.label) { choose(way) } }
                } label: {
                    // a menu in a menu is named without the «…» of a row that opens a window
                    Text(L10n.wayAudioQuality.replacing("…", with: ""))
                }
            } else if let way = ways.first {
                Button { choose(way) } label: { Text(L10n.wayAudioQuality) }
            }
        }
    }
}
