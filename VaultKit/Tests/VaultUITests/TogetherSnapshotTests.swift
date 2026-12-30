import SwiftUI
import Testing
import VaultCore
@testable import VaultUI

/// «Смотреть вместе»: the capsule and its reactions, the notes, the waiting card, the invitation's banner and row
/// (snapshots `app-c-together-*`); and the invitation sheet's model.
@MainActor
@Suite(.serialized) struct TogetherSnapshotTests {
    static let members = [
        TogetherMember(id: 1, name: "Мама", avatar: "grad-1", status: "joined"),
        TogetherMember(id: 2, name: "Саша", avatar: "grad-2", status: "joined"),
        TogetherMember(id: 3, name: "Папа", avatar: "grad-3", status: "invited"),
    ]

    static let people = [
        TogetherPerson(id: 2, name: "Саша", avatar: "grad-2"),
        TogetherPerson(id: 3, name: "Папа", avatar: "grad-3"),
        TogetherPerson(id: 4, name: "Лиза", avatar: "grad-4"),
        TogetherPerson(id: 5, name: "Костя", avatar: "grad-1", isKid: true, ok: false, reason: "фильм 16+ ему недоступен"),
    ]

    private func onStage<V: View>(@ViewBuilder _ content: () -> V) -> some View {
        content()
            .frame(maxWidth: .infinity)
            .padding(Tokens.Spacing.s4)
            .background(Tokens.Colors.stage)
    }

    @Test func capsule() throws {
        let view = onStage {
            VStack(spacing: Tokens.Spacing.s3) {
                TogetherCapsule(members: Self.members, speaking: [2], micOn: true, micDenied: false, offline: false,
                                onSound: {}, onMic: {}, onReact: {}, onLeave: {})
                TogetherCapsule(members: Self.members, speaking: [], micOn: false, micDenied: false, offline: false,
                                onSound: {}, onMic: {}, onReact: {}, onLeave: {})
                // the microphone refused: crossed, in red
                TogetherCapsule(members: Self.members, speaking: [], micOn: false, micDenied: true, offline: false,
                                onSound: {}, onMic: {}, onReact: {}, onLeave: {})
                // the room is lost: the microphone waits for it, dimmed
                TogetherCapsule(members: Self.members, speaking: [], micOn: false, micDenied: false, offline: true, voiceReady: false,
                                onSound: {}, onMic: {}, onReact: {}, onLeave: {})
                // the five, at the picture's bottom right
                TogetherReactionPicker(emojis: TogetherProtocol.reactions) { _ in }
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        try SnapshotSupport.snapshot("together-capsule", view, width: 402)
    }

    /// «Звук»: the capsule with the sound button lit and the balance card it opens, at the middle and at both ends.
    @Test func balancePanel() throws {
        let view = onStage {
            VStack(alignment: .center, spacing: Tokens.Spacing.s3) {
                ForEach([TogetherBalance.defaultValue, 0, 1], id: \.self) { b in
                    TogetherCapsule(members: Self.members, speaking: [], micOn: true, micDenied: false, offline: false, soundOpen: true,
                                    balance: .constant(b), onSound: {}, onMic: {}, onReact: {}, onLeave: {})
                }
            }
        }
        try SnapshotSupport.snapshot("together-balance", view, width: 402)
    }

    /// The capsule over the player on a phone held upright (owner 18.12: it sat on the top row and covered the
    /// PiP/AirPlay capsule): under the row with the row's gap, in its column under ✕, at 3x.
    @Test func capsuleUnderTheTopRow() throws {
        var chrome = PlayerChromeState(title: "Час пик 2", subtitle: "2001", time: 34, total: 5400, reachableEnd: 5400, playing: false,
                                       waiting: false, partLabel: nil, qualityLabel: "Авто", canPictureInPicture: true,
                                       showsFullScreen: false, isFullScreen: false,
                                       tracks: TracksModel(audio: [], audioIndex: 0, subtitles: [], subIndex: -1, quality: "auto", qualityInfo: nil))
        chrome.showsVolume = true
        // the row as the chrome lays it out here (the tests run on a Mac: its title bar's clearance counts)
        let row = Tokens.Spacing.s3 + MacTitlebar.clearance(fullScreen: false) + Tokens.Control.minHit
        let top = TogetherCapsule.top(below: row)
        #expect(top - row >= Tokens.Spacing.s3, "the capsule never touches the row")
        let members = [TogetherMember(id: 1, name: "Сергей", avatar: "grad-1", status: "joined"),
                       TogetherMember(id: 5, name: "Playback", avatar: "grad-3", status: "joined")]
        let view = ZStack {
            PlayerChrome(state: chrome, actions: .init()) {
                Image(systemName: "airplayvideo").font(.title3).foregroundStyle(Tokens.Colors.label)
            }
            TogetherCapsule(members: members, speaking: [], micOn: false, micDenied: false, offline: true, voiceReady: false,
                            onSound: {}, onMic: {}, onReact: {}, onLeave: {})
                .padding(.top, top)
                .padding(.horizontal, TogetherCapsule.inset)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(height: 874)
        .background(Color.black)
        try SnapshotSupport.snapshot("together-in-player", view, width: 402, scale: 3)
        if let out = ProcessInfo.processInfo.environment["TOGETHER_RENDER"] {
            try SnapshotSupport.write(try SnapshotSupport.render(view, width: 402, scale: 3), to: URL(fileURLWithPath: out))
        }
    }

    static let six = [
        TogetherMember(id: 1, name: "Мама", avatar: "grad-1", status: "joined"),
        TogetherMember(id: 2, name: "Саша", avatar: "grad-2", status: "joined"),
        TogetherMember(id: 3, name: "Папа", avatar: "grad-3", status: "joined"),
        TogetherMember(id: 4, name: "Лиза", avatar: "grad-4", status: "joined"),
        TogetherMember(id: 5, name: "Костя", avatar: "grad-1", status: "invited"),
        TogetherMember(id: 6, name: "Бабушка", avatar: "grad-2", status: "joined"),
    ]

    @Test func everyFaceWhenNotLimited() {
        let all = TogetherCapsule.faces(Self.six, speaking: [6], limit: nil)
        #expect(all.shown.map(\.id) == [1, 2, 3, 4, 5, 6] && all.hidden.isEmpty)
        let few = TogetherCapsule.faces(Self.members, speaking: [], limit: 3)
        #expect(few.shown.count == 3 && few.hidden.isEmpty, "three need no «+N»")
    }

    @Test func aNarrowCapsuleShowsThreeAndCountsTheRest() {
        let f = TogetherCapsule.faces(Self.six, speaking: [], limit: 3)
        #expect(f.shown.map(\.id) == [1, 2, 3] && f.hidden.map(\.id) == [4, 5, 6])
    }

    /// The ring of who speaks is never folded into «+N».
    @Test func aHiddenSpeakerTakesAFace() {
        let f = TogetherCapsule.faces(Self.six, speaking: [6], limit: 3)
        #expect(f.shown.map(\.id) == [1, 2, 6] && f.hidden.map(\.id) == [3, 4, 5])
        let two = TogetherCapsule.faces(Self.six, speaking: [1, 5, 6], limit: 3)
        #expect(two.shown.map(\.id) == [1, 5, 6] && two.hidden.count == 3)
    }

    @Test func notesAndReactions() throws {
        let view = onStage {
            VStack(alignment: .leading, spacing: Tokens.Spacing.s3) {
                TogetherNote(text: L10n.togetherSpeaking("Саша"), member: Self.members[1], speaking: true)
                TogetherNote(text: L10n.togetherCaptionPause("Папа"), member: Self.members[2])
                Toast(text: L10n.togetherCannotNext, systemImage: "info.circle")
                TogetherFloatingReactions(items: [.init(id: 1, emoji: TogetherProtocol.reactions[0], name: "Саша"),
                                                  .init(id: 2, emoji: TogetherProtocol.reactions[1], name: "Папа")])
            }
        }
        try SnapshotSupport.snapshot("together-notes", view, width: 402)
    }

    @Test func waitCard() throws {
        let view = onStage {
            TogetherWaitCard(names: ["Папа"],
                             rows: [.init(member: Self.members[0], state: .ready), .init(member: Self.members[1], state: .buffering),
                                    .init(member: Self.members[2], state: .expected)],
                             canStartWithout: true, onStartWithout: {})
        }
        try SnapshotSupport.snapshot("together-wait", view, width: 402)
    }

    @Test func bannerAndInviteRow() throws {
        let view = onStage {
            VStack(spacing: Tokens.Spacing.s5) {
                TogetherBanner(from: TogetherProfile(id: 1, name: "Мама", avatar: "grad-1"), title: "Песчаное море", onWatch: {}, onLater: {})
                // the longest text: the title wraps, it is not cut
                TogetherBanner(from: TogetherProfile(id: 1, name: "Мама", avatar: "grad-1"),
                               title: "Властелин колец: Две крепости. Расширенная версия", onWatch: {}, onLater: {})
                TogetherInviteRow(people: Self.people, selection: [2, 3], explained: 5, onTap: { _ in })
                    .padding(Tokens.Spacing.s4)
                    .surface()
            }
        }
        try SnapshotSupport.snapshot("together-invite", view, width: 402)
    }

    @Test func inviteSheetContent() throws {
        let view = VStack(spacing: 0) {
            TogetherInviteContent(title: "Песчаное море", place: L10n.togetherFrom(L10n.clock(4_360)), phase: .people(Self.people),
                                  selection: [], explained: nil, error: nil, onTap: { _ in }, onRetry: {})
            TogetherInviteButton(count: 0, busy: false, action: {})
        }
        try SnapshotSupport.snapshot("together-sheet", view, width: 402)
    }

    // MARK: the invitation sheet's model

    private func model(people: [TogetherPerson] = TogetherSnapshotTests.people, loads: Bool = true, startFails: Bool = false,
                       started: @escaping ([Int64]) -> Void = { _ in }) -> TogetherInviteModel {
        TogetherInviteModel(itemId: 7, title: "Film", place: 60, services: .init(
            people: { _ in
                if !loads { throw APIError.offline }
                return people
            },
            start: { _, ids in
                if startFails { throw APIError.forbidden("Серия 16+ недоступна: Костя", remotePasswordless: false) }
                started(ids)
            }))
    }

    @Test func theInvitationStartsWithNobodyMarkedAndExplainsTheGreyOne() async {
        var started: [Int64] = []
        let m = model { started = $0 }
        await m.load()
        // owner 18.12: nobody is asked until he picks them
        #expect(m.selection.isEmpty, "nobody is marked at first")
        #expect(await m.invite() == false && started.isEmpty)
        m.tap(Self.people[3])
        #expect(m.explained == 5 && m.selection.isEmpty, "a tap on the grey one says why, and marks nothing")
        m.tap(Self.people[3])
        #expect(m.explained == nil)
        m.tap(Self.people[0])
        #expect(m.selection == [2])
        m.tap(Self.people[2])
        #expect(m.selection == [2, 4])
        m.tap(Self.people[0])
        m.tap(Self.people[2])
        #expect(m.selection.isEmpty, "unmarking the last one empties the choice")
        m.tap(Self.people[1])
        m.tap(Self.people[2])
        #expect(await m.invite())
        #expect(started == [3, 4])
    }

    @Test func theButtonReadsInviteAndCountsThePicked() {
        #expect(TogetherInviteButton.label(count: 0) == L10n.togetherInviteNone)
        #expect(TogetherInviteButton.label(count: 3) == L10n.togetherInvite(3))
        #expect(L10n.togetherInvite(3) != L10n.togetherInviteNone)
    }

    @Test func aFailedLoadCanBeTriedAgainAndAnEmptyFamilySaysSo() async {
        let failing = model(loads: false)
        await failing.load()
        #expect(failing.phase == .failed)
        let alone = model(people: [])
        await alone.load()
        #expect(alone.phase == .people([]) && alone.selection.isEmpty)
        #expect(await alone.invite() == false)
    }

    @Test func aRefusedStartShowsTheServersWords() async {
        let m = model(startFails: true)
        await m.load()
        m.tap(Self.people[0])
        #expect(await m.invite() == false)
        #expect(m.error == "Серия 16+ недоступна: Костя" && !m.starting)
    }
}
