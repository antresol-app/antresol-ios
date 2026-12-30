import Foundation
import Synchronization
import Testing
@testable import VaultCore

@Suite struct AddressResolverTests {
    private let home = URL(string: "http://192.168.1.10:8420")!
    private let away = URL(string: "https://tv.example.com")!
    private let stranger = URL(string: "http://10.0.0.5:8420")!

    @Test func addressResolverFallsBack() async {
        let resolver = AddressResolver(addresses: [home, away], serverId: "srv") { url in
            url == self.away ? "srv" : nil // home is offline
        }
        #expect(await resolver.active() == home)
        await resolver.refresh()
        #expect(await resolver.active() == away)
    }

    @Test func otherServerNeverChosen() async {
        let resolver = AddressResolver(addresses: [home, stranger], serverId: "srv") { url in
            url == self.stranger ? "other" : nil
        }
        await resolver.refresh()
        #expect(await resolver.active() == home)
    }

    @Test func keepsLastGoodWhenNoneAnswer() async {
        let online = Online()
        let resolver = AddressResolver(addresses: [home, away], serverId: "srv") { url in
            await online.isUp(url) ? "srv" : nil
        }
        await online.set([away])
        await resolver.refresh()
        #expect(await resolver.active() == away)
        await online.set([])
        await resolver.refresh()
        #expect(await resolver.active() == away)
        await online.set([home, away])
        await resolver.refresh()
        #expect(await resolver.active() == home) // home first
    }

    @Test func slowProbeTimesOut() async {
        let resolver = AddressResolver(addresses: [home, away], serverId: "srv", timeout: .milliseconds(200)) { url in
            if url == self.home {
                try? await Task.sleep(for: .seconds(30))
                return "srv"
            }
            return "srv"
        }
        let start = ContinuousClock.now
        await resolver.refresh()
        #expect(await resolver.active() == away)
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test func firstAnswerSetsServerWhenUnknown() async {
        let resolver = AddressResolver(addresses: [home, stranger]) { url in
            url == self.home ? "srv" : "other"
        }
        await resolver.refresh()
        #expect(await resolver.active() == home)
        #expect(await resolver.serverId == "srv")
    }

    @Test func addingAddresses() async {
        let resolver = AddressResolver(addresses: [home], serverId: "srv") { _ in nil }
        await resolver.setAddresses([home, away])
        #expect(await resolver.addresses == [home, away])
        #expect(await resolver.active() == home)
    }

    /// Away from home the LAN address never answers: the next address is asked
    /// after the head start, not after the home address's timeout.
    @Test func silentHomeDoesNotDelayTheAwayAddress() async {
        let resolver = AddressResolver(addresses: [home, away], serverId: "srv", timeout: .seconds(30),
                                       stagger: .milliseconds(50)) { url in
            if url == self.home {
                try? await Task.sleep(for: .seconds(30))
                return nil
            }
            return "srv"
        }
        let start = ContinuousClock.now
        await resolver.refresh()
        #expect(await resolver.active() == away)
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    /// On the home network the home address answers inside its head start:
    /// it wins and the others are never asked.
    @Test func homeWinsAndTheOthersAreNotAsked() async {
        let asked = Asked()
        let resolver = AddressResolver(addresses: [home, away], serverId: "srv", stagger: .seconds(30)) { url in
            await asked.note(url)
            if url == self.home { try? await Task.sleep(for: .milliseconds(50)) }
            return "srv"
        }
        await resolver.refresh()
        #expect(await resolver.active() == home)
        #expect(await asked.urls == [home])
    }

    /// The home address answers after its head start was over (the away one
    /// was taken meanwhile): once it does, it takes over, and refresh did not wait for it.
    @Test func slowHomeAnswerReplacesTheAwayAddress() async {
        let open = Mutex(false)
        let resolver = AddressResolver(addresses: [home, away], serverId: "srv", timeout: .seconds(30), stagger: .milliseconds(20)) { url in
            while url == self.home, !open.withLock({ $0 }), !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
            return "srv"
        }
        // back while the home address is still silent
        await resolver.refresh()
        #expect(await resolver.active() == away)
        open.withLock { $0 = true }
        #expect(await eventually { await resolver.active() == home })
    }

    /// A home address that never answers does not take anything over, and a
    /// newer refresh drops the wait of the older one.
    @Test func silentHomeLeavesTheAwayAddress() async {
        let resolver = AddressResolver(addresses: [home, away], serverId: "srv", timeout: .milliseconds(150),
                                       stagger: .milliseconds(20)) { url in
            if url == self.home {
                try? await Task.sleep(for: .seconds(30))
                return nil
            }
            return "srv"
        }
        await resolver.refresh()
        try? await Task.sleep(for: .milliseconds(300))
        #expect(await resolver.active() == away)
        await resolver.refresh()
        #expect(await resolver.active() == away)
    }

    /// A later address that answers first is taken while the home one is
    /// still silent after its head start.
    @Test func awayAnswersWhileHomeIsStillSilent() async {
        let resolver = AddressResolver(addresses: [home, away], serverId: "srv", stagger: .milliseconds(20)) { url in
            if url == self.home {
                try? await Task.sleep(for: .seconds(2))
                return "srv"
            }
            return "srv"
        }
        await resolver.refresh()
        #expect(await resolver.active() == away)
    }

    /// A request made while a round is choosing the address gets the one it takes; `active` still answers at once.
    @Test func readyWaitsForTheRound() async {
        let resolver = AddressResolver(addresses: [home, away], serverId: "srv", stagger: .milliseconds(100)) { url in
            if url == self.home { try? await Task.sleep(for: .seconds(2)); return nil }
            return "srv"
        }
        #expect(await resolver.ready() == home) // no round: no wait
        await resolver.expectRefresh()
        async let asked = resolver.ready()
        #expect(await resolver.active() == home)
        await resolver.refresh()
        #expect(await asked == away)
    }

    /// Observers hear of a first answer and of another address, not of a round that finds the same one or none.
    @Test func observersHearOfAnotherAddress() async {
        let atHome = Mutex<Bool?>(nil), heard = Mutex(0)
        let resolver = AddressResolver(addresses: [home, away], serverId: "srv", stagger: .milliseconds(1)) { url in
            atHome.withLock { $0 }.map { $0 == (url == self.home) } == true ? "srv" : nil
        }
        await resolver.observe { heard.withLock { $0 += 1 } }
        await resolver.refresh()
        #expect(await resolver.confirmed() == nil)
        atHome.withLock { $0 = true }
        await resolver.refresh()
        #expect(await eventually { heard.withLock { $0 } == 1 })
        #expect(await resolver.confirmed() == home)
        await resolver.refresh()
        atHome.withLock { $0 = false }
        await resolver.refresh()
        #expect(await eventually { heard.withLock { $0 } == 2 })
        #expect(await resolver.confirmed() == away)
        atHome.withLock { $0 = nil }
        await resolver.refresh()
        #expect(await resolver.confirmed() == away)
        #expect(heard.withLock { $0 } == 2)
    }

    /// None answers: the resolver is lost, a signed request asks the addresses again and takes the one that is back.
    @Test func lostUntilAnAddressAnswers() async {
        let online = Online()
        let resolver = AddressResolver(addresses: [home, away], serverId: "srv", stagger: .milliseconds(1)) { url in
            await online.isUp(url) ? "srv" : nil
        }
        #expect(await !resolver.lost) // nobody was asked yet
        await resolver.refresh()
        #expect(await resolver.lost)
        #expect(await !resolver.mayCarryToken(home, asked: false))
        #expect(await resolver.mayCarryToken(away, asked: true)) // https
        await online.set([away])
        #expect(await resolver.readyToSign() == away)
        #expect(await !resolver.lost)
        await online.set([])
        await resolver.refresh()
        #expect(await resolver.lost)
        await resolver.confirm(home) // asked once more, with a longer timeout
        #expect(await !resolver.lost)
        #expect(await resolver.active() == home)
    }

    /// A slow server, asked once more with a longer timeout, answered while another round was still asking it: that
    /// round ends without an answer and does not take the confirmation back. The next one may.
    @Test func aConfirmationOutlivesTheRoundUnderWay() async {
        let asked = Mutex(0), open = Mutex(false)
        let resolver = AddressResolver(addresses: [home], serverId: "srv", timeout: .seconds(30)) { _ in
            asked.withLock { $0 += 1 }
            while !open.withLock({ $0 }), !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
            return nil
        }
        let round = Task { await resolver.refresh() }
        #expect(await eventually { asked.withLock { $0 } == 1 })
        await resolver.confirm(home)
        open.withLock { $0 = true }
        await round.value
        #expect(await !resolver.lost)
        #expect(await resolver.mayCarryToken(home, asked: true))
        await resolver.refresh()
        #expect(await resolver.lost)
    }

    /// A single address is waited for too: it may be a stranger's until it answers.
    @Test func readyWaitsForTheOnlyAddress() async {
        let asked = Mutex(false)
        let resolver = AddressResolver(addresses: [home], serverId: "srv") { _ in
            try? await Task.sleep(for: .milliseconds(100))
            asked.withLock { $0 = true }
            return "srv"
        }
        await resolver.expectRefresh()
        let waiting = Task { _ = await resolver.ready(); return asked.withLock { $0 } }
        await resolver.refresh()
        #expect(await waiting.value)
    }

    /// A round that was expected and never came does not hold requests for good.
    @Test func readyGivesUpOnARoundThatNeverCame() async {
        let resolver = AddressResolver(addresses: [home, away], timeout: .milliseconds(100), stagger: .milliseconds(10)) { _ in nil }
        await resolver.expectRefresh()
        let started = ContinuousClock.now
        #expect(await resolver.ready() == home)
        #expect(ContinuousClock.now - started < .seconds(2))
    }
}

private actor Asked {
    private(set) var urls: [URL] = []
    func note(_ url: URL) { urls.append(url) }
}

private actor Online {
    var up: Set<URL> = []
    func set(_ urls: [URL]) { up = Set(urls) }
    func isUp(_ url: URL) -> Bool { up.contains(url) }
}
