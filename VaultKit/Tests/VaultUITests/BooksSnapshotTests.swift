import SwiftUI
import Testing
import VaultCore
@testable import VaultUI

/// The book page's header, the manga reader's panels and the volume tile.
@MainActor
@Suite(.serialized) struct BooksSnapshotTests {
    private func book() throws -> BookDetail {
        var b = try APIClient.decoder.decode(BookDetail.self, from: FakeServer.capture("book"))
        b.lang = "ru"
        b.progress = BookProgress(fraction: 0.34, locator: "page:2")
        return b
    }

    @Test func bookDetailHeader() throws {
        let b = try book()
        let view = BookDetailHeader(book: b, compact: true, busy: false, offline: false, problem: nil, actions: .init())
            .padding(16)
        try SnapshotSupport.snapshot("book-detail-header", view, width: 390)
        #expect(BookText.primaryLabel(b) == "Продолжить · 34\u{00A0}%")
    }

    @Test func comicPageChrome() async throws {
        let page = try #require(DemoData.directory?.appending(path: "comics/page-1.jpg"))
        let request = ArtworkPipeline.Request(source: .file(page), frame: .init(width: 2048, height: 2048), fill: false)
        let image = Image(decorative: try #require(await ArtworkPipeline.fetch(request)).image, scale: 1)
        var paging = ComicPaging(count: 180, direction: .rtl, page: 11)
        paging.page = 11
        let state = ReaderChromeState(title: "Фикстурная манга · Том 1", chapter: "", fraction: paging.fraction, note: nil,
                                      theme: .night, tocEnabled: false)
        let view = ZStack {
            Color.black
            image.resizable().aspectRatio(contentMode: .fit)
            ReaderChrome(state: state, visible: true, menu: [], actions: .init(onNextVolume: {}), counter: paging.label,
                         overPicture: true) {
                ComicProgress(paging: paging, onSlide: { _ in })
            }
        }
        .frame(height: 700)
        try SnapshotSupport.snapshot("comic-page-chrome", view, width: 390)
        #expect(paging.label == "12 / 180")
    }

    @Test func volumeCard() throws {
        let volumes = [
            VolumeCard(card: Card(id: 1, kind: "comic_volume", title: "Фикстурная манга", subtitle: "Том 1", progress: 1), pages: 180),
            VolumeCard(card: Card(id: 2, kind: "comic_volume", title: "Фикстурная манга", subtitle: "Том 2", progress: 0.34), pages: 192),
            VolumeCard(card: Card(id: 3, kind: "comic_volume", title: "Фикстурная манга", subtitle: "Том 3"), pages: 3),
        ]
        let view = HStack(alignment: .top, spacing: 16) {
            ForEach(volumes) { VolumeTile(volume: $0).frame(width: 110) }
        }
        .padding(16)
        try SnapshotSupport.snapshot("volume-card", view, width: 390)
    }
}
