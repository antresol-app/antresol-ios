import Foundation
import Testing
import VaultCore
@testable import VaultUI

/// A paged list reaches its last item: what the footer asks for, and when.
@MainActor
@Suite struct PagedListTests {
    /// A server of `total` items; `hold` keeps an answer back until the test lets it go.
    @MainActor private final class Shelf {
        var total: Int
        var asked: [Int] = []
        var hold: (@MainActor (Int) async -> Void)?

        init(total: Int) { self.total = total }

        var fetch: PagedList<Card>.Fetch {
            { [self] _, offset in try await page(offset) }
        }

        private func page(_ offset: Int) async throws -> (items: [Card], total: Int) {
            asked.append(offset)
            await hold?(offset)
            let ids = offset..<max(offset, min(offset + PagedList<Card>.pageSize, total))
            return (ids.map { Card(id: Int64($0), kind: "movie", title: "") }, total)
        }
    }

    private func client(answers: Bool = false) throws -> APIClient {
        let base = try #require(URL(string: "http://vault.invalid"))
        let cache = ResponseCache(directory: FileManager.default.temporaryDirectory.appending(path: "vault-paged-\(UUID().uuidString)"))
        return APIClient(resolver: AddressResolver(addresses: [base], probe: { _ in nil }), token: "tok", answers: answers ? (cache, "p") : nil)
    }

    /// The footer of a page scrolled to its end: made anew with every round, it asks once each time.
    private func scrollToTheEnd(_ list: PagedList<Card>, api: APIClient, _ shelf: Shelf) async {
        var seen: Int?
        while list.hasMore, seen != list.round {
            seen = list.round
            await list.loadMore(api: api, shelf.fetch)
        }
    }

    @Test func everyItemIsReached() async throws {
        let api = try client(), shelf = Shelf(total: 350), list = PagedList<Card>()
        await list.load(api: api, fallback: "", shelf.fetch)
        #expect(list.items.count == 100)
        await scrollToTheEnd(list, api: api, shelf)
        #expect(list.items.map(\.id) == (0..<350).map(Int64.init))
        #expect(shelf.asked == [0, 100, 200, 300])

        // another sort starts over: the footer is new again and the rest comes too
        let before = list.round
        await list.load(api: api, fallback: "", shelf.fetch)
        #expect(list.items.count == 100 && list.round != before)
        await scrollToTheEnd(list, api: api, shelf)
        #expect(list.items.count == 350)
    }

    /// The kept first page shows, its footer asks for the second, then the server's first page replaces the list.
    @Test func aKeptFirstPagePagesOnAfterTheServers() async throws {
        let api = try client(answers: true), shelf = Shelf(total: 350), list = PagedList<Card>()
        shelf.hold = { offset in
            // the second read of the first page is the server's: by now the kept one is on screen
            guard offset == 0, shelf.asked.count == 2 else { return }
            await list.loadMore(api: api, shelf.fetch)
        }
        await list.load(api: api, fallback: "", shelf.fetch)
        #expect(shelf.asked == [0, 0, 100])
        await scrollToTheEnd(list, api: api, shelf)
        #expect(list.items.map(\.id) == (0..<350).map(Int64.init))
    }

    /// A page asked for while the list starts over: it would leave a gap, so it is dropped and asked for again.
    @Test func aPageOfTheLongerListLeavesNoGap() async throws {
        let api = try client(), shelf = Shelf(total: 350), list = PagedList<Card>()
        await list.load(api: api, fallback: "", shelf.fetch)
        await list.loadMore(api: api, shelf.fetch)
        var letGo: CheckedContinuation<Void, Never>?
        var more: Task<Void, Never>?
        shelf.hold = { offset in
            if offset == 200 {
                await withCheckedContinuation { letGo = $0 }
            } else if more == nil {
                more = Task { await list.loadMore(api: api, shelf.fetch) }
                while letGo == nil { await Task.yield() }
            }
        }
        await list.load(api: api, fallback: "", shelf.fetch)
        #expect(list.items.count == 100)
        let before = list.round
        shelf.hold = nil
        letGo?.resume()
        await more?.value
        #expect(list.items.count == 100 && list.round != before)
        await scrollToTheEnd(list, api: api, shelf)
        #expect(list.items.map(\.id) == (0..<350).map(Int64.init))
    }

    /// Near the end only: a grid's column builds the footer at once, however far down it is.
    @Test func theFooterAsksNearTheEndOfThePage() {
        #expect(!LoadMoreFooter.isNear(top: 5000, viewport: 800))
        #expect(!LoadMoreFooter.isNear(top: 1200, viewport: 800))
        #expect(LoadMoreFooter.isNear(top: 1100, viewport: 800))
        #expect(LoadMoreFooter.isNear(top: 300, viewport: 800))
        #expect(LoadMoreFooter.isNear(top: 300, viewport: nil))
        // nothing is laid out yet
        #expect(!LoadMoreFooter.isNear(top: 0, viewport: 0))
    }
}
