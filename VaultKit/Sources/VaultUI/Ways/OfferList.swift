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

    /// The quiet end of a row: where it comes from, or that it has to be fetched first; "" when the row's words say it.
    var sourceText: String {
        prepares ? L10n.offerPrepare : rowTitle == label ? "" : label
    }
}

/// The list behind the chevron beside «Смотреть»: what can start the title, best first (the one «Смотреть» starts
/// ticked), then «Озвучка и качество…», today's choice by steps. Rows that come while it is open are added below.
struct OfferList: View {
    var offers: BestOffer
    var ways: WayBar
    var current: WayEntry
    var close: () -> Void

    @State private var held: [OfferRow] = []
    /// «Озвучка и качество…» with several ways shows them first.
    @State private var showsWays = false
    /// What a row was tapped for, done once the list is gone: a player cannot come up over it.
    @State private var then: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // the rows scroll where they do not fit; the last row stays in sight under them
            ViewThatFits(in: .vertical) {
                rows
                ScrollView { rows }
            }
            Divider()
                .padding(.vertical, Tokens.Spacing.s1)
            last
        }
        .padding(.vertical, Tokens.Spacing.s2)
        .frame(idealWidth: Tokens.Control.offerListWidth, maxWidth: Tokens.Control.offerListWidth)
        .presentationCompactAdaptation(.popover)
        .onAppear { held = offers.rows }
        .onChange(of: offers.rows) { _, rows in held = OfferRules.addBelow(held, rows) }
        .onDisappear { then?() }
    }

    /// The offers, or (after «Озвучка и качество…») the menu of the ways, as it is without offers.
    private var rows: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsWays {
                ForEach(ways.watch) { entry in
                    OfferMenuRow(title: entry.way.label, under: entry.way.hint, ticked: entry.id == current.id) {
                        then = {
                            offers.chose(way: entry.id)
                            ways.pick(entry)
                        }
                        close()
                    }
                }
            } else {
                let ticked = offers.shown?.id
                ForEach(held) { row in
                    OfferListRow(offer: row.offer, ticked: row.id == ticked) {
                        then = { offers.pick(row) }
                        close()
                    }
                }
            }
        }
    }

    /// «Озвучка и качество…»: today's choice by steps, of the way at once or after a pick among several. It reads the
    /// same on both pages of the list.
    private var last: some View {
        let opensWays = !showsWays && ways.watch.count > 1
        return OfferMenuRow(title: L10n.wayAudioQuality, chevron: opensWays) {
            if opensWays { showsWays = true } else { choose(current) }
        }
        .accessibilityIdentifier("offer-other")
    }

    private func choose(_ entry: WayEntry) {
        then = {
            offers.stopWaiting()
            ways.run(entry, true)
        }
        close()
    }
}

/// One offer: what it is and, quiet at the end, where it comes from. The words are one text, so what a source does
/// not say leaves no hole.
struct OfferListRow: View {
    var offer: RankedOffer
    var ticked: Bool
    var action: () -> Void

    var body: some View {
        OfferMenuRow(title: offer.rowTitle, end: offer.sourceText, ticked: ticked, action: action)
            .accessibilityIdentifier("offer-row")
    }
}

/// A row of the list, as a system menu draws its own: the tick's column first on every row, so all the words start at
/// one line, then one line of words and a quiet end. Every row is as tall as the next: long words are cut, never
/// wrapped. Only the accessibility text sizes put the end under the words.
struct OfferMenuRow: View {
    var title: String
    var under: String?
    var end = ""
    var ticked = false
    var chevron = false
    var action: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let large = typeSize.isAccessibilitySize
        Button(action: action) {
            HStack(spacing: Tokens.Spacing.s2) {
                Image(systemName: "checkmark")
                    .font(Tokens.Typography.body.weight(.semibold))
                    .foregroundStyle(Tokens.Colors.accent)
                    .opacity(ticked ? 1 : 0)
                    .frame(width: Tokens.Spacing.s5)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Tokens.Spacing.s0_5) {
                    Text(title).font(Tokens.Typography.body).lineLimit(large ? 3 : 1)
                    if let under, !under.isEmpty { quiet(under) }
                    if large, !end.isEmpty { quiet(end) }
                }
                // what it is matters more than where it comes from: the end is cut first
                .layoutPriority(1)
                Spacer(minLength: Tokens.Spacing.s2)
                if !large, !end.isEmpty { quiet(end).frame(minWidth: Tokens.Control.offerEndMin, alignment: .trailing) }
                if chevron {
                    Image(systemName: "chevron.right")
                        .font(Tokens.Typography.body.weight(.semibold))
                        .foregroundStyle(Tokens.Colors.label3)
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(Tokens.Colors.label)
            .multilineTextAlignment(.leading)
            .padding(.leading, Tokens.Spacing.s3)
            .padding(.trailing, Tokens.Spacing.s4)
            .padding(.vertical, under == nil && !large ? 0 : Tokens.Spacing.s1)
            .frame(maxWidth: .infinity, minHeight: Tokens.Control.minHit, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerHover(.highlight)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(ticked ? .isSelected : [])
    }

    private func quiet(_ text: String) -> some View {
        Text(text)
            .font(Tokens.Typography.caption)
            .foregroundStyle(Tokens.Colors.label2)
            .lineLimit(1)
    }
}
