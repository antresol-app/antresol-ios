import Foundation
import Testing
@testable import VaultCore

@Suite struct PlayQueueTests {
    private func items(_ ids: ClosedRange<Int64>) -> [QueueItem] { ids.map { QueueItem(trackId: $0) } }

    @Test func queueRepeatModes() {
        var q = PlayQueue(items: items(1...3), index: 2)
        q.repeatMode = .off
        #expect(q.next() == nil)
        #expect(q.next(auto: false) == nil)
        q.repeatMode = .all
        #expect(q.next() == 0)
        q.repeatMode = .one
        // the end of a track replays it; «Следующий трек» still moves on
        #expect(q.next() == 2)
        #expect(q.next(auto: false) == 0)
        q.index = 0
        q.repeatMode = .off
        #expect(q.next() == 1)
        #expect(PlayQueue(items: [], index: 0).next() == nil)
    }

    @Test func queuePreviousRestarts() {
        var q = PlayQueue(items: items(1...3), index: 1)
        #expect(q.previous(elapsed: 3.5) == 1) // past 3 s: the current track again
        #expect(q.previous(elapsed: 2) == 0)
        q.index = 0
        #expect(q.previous(elapsed: 1) == 0) // the first track restarts
        q.repeatMode = .all
        #expect(q.previous(elapsed: 1) == 2) // wraps under repeat all
    }

    @Test func queueShuffleKeepsCurrent() {
        let q = PlayQueue(items: items(1...20), index: 7)
        let s = q.shuffled(seed: 42)
        #expect(s.index == 0)
        #expect(s.current == QueueItem(trackId: 8))
        #expect(Set(s.items) == Set(q.items))
        #expect(s.items != q.items)
        // the same seed gives the same order
        #expect(q.shuffled(seed: 42).items == s.items)
        #expect(q.shuffled(seed: 7).items != s.items)
        // unshuffling restores the order and keeps the current track
        var moved = s
        moved.index = 3
        let back = moved.unshuffled()
        #expect(back.items == q.items)
        #expect(back.current == moved.current)
        #expect(!back.isShuffled)
    }

    @Test func queuePlayNextAppendRemoveMove() {
        var q = PlayQueue(items: items(1...3), index: 1)
        q.playNext([QueueItem(trackId: 9), QueueItem(trackId: 8)])
        #expect(q.items.map(\.trackId) == [1, 2, 9, 8, 3])
        #expect(q.index == 1)
        q.append([QueueItem(trackId: 7)])
        #expect(q.items.map(\.trackId) == [1, 2, 9, 8, 3, 7])
        q.remove(at: 0) // before the current one: the index follows
        #expect(q.items.map(\.trackId) == [2, 9, 8, 3, 7])
        #expect(q.current?.trackId == 2)
        q.remove(at: 3)
        #expect(q.items.map(\.trackId) == [2, 9, 8, 7])
        #expect(q.current?.trackId == 2)
        q.move(from: 0, to: 3) // the current one moves: it stays current
        #expect(q.items.map(\.trackId) == [9, 8, 7, 2])
        #expect(q.current?.trackId == 2)
        q.move(from: 2, to: 0)
        #expect(q.items.map(\.trackId) == [7, 9, 8, 2])
        #expect(q.index == 3)
        q.remove(at: 3) // the current one goes: the next one takes its place
        #expect(q.index == 2)
        #expect(q.current?.trackId == 8)
        q.move(from: 9, to: 0) // out of range: nothing
        #expect(q.items.map(\.trackId) == [7, 9, 8])
        // under shuffle the original order learns the additions and removals
        var s = PlayQueue(items: items(1...4), index: 0).shuffled(seed: 1)
        s.append([QueueItem(trackId: 5)])
        s.remove(at: s.items.firstIndex(of: QueueItem(trackId: 2))!)
        #expect(s.unshuffled().items.map(\.trackId) == [1, 3, 4, 5])
    }
}
