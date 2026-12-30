import Foundation
import SwiftUI
import Testing
import VaultCore
@testable import VaultUI

/// Home's «Продолжить» card menu as the TV app's: «Сохранить на устройство» (the quality sheet first), «Перейти к серии» («Подробнее»
/// for a film), «Перейти к сериалу», «Отметить просмотренной» — offered for the library's own films and episodes only.
@MainActor
@Suite struct ContinueMenuTests {
    private let episode = Card(id: 7, kind: "episode", title: "Blood on Her Hands", subtitle: "Tehran · Сезон 1, серия 2", progress: 0.4, seriesId: 4)
    private let film = Card(id: 9, kind: "movie", title: "Fixture Film", progress: 0.3)

    @Test func theCopyAndTheMarkAreOfferedForTheLibrarysOwnFilmsAndEpisodes() {
        #expect(ContinueActions.offersCopy(episode) && ContinueActions.offersCopy(film))
        // a title off the library, an addon's place, a member's own place (the Family's card), an audiobook
        #expect(!ContinueActions.offersCopy(Card(id: 0, kind: "movie", title: "Far", tmdbKind: "movie", tmdbId: 9001, addonId: "alpha")))
        #expect(!ContinueActions.offersCopy(Card(id: 7, kind: "episode", title: "E", viewer: CardViewer(userId: 2, name: "Anna"))))
        #expect(!ContinueActions.offersCopy(Card(id: 3, kind: "audiobook", title: "Book")))
    }

    @Test func goToShowIsAnEpisodesSeries() {
        #expect(ContinueActions.showId(episode) == 4)
        #expect(ContinueActions.showId(film) == nil)
        #expect(ContinueActions.showId(Card(id: 7, kind: "episode", title: "E")) == nil)
        #expect(ContinueActions.showId(Card(id: 7, kind: "episode", title: "E", seriesId: 0)) == nil)
    }

    @Test func theRowsWords() {
        #expect(ShelfRow.pageTitle(episode) == "Перейти к серии")
        #expect(ShelfRow.pageTitle(film) == "Подробнее")
        #expect(ContinueActions.markTitle(episode) == "Отметить просмотренной")
        #expect(ContinueActions.markTitle(film) == L10n.markWatched)
        #expect(L10n.goToShow == "Перейти к сериалу")
        // the quality sheet's subject: the film's title, an episode's series and number
        #expect(ContinueActions.saveTitle(film) == "Fixture Film")
        #expect(ContinueActions.saveTitle(episode) == "Tehran · Сезон 1, серия 2")
    }

    @Test func theCopyIsKeyedByItsKind() {
        #expect(ContinueActions.key(episode) == DownloadKey(kind: .episode, id: 7))
        #expect(ContinueActions.key(film) == DownloadKey(kind: .movie, id: 9))
    }

    /// The menu's copy rows follow the copy's state, as the item page's «…».
    @Test func theCopyRowsFollowTheState() {
        #expect(SaveText.actions(.none) == [.save])
        #expect(SaveText.actions(.done) == [.remove])
        #expect(SaveText.actions(.downloading(0.5)) == [.cancel])
    }

    @Test func englishWords() {
        #expect(L10n.english["Перейти к сериалу"] == "Go to Show")
        #expect(L10n.english["По умолчанию"] == "Default")
    }
}
