import Foundation
import Testing
import VaultCore
@testable import VaultUI

/// «Изменить» and the swipe of «Загрузки».
@MainActor
@Suite struct DownloadEditingTests {
    private func key(_ id: Int64, _ kind: DownloadKey.Kind = .episode) -> DownloadKey { DownloadKey(kind: kind, id: id) }

    private var all: [DownloadKey] { [key(1, .movie), key(6), key(7), key(8)] }
    private var seasons: [String: [DownloadKey]] { ["4-1": [key(6), key(7)], "4-2": [key(8)]] }

    @Test func aSeasonHeadingSelectsAllItsEpisodes() {
        var editing = DownloadEditing()
        editing.begin()
        editing.select([.season("4-1")], seasons: seasons)
        #expect(editing.keys == [key(6), key(7)])
        #expect(editing.items(seasons: seasons) == [.entry(key(6)), .entry(key(7)), .season("4-1")])
        // one episode off: the heading is no longer selected, the other stays
        editing.select([.entry(key(7)), .season("4-1")], seasons: seasons)
        #expect(editing.keys == [key(7)])
        #expect(editing.items(seasons: seasons) == [.entry(key(7))])
        // back on by hand: the heading follows
        editing.select([.entry(key(6)), .entry(key(7))], seasons: seasons)
        #expect(editing.items(seasons: seasons).contains(.season("4-1")))
        // the heading off clears its rows only
        editing.select([.entry(key(6)), .entry(key(7)), .season("4-1"), .entry(key(1, .movie))], seasons: seasons)
        editing.select([.entry(key(6)), .entry(key(7)), .entry(key(1, .movie))], seasons: seasons)
        #expect(editing.keys == [key(1, .movie)])
    }

    @Test func selectAllThenDeselectAll() {
        var editing = DownloadEditing()
        editing.begin()
        editing.select([.entry(key(6))], seasons: seasons)
        #expect(!editing.isAllSelected(all))
        editing.toggleAll(all)
        #expect(editing.keys == Set(all))
        #expect(editing.items(seasons: seasons).isSuperset(of: [.season("4-1"), .season("4-2")]))
        editing.toggleAll(all)
        #expect(editing.keys.isEmpty)
        #expect(!editing.isAllSelected([]))
    }

    @Test func aRowThatLeftIsNoLongerSelectedAndAnEmptyListLeavesTheMode() {
        var editing = DownloadEditing()
        editing.begin()
        editing.toggleAll(all)
        editing.listChanged([key(6), key(7)])
        #expect(editing.isActive)
        #expect(editing.keys == [key(6), key(7)])
        editing.listChanged([])
        #expect(!editing.isActive)
        #expect(editing.keys.isEmpty)
    }

    @Test func aSwipeCancelsWhatIsUnderWayAndDeletesTheRest() {
        for state: SaveState in [.preparing(0.2), .downloading(0.5)] {
            #expect(DownloadsView.swipeAction(state, pending: false) == .cancel)
        }
        #expect(DownloadsView.swipeAction(.preparing(0), pending: true) == .cancel)
        for state: SaveState in [.done, .interrupted, .failed(.noSpace)] {
            #expect(DownloadsView.swipeAction(state, pending: false) == .remove)
        }
    }

    @Test func theRowsOfTheScreenHoldEveryItemOnce() {
        func entry(_ key: DownloadKey, _ group: EpisodeGroup? = nil) -> OfflineEntry {
            var e = OfflineEntry(key: key, title: "T", subtitle: "", poster: nil, savedAt: Date(), bytes: 0, state: .done,
                                 assets: [], error: nil, localProgress: nil)
            e.group = group
            return e
        }
        let grouped = entry(key(6), EpisodeGroup(seriesId: 4, seriesTitle: "S", season: 1, episode: 1))
        let queued = QueuedDownload(request: DownloadRequest(key: key(9), title: "E", subtitle: "",
                                                              group: EpisodeGroup(seriesId: 4, seriesTitle: "S", season: 1, episode: 2)),
                                    origin: .season, addedAt: Date())
        let entries = [entry(key(1, .movie)), grouped, entry(key(7)), entry(key(2, .book))]
        let groups = DownloadCenter.seasonGroups(entries: entries, queued: [queued])
        let ungrouped = entries.filter { $0.key.kind == .episode && $0.group == nil }
        let rows = DownloadsView.rows(DownloadCenter.sections(entries), groups: groups, ungrouped: ungrouped)
        #expect(rows.map(\.entry.key) == [key(1, .movie), key(6), key(9), key(7), key(2, .book)])
        #expect(rows.map(\.pending) == [false, false, true, false, false])
        #expect(DownloadsView.seasonKeys(groups) == ["4-1": [key(6), key(9)]])
    }

    @Test func theDeleteNamesHowMany() {
        #expect(L10n.deleteDownloads(1) == "Удалить загрузку")
        #expect(L10n.deleteDownloads(3) == "Удалить 3 загрузки")
        #expect(L10n.deleteDownloads(5) == "Удалить 5 загрузок")
        #expect(L10n.deleteDownloads(21) == "Удалить 21 загрузку")
    }
}
