import SwiftUI
import Testing
import VaultCore
@testable import VaultUI

/// «На это устройство» in each state, a row of «На этом устройстве» and the storage summary.
@MainActor
@Suite(.serialized) struct OfflineSnapshotTests {
    private func entry(_ key: DownloadKey, _ title: String, _ subtitle: String, bytes: Int64, state: OfflineEntry.State,
                       done: Int64 = 0) -> OfflineEntry {
        let asset = AssetState(asset: Asset(remotePath: "/x", localBase: "video-1", expectedBytes: 1000), doneBytes: done)
        return OfflineEntry(key: key, title: title, subtitle: subtitle, poster: nil, savedAt: Date(), bytes: bytes, state: state,
                            assets: [asset], error: nil, localProgress: nil)
    }

    /// A tile holds one short word for the unsaved state; every other state keeps its words.
    @Test func theSaveTileSaysSave() {
        #expect(SaveText.tile(.none) == L10n.save)
        #expect(SaveText.tile(.none).count < L10n.saveToDevice.count)
        for state: SaveState in [.done, .interrupted, .downloading(0.4)] {
            #expect(SaveText.tile(state) == SaveText.status(state))
        }
        #expect(SaveText.menuLabel == L10n.saveToDevice)
    }

    @Test func saveButtonStates() throws {
        let states: [SaveState] = [.none, .preparing(0.18), .downloading(0.42), .done, .interrupted, .failed(.noSpace)]
        let view = VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(states.enumerated()), id: \.offset) { _, s in
                SaveButton(state: s, style: .row)
            }
            HStack(spacing: 12) {
                ForEach(Array(states.prefix(4).enumerated()), id: \.offset) { _, s in
                    SaveButton(state: s, style: .icon)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        try SnapshotSupport.snapshot("save-button-states", view, width: 390)
    }

    @Test func downloadRow() throws {
        let rows = [
            entry(DownloadKey(kind: .movie, id: 1), "Fixture One", "2021", bytes: 1_288_490_188, state: .done),
            entry(DownloadKey(kind: .album, id: 9), "Fixture Album", "Fixture Artist", bytes: 48_234_496, state: .downloading, done: 420),
            entry(DownloadKey(kind: .book, id: 13), "Крошечная книга", "Автор", bytes: 0, state: .interrupted),
        ]
        let view = VStack(spacing: 0) {
            ForEach(rows) { e in
                DownloadRow(entry: e, state: DownloadCenter.state(of: e))
            }
        }
        .padding(16)
        try SnapshotSupport.snapshot("download-row", view, width: 390)
        #expect(DownloadRow.detail(rows[0], state: .done) == "1,3 ГБ")
    }

    @Test func storageSummary() throws {
        let view = StorageSummary(used: 1_336_724_684, free: 21_474_836_480, others: 700_000_000)
            .padding(16)
        try SnapshotSupport.snapshot("storage-summary", view, width: 390)
        #expect(StorageSummary.othersLabel(700_000_000) == "Другие профили: 700 МБ")
    }

    /// Without «Следующие серии автоматически»: ImageRenderer draws a switch as a placeholder.
    @Test func seasonSaveBar() throws {
        let season = Season(id: 5, number: 2, title: "", episodes: [])
        let view = VStack(alignment: .leading, spacing: 16) {
            SeasonSaveBar(season: season, progress: SeasonProgress(total: 10, done: 0, active: 0, fraction: 0))
            SeasonSaveBar(season: season, progress: SeasonProgress(total: 10, done: 3, active: 7, fraction: 0.38))
            SeasonSaveBar(season: season, progress: SeasonProgress(total: 10, done: 10, active: 0, fraction: 1))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        try SnapshotSupport.snapshot("season-save-bar", view, width: 390)
    }

    @Test func seasonGroup() throws {
        let group = EpisodeGroup(seriesId: 4, seriesTitle: "Fixture Show", season: 1, episode: 1)
        func ep(_ id: Int64, _ no: Int, _ state: OfflineEntry.State, done: Int64 = 0) -> SeasonGroup.Row {
            var e = entry(DownloadKey(kind: .episode, id: id), "Серия \(no)", "Fixture Show · Сезон 1, серия \(no)",
                          bytes: state == .done ? 734_003_200 : 0, state: state, done: done)
            e.group = EpisodeGroup(seriesId: 4, seriesTitle: group.seriesTitle, season: 1, episode: no)
            return SeasonGroup.Row(entry: e, pending: state == .queued)
        }
        let g = SeasonGroup(seriesId: 4, seriesTitle: group.seriesTitle, season: 1,
                            rows: [ep(6, 1, .done), ep(7, 2, .downloading, done: 420), ep(8, 3, .queued)])
        // the screen's season: the heading and its episodes (the list draws their separators)
        let view = VStack(alignment: .leading, spacing: Tokens.Spacing.s1) {
            SeasonHeader(group: g)
            VStack(spacing: 0) {
                ForEach(g.rows) { row in
                    DownloadRow(entry: row.entry, state: DownloadCenter.state(of: row.entry), pending: row.pending,
                                keep: row.entry.state == .done ? true : nil)
                    if row.id != g.rows.last?.id {
                        RowSeparator().padding(.leading, DownloadRow.artworkWidth + Tokens.Spacing.s3)
                    }
                }
            }
        }
        .padding(.top, Tokens.Spacing.s2)
        .padding(16)
        try SnapshotSupport.snapshot("season-group", view, width: 390)
        #expect(g.done == 1)
    }
}
