import SwiftUI
import Testing
import UIKit
import VaultCore
@testable import VaultUI

/// The sizes the system's own glass gives the controls. The package's snapshots draw a flat stand-in of the glass with
/// a fixed height (`flatGlass`), so a button that grows inside the real one is seen only here, on the simulator.
@MainActor
@Suite struct LayoutTests {
    /// An iPhone 17's page less its margins.
    private static let width: CGFloat = 402 - 2 * Tokens.Spacing.gutter

    private func size(_ view: some View, width: CGFloat = Self.width) -> CGSize {
        let host = UIHostingController(rootView: view.environment(\.dynamicTypeSize, .large).environment(\.colorScheme, .dark))
        host.safeAreaRegions = []
        return host.sizeThatFits(in: CGSize(width: width, height: 2000))
    }

    /// Every pill and circle of a title page's row is of one height, one line in the pill or two.
    @Test func aRowsPillAndCirclesAreOfOneHeight() {
        let circle = size(IconButton(systemImage: "ellipsis", label: "x") {}).height
        let heights: [(String, CGFloat)] = [
            ("one line", size(ActionButton("Play", systemImage: "play.fill", role: .primary, fill: true) {}).height),
            ("two lines", size(ActionButton("Play", systemImage: "play.fill", role: .primary, fill: true, detail: "4K Dolby Vision · Dub") {}).height),
            ("the second line to come", size(ActionButton("Play", systemImage: "play.fill", role: .primary, fill: true, detail: "") {}).height),
            ("progress", size(PlayProgressButton(title: "32 min", systemImage: "play.fill", fraction: 0.3, accessibilityLabel: "x", fill: true) {}).height),
            ("a book", size(ActionButton("Continue · 1%", systemImage: "book", role: .primary, fill: true) {}).height),
            ("the save button", size(SaveButton(state: .downloading(0.4))).height),
        ]
        for (name, height) in heights {
            #expect(abs(height - circle) < 0.5, "\(name): \(height) pt beside circles of \(circle) pt")
        }
    }

    /// The offers as sources really name them (`ComponentsCatalog.offers`: no picture, no voice-over, neither), and one
    /// with a name too long for the line: every row of the list is as tall as the next, and none is empty.
    @Test func theOffersRowsAreAllOfOneHeight() {
        let long = RankedOffer(addonId: "b", label: "My provider library", way: "w", ref: "7", resolution: 2160, dv: true,
                               voice: "Dubbed (licensed, extended edition)")
        for offer in ComponentsCatalog.offers + [long] {
            #expect(!offer.rowTitle.isEmpty && !offer.rowTitle.hasPrefix(" "))
            let height = size(OfferListRow(offer: offer, ticked: offer.ref == "1") {}).height
            #expect(abs(height - Tokens.Control.minHit) < 0.5, "«\(offer.rowTitle)» is \(height) pt tall")
        }
        let last = size(OfferMenuRow(title: "Audio & Quality…", chevron: true) {}).height
        #expect(abs(last - Tokens.Control.minHit) < 0.5, "the last row is \(last) pt tall")
    }

    /// A book's row is the film's: the same heights, and the whole page width.
    @Test func aBooksRowIsAFilmsRow() {
        let film = size(PlayRow {
            ActionButton("Play", systemImage: "play.fill", role: .primary, fill: true) {}
        } circles: {
            IconButton(systemImage: "plus", label: "x") {}
            IconButton(systemImage: "ellipsis", label: "x") {}
        })
        let book = size(BookActions(primary: ("Continue · 1%", "Continue", {}), want: false, onWant: {}) {
            IconButton(systemImage: "ellipsis", label: "x") {}
        })
        #expect(abs(film.height - book.height) < 0.5 && abs(film.width - book.width) < 0.5, "a film's \(film), a book's \(book)")
    }
}
