import SwiftUI
import Testing
import VaultCore
@testable import VaultUI

/// «Войти на ТВ как»: the approval step for a core that knows Families, drawn at an iPhone's width
/// (390; 320 for the longest texts) and an iPad's (820), dark. `ImageRenderer` draws a `Form` flat,
/// without the rounded groups: what these check is the texts, the rows and what is chosen. The
/// screen as the phone draws it is looked at in the simulator.
@MainActor
@Suite(.serialized) struct PairTVSnapshotTests {
    static let tv = PairLookup.Device(name: "Гостиная", model: "Android TV", version: "")
    static let daria = User(id: 1, name: "Daria", avatar: "grad-1", hasPassword: true, isAdmin: false, isKid: false, maxRating: nil)
    static let admin = User(id: 1, name: "Daria", avatar: "grad-1", hasPassword: true, isAdmin: true, isKid: false, maxRating: nil)
    static let kid = User(id: 3, name: "Миша", avatar: "grad-3", hasPassword: false, isAdmin: false, isKid: true, maxRating: nil)

    static let own = PairChoice(id: 1, name: "Daria", avatar: "grad-1", kind: .self_)
    static let family = PairChoice(id: 7, name: "Семья", avatar: "grad-4", kind: .family, members: ["Daria", "Павел"])
    /// What the server says of a Family that has a password when the person has none.
    static func passwordNote(_ name: String) -> String { "У «\(name)» есть пароль. Задайте пароль своему профилю, чтобы открывать «Семью» с телефона" }

    /// The step as the person sees it after the TV's code was looked up.
    private func step(_ me: User, choices: [PairChoice]?, selected: Int64? = nil, target: PairTarget? = nil,
                      hint: PairHint = .none, profiles: [ProfileSummary] = []) async -> PairApproveStep {
        let lookup = PairLookup(code: "ABC234", device: Self.tv, remote: false, choices: choices, selected: selected, target: target, hint: hint)
        let model = PairTVModel(me: me, serverId: "sid", lookup: { _ in lookup }, approve: { _, _ in }, deny: { _ in },
                                profiles: { profiles })
        await model.check(lookup.code)
        return PairApproveStep(model: model, found: lookup)
    }

    /// Pixels of the accent fill (what an enabled «Разрешить вход» is drawn with): the flat snapshot
    /// style dims a disabled button, so the count tells the two apart.
    private func accentPixels(_ view: PairApproveStep) throws -> Int {
        let pixels = SnapshotSupport.rgba(try SnapshotSupport.render(view.frame(height: 400, alignment: .top), width: 390))
        return stride(from: 0, to: pixels.count, by: 4).count { pixels[$0] < 80 && pixels[$0 + 2] > 200 && Int(pixels[$0 + 2]) - Int(pixels[$0]) > 120 }
    }

    /// Rows and buttons at the top of the frame, the way a sheet starts.
    private func shoot(_ name: String, _ view: PairApproveStep, height: CGFloat = 560, widths: [CGFloat] = [390, 820]) throws {
        for width in widths {
            let suffix = width == 390 ? "" : "-\(Int(width))"
            try SnapshotSupport.snapshot("pair-\(name)\(suffix)", view.frame(height: height, alignment: .top), width: width)
        }
    }

    @Test func pairChoicesFamilySelected() async throws {
        let view = await step(Self.daria, choices: [Self.own, Self.family], selected: 7)
        #expect(view.model.targetId == 7 && view.model.canApprove)
        #expect(view.model.choices.map(\.id) == [1, 7])
        try shoot("choices-family-selected", view)
    }

    @Test func pairChoiceFamilyDisabled() async throws {
        let refused = PairChoice(id: 7, name: "Семья", avatar: "grad-4", kind: .family, members: ["Daria", "Павел"],
                                 disabled: true, note: Self.passwordNote("Семья"))
        let view = await step(Self.daria, choices: [Self.own, refused], selected: 1)
        #expect(view.model.targetId == 1, "«Лично» stays chosen")
        #expect(view.model.canApprove)
        #expect(refused.whyDisabled == Self.passwordNote("Семья"))
        try shoot("choice-family-disabled", view)
        // a kid sees the one refused row: nothing to approve, decline stays
        let child = await step(Self.kid, choices: [PairChoice(id: 7, name: "Семья", avatar: "grad-4", kind: .family, isKid: false,
                                                               disabled: true, note: "Детский профиль не может открыть «Семью»")])
        #expect(!child.model.canApprove)
        try shoot("choice-family-disabled-kid", child, height: 400, widths: [390])
    }

    @Test func pairFixedTarget() async throws {
        let target = PairTarget(id: 1, name: "Daria", avatar: "grad-1")
        let view = await step(Self.daria, choices: [Self.own], selected: 1, target: target)
        #expect(view.model.fixedTarget == target && view.model.canApprove)
        #expect(L10n.pairTargetAsks("Daria") == "Телевизор просит вход в «Daria»")
        // the tests run in Russian: the English form is its English prefix and English quotes
        #expect(L10n.translate("Телевизор просит вход в ", to: "en") + "\u{201C}Daria\u{201D}" == "The TV asks to sign in to “Daria”")
        try shoot("fixed-target", view, height: 400)
        // a TV bound to a Family the person may not open: the reason is the row's second line
        let refused = PairChoice(id: 7, name: "Семья", avatar: "grad-4", kind: .family, disabled: true,
                                 note: "Подтвердить вход в «Семья» может участник «Семьи» или администратор")
        let bound = await step(Self.daria, choices: [refused], selected: 7, target: PairTarget(id: 7, name: "Семья", avatar: "grad-4", isFamily: true))
        #expect(bound.model.fixedTarget != nil && !bound.model.canApprove)
        try shoot("fixed-target-disabled", bound, height: 400, widths: [390])
    }

    /// A core that does not know Families sends no `choices` and no `target`: the screen as it was
    /// (the person's own profile, for an administrator the list of all), not the choices section.
    @Test func pairOldCore() async throws {
        let own = await step(Self.daria, choices: nil)
        #expect(own.model.canApprove && own.model.targetId == Self.daria.id && !own.model.picksProfile)
        #expect(own.model.choices.map(\.kind) == [.self_] && own.model.fixedTarget == nil && own.model.hint == .none)
        try shoot("old-core", own, height: 400)
        let all = [ProfileSummary(id: 1, name: "Daria", avatar: "grad-1", hasPassword: true),
                   ProfileSummary(id: 3, name: "Миша", avatar: "grad-3", hasPassword: false)]
        let admin = await step(Self.admin, choices: nil, profiles: all)
        #expect(admin.model.canApprove && admin.model.picksProfile)
        #expect(admin.model.choices.map(\.id) == [1, 3] && admin.model.choices.map(\.kind) == [.self_, .profile])
        try shoot("old-core-admin", admin, height: 400)
    }

    /// «Разрешить вход» is off when nothing is open to this person (`canApprove` false) and on otherwise.
    @Test func pairApproveDisabledWhenNotAllowed() async throws {
        let open = await step(Self.daria, choices: [Self.own], selected: 1)
        let refused = PairChoice(id: 7, name: "Семья", avatar: "grad-4", kind: .family, isKid: false, disabled: true,
                                 note: "Детский профиль не может открыть «Семью»")
        let shut = await step(Self.kid, choices: [refused])
        #expect(open.model.canApprove && !shut.model.canApprove)
        let enabled = try accentPixels(open), disabled = try accentPixels(shut)
        #expect(enabled > 5_000, "the enabled button is not drawn with the accent: \(enabled) pixels")
        #expect(disabled < enabled / 10, "«Разрешить вход» is not dimmed when it cannot be pressed: \(disabled) of \(enabled) pixels")
    }

    @Test func pairHintAdmin() async throws {
        let view = await step(Self.admin, choices: [Self.own], selected: 1, hint: .create)
        #expect(view.model.hint == .create)
        try shoot("hint-admin", view)
    }

    @Test func pairHintMember() async throws {
        let view = await step(Self.daria, choices: [Self.own], selected: 1, hint: .askAdmin)
        #expect(view.model.hint == .askAdmin)
        try shoot("hint-member", view)
    }

    /// The longest a Family gets: a name of 30 Cyrillic letters (the server's 64 bytes), five members of
    /// as long names. The caption stays one line with an ellipsis; the refused row's reason, which the
    /// person has to read, wraps. At an SE's width, too.
    @Test func pairLongFamilyName() async throws {
        let name = "Александра Константинопольская"
        let members = ["Константин", "Александра", "Анастасия", "Владислав", "Екатерина"].map { $0 + "-Константинопольский" }
        let long = PairChoice(id: 7, name: name, avatar: "grad-4", kind: .family, members: members)
        let view = await step(Self.daria, choices: [Self.own, long], selected: 7)
        #expect(view.model.canApprove)
        try shoot("long-family-name", view, widths: [320, 390, 820])
        let refused = PairChoice(id: 7, name: name, avatar: "grad-4", kind: .family, members: members,
                                 disabled: true, note: Self.passwordNote(name))
        let disabled = await step(Self.daria, choices: [Self.own, refused], selected: 1)
        try shoot("long-family-name-disabled", disabled, height: 640, widths: [320, 390])
    }
}
