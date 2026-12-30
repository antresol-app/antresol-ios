import Foundation
import Testing
import VaultCore
@testable import VaultUI

@MainActor
@Suite struct PairTVModelTests {
    let sid = "0123456789abcdef0123456789abcdef"
    let tv = PairLookup(code: "ABC234", device: .init(name: "Apple TV", model: "AppleTV14,1", version: "1.1.0"), remote: false)

    final class Calls {
        var lookups: [String] = []
        var approvals: [(String, Int64)] = []
        var denials: [String] = []
        var profileLoads = 0
        var hintSeen = 0
    }

    private func make(admin: Bool = false, lookup: Result<PairLookup, APIError>? = nil,
                      approve: APIError? = nil) -> (PairTVModel, Calls) {
        let calls = Calls()
        let me = User(id: 1, name: "Админ", avatar: "grad-1", hasPassword: true, isAdmin: admin, isKid: false, maxRating: nil)
        let found = tv
        let model = PairTVModel(
            me: me, serverId: sid,
            lookup: { code in
                calls.lookups.append(code)
                switch lookup ?? .success(found) {
                case .success(let v): return v
                case .failure(let e): throw e
                }
            },
            approve: { code, user in
                if let approve { throw approve }
                calls.approvals.append((code, user))
            },
            deny: { calls.denials.append($0) },
            profiles: { [ProfileSummary(id: 1, name: "Админ", avatar: "grad-1", hasPassword: true),
                         ProfileSummary(id: 2, name: "Ребёнок", avatar: "grad-3", hasPassword: false)] })
        return (model, calls)
    }

    @Test func scanLookUpApprove() async throws {
        let (model, calls) = make()
        await model.check(try #require(PairingLink.parse("http://10.0.0.2:8420/pair?code=ABC234&sid=\(sid)")).code)
        #expect(model.step == .found(tv))
        #expect(!model.picksProfile, "a non-admin signs the TV in to their own profile")
        await model.approve()
        #expect(model.step == .done)
        #expect(calls.lookups == ["ABC234"])
        #expect(calls.approvals.map(\.1) == [0], "0 means the caller's own profile")
    }

    @Test func adminPicksAnotherProfile() async {
        let (model, calls) = make(admin: true)
        model.submit("abc 234")
        while model.step == .scan || model.step == .checking { await Task.yield() }
        #expect(model.picksProfile)
        model.targetId = 2
        await model.approve()
        #expect(calls.approvals.map(\.1) == [2])
    }

    @Test func deny() async {
        let (model, calls) = make()
        await model.check("ABC234")
        await model.deny()
        #expect(model.step == .declined)
        #expect(calls.denials == ["ABC234"])
        model.again()
        #expect(model.step == .scan)
    }

    @Test func refusals() async {
        let (model, calls) = make()
        model.scanned("https://example.org/menu")
        #expect(model.error == L10n.pairNotACode)
        model.scanned("http://10.0.0.2:8420/pair?code=ABC234&sid=fedcba9876543210fedcba9876543210")
        for _ in 0..<1000 where model.error == nil { await Task.yield() }
        #expect(model.error == L10n.pairOtherServer)
        model.submit("ABC")
        #expect(model.error == L10n.pairBadCode)
        #expect(model.step == .scan)
        #expect(calls.lookups.isEmpty)
    }

    @Test func expiredCodeShowsTheServersMessage() async {
        let (model, _) = make(lookup: .failure(.notFound("Код не найден или устарел")))
        await model.check("ABC234")
        #expect(model.step == .scan)
        #expect(model.error == "Код не найден или устарел")
    }

    @Test func failedApprovalStaysOnTheTV() async {
        let (model, _) = make(approve: .forbidden("Для входа не из дома…", remotePasswordless: true))
        await model.check("ABC234")
        await model.approve()
        #expect(model.step == .found(tv))
        #expect(model.error == "Для входа не из дома…")
        #expect(!model.busy)
    }

    // MARK: Who the TV is signed in as (choices of a core that knows Families)

    private func me(_ id: Int64 = 2, admin: Bool = false, kid: Bool = false) -> User {
        User(id: id, name: "Анна", avatar: "star", hasPassword: true, isAdmin: admin, isKid: kid, maxRating: nil)
    }

    private func found(choices: [PairChoice]?, selected: Int64? = nil, target: PairTarget? = nil, hint: PairHint = .none) -> PairLookup {
        PairLookup(code: "ABC234", device: .init(name: "Apple TV"), remote: false, choices: choices, selected: selected,
                   target: target, hint: hint)
    }

    private let selfChoice = PairChoice(id: 2, name: "Анна", avatar: "star", kind: .self_)
    private let family = PairChoice(id: 7, name: "Семья", avatar: "house", kind: .family, members: ["Анна", "Иван"])
    private let kidFamily = PairChoice(id: 7, name: "Семья", avatar: "house", kind: .family, disabled: true, note: "Ребёнок не может войти в Семью")
    private let familyTarget = PairTarget(id: 7, name: "Семья", avatar: "house", isFamily: true)

    private func makeChoices(_ person: User, _ lookup: PairLookup,
                             profiles: @escaping () async throws -> [ProfileSummary] = { [] },
                             hintSeen: @escaping () async throws -> Void = {}) -> (PairTVModel, Calls) {
        let calls = Calls()
        let model = PairTVModel(
            me: person, serverId: sid,
            lookup: { calls.lookups.append($0); return lookup },
            approve: { calls.approvals.append(($0, $1)) },
            deny: { calls.denials.append($0) },
            profiles: { calls.profileLoads += 1; return try await profiles() },
            hintSeen: { calls.hintSeen += 1; try await hintSeen() })
        return (model, calls)
    }

    @Test func familyPreselected() async {
        let (model, calls) = makeChoices(me(), found(choices: [selfChoice, family], selected: 7))
        await model.check("ABC234")
        #expect(model.choices.map(\.id) == [2, 7])
        #expect(model.targetId == 7, "the server's choice, not the person's own profile")
        #expect(model.canApprove)
        await model.approve()
        #expect(calls.approvals.map(\.1) == [7])
        #expect(model.step != .scan)
    }

    @Test func aSelectedChoiceThatIsNotOfferedFallsBackToTheFirstEnabled() async {
        let refused = PairChoice(id: 9, name: "Иван", kind: .profile, isKid: true, disabled: true, note: "Нельзя")
        // `selected` names an entry that was left out while decoding, a refused one, or nothing
        for selected in [99, 9, nil] as [Int64?] {
            let (model, _) = makeChoices(me(), found(choices: [refused, selfChoice, family], selected: selected))
            await model.check("ABC234")
            #expect(model.targetId == 2, "selected \(String(describing: selected)): the first enabled choice")
            #expect(model.canApprove)
        }
    }

    @Test func disabledChoiceCannotBeSelected() async {
        let (model, _) = makeChoices(me(), found(choices: [selfChoice, kidFamily], selected: 2))
        await model.check("ABC234")
        model.select(7)
        #expect(model.targetId == 2)
        model.select(404)
        #expect(model.targetId == 2, "a choice that is not offered is not selectable either")
        let (other, _) = makeChoices(me(), found(choices: [selfChoice, family], selected: 2))
        await other.check("ABC234")
        other.select(7)
        #expect(other.targetId == 7)
        other.select(2)
        #expect(other.targetId == 2)
    }

    @Test func approveRefusesADisabledChoiceEvenIfItWasAssignedDirectly() async {
        let (model, calls) = makeChoices(me(), found(choices: [selfChoice, kidFamily], selected: 2))
        await model.check("ABC234")
        model.targetId = 7
        #expect(!model.canApprove)
        await model.approve()
        #expect(calls.approvals.isEmpty)
        #expect(model.error == nil)
    }

    @Test func kidFixedFamilyCannotApprove() async {
        let (model, calls) = makeChoices(me(kid: true), found(choices: [kidFamily], target: familyTarget))
        await model.check("ABC234")
        #expect(model.fixedTarget == familyTarget)
        #expect(model.choices.map(\.id) == [7])
        #expect(model.choices.first?.whyDisabled == "Ребёнок не может войти в Семью")
        #expect(!model.canApprove)
        await model.approve()
        #expect(calls.approvals.isEmpty)
        await model.deny()
        #expect(calls.denials == ["ABC234"], "declining stays available")
        #expect(model.step == .declined)
    }

    @Test func fixedTargetApprovesWithZero() async {
        let (model, calls) = makeChoices(me(), found(choices: [family], selected: 7, target: familyTarget))
        await model.check("ABC234")
        #expect(model.fixedTarget == familyTarget)
        #expect(model.canApprove)
        model.select(2)
        #expect(model.targetId == 7, "a bound request has nothing to choose")
        await model.approve()
        #expect(calls.approvals.map(\.1) == [0], "the server knows whose request it is")
        #expect(model.step == .done)
    }

    @Test func aRequestWithoutATargetHasNoFixedTarget() async {
        let (model, _) = makeChoices(me(), found(choices: [selfChoice, family], selected: 7))
        #expect(model.fixedTarget == nil, "before any code")
        await model.check("ABC234")
        #expect(model.fixedTarget == nil)
    }

    @Test func adminNewServerDoesNotLoadProfiles() async {
        let everyone = [selfChoice, family, PairChoice(id: 3, name: "Иван", avatar: "moon", kind: .profile)]
        let (model, calls) = makeChoices(me(admin: true), found(choices: everyone, selected: 7),
                                         profiles: { throw APIError.offline })
        await model.check("ABC234")
        #expect(calls.profileLoads == 0, "the choices already hold every profile")
        #expect(model.choices.map(\.id) == [2, 7, 3], "full even though /api/profiles is down")
        #expect(!model.picksProfile)
        model.select(3)
        await model.approve()
        #expect(calls.approvals.map(\.1) == [3])
    }

    @Test func oldServerFallsBackToProfiles() async {
        let all = [ProfileSummary(id: 1, name: "Админ", avatar: "grad-1", hasPassword: true),
                   ProfileSummary(id: 2, name: "Ребёнок", avatar: "grad-3", hasPassword: false)]
        let admin = User(id: 1, name: "Админ", avatar: "grad-1", hasPassword: true, isAdmin: true, isKid: false, maxRating: nil)
        let (model, calls) = makeChoices(admin, found(choices: nil), profiles: { all })
        await model.check("ABC234")
        #expect(calls.profileLoads == 1)
        #expect(model.choices.map(\.id) == [1, 2], "the person once, then the other profiles")
        #expect(model.choices.map(\.kind) == [.self_, .profile])
        #expect(model.choices.first?.name == "Админ")
        #expect(model.choices.allSatisfy { !$0.disabled })
        #expect(model.targetId == 1)
        #expect(model.picksProfile)
        #expect(model.fixedTarget == nil)
        #expect(model.hint == .none)
        model.select(2)
        await model.approve()
        #expect(calls.approvals.map(\.1) == [2], "the same userId as before")

        let (plain, plainCalls) = makeChoices(me(), found(choices: nil))
        await plain.check("ABC234")
        #expect(plain.choices.map(\.id) == [2])
        #expect(plain.choices.map(\.kind) == [.self_])
        #expect(plainCalls.profileLoads == 0)
        await plain.approve()
        #expect(plainCalls.approvals.map(\.1) == [0])
    }

    @Test func noChoicesIsNotTheSameAsAnOldServer() async {
        // `[]`: a core that knows Families and offers this person nothing
        let admin = me(admin: true)
        let (none, noneCalls) = makeChoices(admin, found(choices: []))
        await none.check("ABC234")
        #expect(none.choices.isEmpty, "no self row made up")
        #expect(!none.canApprove)
        await none.approve()
        #expect(noneCalls.approvals.isEmpty)
        #expect(noneCalls.profileLoads == 0)
        await none.deny()
        #expect(none.step == .declined)
        // nil: a core that does not know them
        let (old, _) = makeChoices(admin, found(choices: nil))
        await old.check("ABC234")
        #expect(old.choices.map(\.id) == [2])
        #expect(old.canApprove)
    }

    @Test func anEmptyNoteIsNoNote() {
        #expect(PairChoice(id: 1, note: "").whyDisabled == nil)
        #expect(PairChoice(id: 1, disabled: true, note: "").whyDisabled == nil)
        #expect(PairChoice(id: 1, disabled: true).whyDisabled == nil)
        #expect(PairChoice(id: 1, disabled: true, note: "Нельзя").whyDisabled == "Нельзя")
        #expect(PairChoice(id: 1, disabled: false, note: "Нельзя").whyDisabled == nil, "a note is read only for a disabled choice")
    }

    @Test func hintComesFromTheLookup() async {
        let (model, _) = makeChoices(me(admin: true), found(choices: [selfChoice], hint: .create))
        #expect(model.hint == .none, "before any code")
        await model.check("ABC234")
        #expect(model.hint == .create)
        model.again()
        #expect(model.hint == .none)
    }

    @Test func hintSeenOnce() async {
        let (model, calls) = makeChoices(me(admin: true), found(choices: [selfChoice], hint: .create))
        await model.check("ABC234")
        #expect(calls.hintSeen == 0, "looking a code up does not spend the hint")
        model.hintShown()
        model.hintShown()
        await model.hintCall?.value
        #expect(calls.hintSeen == 1)
        model.again()
        await model.check("ABC234")
        #expect(model.hint == .create, "the stub still offers it")
        model.hintShown()
        await model.hintCall?.value
        #expect(calls.hintSeen == 1, "once per life of the model")
    }

    @Test func aFailedHintCallLeavesTheScreenAlone() async {
        let (model, calls) = makeChoices(me(), found(choices: [selfChoice], hint: .askAdmin),
                                         hintSeen: { throw APIError.offline })
        await model.check("ABC234")
        model.hintShown()
        await model.hintCall?.value
        #expect(calls.hintSeen == 1)
        #expect(model.error == nil)
        guard case .found = model.step else { Issue.record("left the TV's card: \(model.step)"); return }
        #expect(model.canApprove)
    }

    @Test func noHintIsNotMarkedSeen() async {
        let (model, calls) = makeChoices(me(), found(choices: [selfChoice]))
        model.hintShown()
        await model.check("ABC234")
        model.hintShown()
        await model.hintCall?.value
        #expect(calls.hintSeen == 0, "nothing was shown, so nothing is seen")
    }

    @Test func setupStepStillPicksAProfile() async {
        let all = [ProfileSummary(id: 2, name: "Анна", avatar: "star", hasPassword: true),
                   ProfileSummary(id: 5, name: "Ребёнок", avatar: "grad-3", hasPassword: false)]
        let calls = Calls()
        let sid = self.sid
        // a core that knows Families: its lookup carries choices, which the setup step does not read
        let withChoices = found(choices: [selfChoice, family], selected: 7)
        let model = PairTVModel(
            me: me(admin: true), serverId: sid, serverName: "192.168.1.10:8420",
            lookup: { calls.lookups.append($0); return withChoices },
            approve: { calls.approvals.append(($0, $1)) },
            deny: { calls.denials.append($0) },
            profiles: { calls.profileLoads += 1; return all },
            setUp: { _, _ in TVSetupAnswer(code: "XYZ789", sid: sid, server: "", device: "") })
        model.scanned(setupURL)
        while model.profiles.isEmpty { await Task.yield() }
        #expect(model.picksProfile)
        #expect(model.choices.isEmpty, "the setup step draws the profiles, not the choices")
        #expect(model.targetId == 2)
        model.targetId = 5
        await model.setUpTV()
        #expect(calls.approvals.map(\.0) == ["XYZ789"])
        #expect(calls.approvals.map(\.1) == [5], "the chosen profile, as before")
        #expect(model.step == .done)
    }

    // MARK: TV setup (a TV without a server)

    private func makeSetup(admin: Bool = false, answer: Result<TVSetupAnswer, Error>) -> (PairTVModel, Calls, () -> [TVSetupLink]) {
        let calls = Calls()
        var sent: [TVSetupLink] = []
        let me = User(id: 1, name: "Админ", avatar: "grad-1", hasPassword: true, isAdmin: admin, isKid: false, maxRating: nil)
        let found = tv
        let model = PairTVModel(
            me: me, serverId: sid, serverName: "192.168.1.10:8420",
            lookup: { calls.lookups.append($0); return found },
            approve: { calls.approvals.append(($0, $1)) },
            deny: { calls.denials.append($0) },
            profiles: { [ProfileSummary(id: 1, name: "Админ", avatar: "grad-1", hasPassword: true),
                         ProfileSummary(id: 2, name: "Ребёнок", avatar: "grad-3", hasPassword: false)] },
            setUp: { link, _ in
                sent.append(link)
                return try answer.get()
            })
        return (model, calls, { sent })
    }

    let setupURL = "http://192.168.1.50:49152/setup?n=nonce1&v=1"

    @Test func setupLinkOpensTheConfirmCardThenApprovesTheTVsCode() async throws {
        let (model, calls, sent) = makeSetup(answer: .success(TVSetupAnswer(code: "XYZ789", sid: sid, server: "http://192.168.1.10:8420", device: "Apple TV")))
        model.scanned(setupURL)
        let link = try #require(TVSetupLink.parse(setupURL))
        #expect(model.step == .setup(link))
        #expect(calls.lookups.isEmpty, "nothing happens before «Настроить»")
        await model.setUpTV()
        #expect(sent() == [link])
        #expect(calls.lookups == ["XYZ789"])
        #expect(calls.approvals.map(\.0) == ["XYZ789"])
        #expect(calls.approvals.map(\.1) == [0])
        #expect(model.step == .done)
    }

    @Test func aPastedSetupLinkWorksInTheCodeField() throws {
        let (model, _, _) = makeSetup(answer: .failure(TVSetupError(status: 404, code: "expired_nonce")))
        model.submit(setupURL)
        #expect(model.step == .setup(try #require(TVSetupLink.parse(setupURL))))
    }

    @Test func adminSetsTheTVUpForAnotherProfile() async {
        let (model, calls, _) = makeSetup(admin: true, answer: .success(TVSetupAnswer(code: "XYZ789", sid: sid, server: "", device: "")))
        model.scanned(setupURL)
        while model.profiles.isEmpty { await Task.yield() }
        #expect(model.picksProfile)
        model.targetId = 2
        await model.setUpTV()
        #expect(calls.approvals.map(\.1) == [2])
    }

    @Test func aCodeOfAnotherServerIsNeverApproved() async {
        let (model, calls, _) = makeSetup(answer: .success(TVSetupAnswer(code: "XYZ789", sid: String(repeating: "f", count: 32), server: "", device: "")))
        model.scanned(setupURL)
        await model.setUpTV()
        #expect(calls.approvals.isEmpty)
        #expect(model.error == L10n.pairOtherServer)
        #expect(model.step == .setup(TVSetupLink.parse(setupURL)!), "the card stays for another try")
    }

    @Test func refusalsSayWhatHappened() async {
        for (code, text) in [("expired_nonce", L10n.tvSetupExpired), ("unreachable", L10n.tvSetupUnreachable),
                             ("server_mismatch", L10n.tvSetupWrongServer), ("not_antresol", L10n.tvSetupNotRecognised),
                             ("rate_limited", L10n.tvSetupTooMany), ("bad_request", L10n.tvSetupFailed)] {
            let (model, calls, _) = makeSetup(answer: .failure(TVSetupError(status: 400, code: code)))
            model.scanned(setupURL)
            await model.setUpTV()
            #expect(model.error == text, "\(code)")
            #expect(calls.approvals.isEmpty)
        }
        let (model, _, _) = makeSetup(answer: .failure(URLError(.cannotConnectToHost)))
        model.scanned(setupURL)
        await model.setUpTV()
        #expect(model.error == L10n.tvSetupNoTV)
    }

    @Test func aFailedApprovalRetriesOnlyTheApproval() async {
        let calls = Calls()
        var sends = 0
        var failNext = true
        let me = User(id: 1, name: "Аня", avatar: "grad-1", hasPassword: true, isAdmin: false, isKid: false, maxRating: nil)
        let found = tv
        let sid = self.sid
        let model = PairTVModel(
            me: me, serverId: sid,
            lookup: { calls.lookups.append($0); return found },
            approve: { code, user in
                if failNext { failNext = false; throw APIError.offline }
                calls.approvals.append((code, user))
            },
            deny: { _ in }, profiles: { [] },
            setUp: { _, _ in sends += 1; return TVSetupAnswer(code: "XYZ789", sid: sid, server: "", device: "") })
        model.scanned(setupURL)
        await model.setUpTV()
        #expect(model.error != nil)
        #expect(model.setupAnswer != nil, "«Повторить»")
        await model.setUpTV()
        #expect(sends == 1, "the TV is not asked again: its nonce is used")
        #expect(calls.approvals.map(\.0) == ["XYZ789"])
        #expect(model.step == .done)
    }
    // MARK: The server's id as it answers now (the stored one can be stale)

    private func makeLive(stored: String, live: String?, asked: @escaping () -> Void = {},
                          answer: TVSetupAnswer? = nil, sent: @escaping (String) -> Void = { _ in }) -> (PairTVModel, Calls) {
        let calls = Calls()
        let me = User(id: 1, name: "Аня", avatar: "grad-1", hasPassword: true, isAdmin: false, isKid: false, maxRating: nil)
        let found = tv
        let model = PairTVModel(
            me: me, serverId: stored,
            lookup: { calls.lookups.append($0); return found },
            approve: { calls.approvals.append(($0, $1)) },
            deny: { _ in }, profiles: { [] },
            setUp: { _, id in
                sent(id)
                guard let answer else { throw TVSetupError(status: 0, code: "") }
                return answer
            },
            liveServerId: { asked(); return live })
        return (model, calls)
    }

    private func settle(_ model: PairTVModel) async {
        for _ in 0..<1000 where model.step == .scan || model.step == .checking {
            if model.error != nil { return }
            await Task.yield()
        }
    }

    /// The account remembers an old id (the server's database was made anew): the TV's QR carries
    /// the id the server answers with now, and is approved.
    @Test func aStaleStoredIdDoesNotRefuseTheTVOfThisServer() async {
        let stale = "00000000000000000000000000000000"
        var asks = 0
        let (model, calls) = makeLive(stored: stale, live: sid, asked: { asks += 1 })
        model.scanned("http://192.168.1.10:8420/pair?code=ABC234&sid=\(sid)")
        await settle(model)
        #expect(model.error == nil)
        #expect(model.step == .found(tv))
        #expect(calls.lookups == ["ABC234"])
        model.again()
        model.scanned("http://192.168.1.10:8420/pair?code=ABC234&sid=\(stale)")
        await settle(model)
        #expect(model.error == L10n.pairOtherServer, "the old id is another server now")
        #expect(asks == 1, "the server is asked once per sheet")
    }

    /// The server cannot be asked: the stored id decides, as before.
    @Test func withoutAnAnswerTheStoredIdDecides() async {
        let (model, calls) = makeLive(stored: sid, live: nil)
        model.scanned("http://10.0.0.2:8420/pair?code=ABC234&sid=fedcba9876543210fedcba9876543210")
        await settle(model)
        #expect(model.error == L10n.pairOtherServer)
        #expect(calls.lookups.isEmpty)
        model.again()
        model.scanned("http://10.0.0.2:8420/pair?code=ABC234&sid=\(sid)")
        await settle(model)
        #expect(model.step == .found(tv))
    }

    /// The TV setup sends the TV the id the server answers with, and takes the TV's code of that id.
    @Test func setupUsesTheLiveId() async {
        let stale = "00000000000000000000000000000000"
        var sentIds: [String] = []
        let (model, calls) = makeLive(stored: stale, live: sid,
                                      answer: TVSetupAnswer(code: "XYZ789", sid: sid, server: "", device: ""),
                                      sent: { sentIds.append($0) })
        model.scanned(setupURL)
        await model.setUpTV()
        #expect(sentIds == [sid])
        #expect(model.error == nil)
        #expect(calls.approvals.map(\.0) == ["XYZ789"])
        #expect(model.step == .done)
    }
}
