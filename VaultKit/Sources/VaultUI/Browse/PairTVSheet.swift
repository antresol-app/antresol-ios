import SwiftUI
import VaultCore

/// «Войти на телевизоре»: a TV shows a QR code and a code (its sign-in screen); this
/// signed-in device scans or types it, sees which device asks, and approves or declines.
/// The TV then gets a device token of the chosen profile on its own next poll.
///
/// A TV that has no server yet shows its setup QR instead (`http://<tv>:<port>/setup?n=…`):
/// «Настроить телевизор» sends it this device's server, the TV answers with its sign-in
/// code, and this device approves that code on its own server at once.
///
/// The QR's host is never used: every call goes to this device's own server (the TV may
/// have reached it at an address the phone cannot). A link of another server
/// (`sid` ≠ this server's id) is refused. «This server's id» is what the server answers now
/// (`/api/health`, asked once per sheet): the id the account remembers can be stale (the
/// server's database made anew), and is only the fallback when the server cannot be asked.
@MainActor @Observable
final class PairTVModel {
    enum Step: Equatable {
        /// The camera and the code field.
        case scan
        /// The code is being looked up.
        case checking
        /// A TV waits: approve or decline.
        case found(PairLookup)
        /// A TV without a server: confirm «Настроить» (server and profile).
        case setup(TVSetupLink)
        /// Approved: the TV signs in by itself.
        case done
        case declined
    }

    private(set) var step: Step = .scan
    private(set) var error: String?
    /// Approve or decline is running.
    private(set) var busy = false
    /// The profiles an administrator may sign the TV in to (others sign in their own).
    private(set) var profiles: [ProfileSummary] = []
    /// Whose profile the TV gets: the id of the chosen entry of `choices` (the person's own id is
    /// `self`). Set by `select` and, with each new code, from the server's preselection.
    var targetId: Int64
    let me: User
    /// The id the signed-in account remembers (the fallback of `currentServerId`).
    let serverId: String
    /// This device's server as the confirm card shows it («192.168.1.10:8420»).
    let serverName: String

    @ObservationIgnored private let lookup: (String) async throws -> PairLookup
    @ObservationIgnored private let approveCall: (String, Int64) async throws -> Void
    @ObservationIgnored private let denyCall: (String) async throws -> Void
    @ObservationIgnored private let loadProfiles: () async throws -> [ProfileSummary]
    @ObservationIgnored private let sendSetup: (TVSetupLink, String) async throws -> TVSetupAnswer
    @ObservationIgnored private let liveServerId: () async -> String?
    /// The server's id as it answered (once per sheet).
    @ObservationIgnored private var answeredServerId: String?
    @ObservationIgnored private let hintSeenCall: () async throws -> Void
    /// The «hint seen» call is made, or being made: it goes out once per life of the model.
    @ObservationIgnored private var hintSent = false
    /// The running «hint seen» call (a test waits for it).
    @ObservationIgnored private(set) var hintCall: Task<Void, Never>?
    /// The TV took the server and showed this code, but approving it failed: «Повторить»
    /// only approves again (a second `POST /setup` would find the nonce used).
    private(set) var setupAnswer: TVSetupAnswer?

    init(me: User, serverId: String, serverName: String = "",
         lookup: @escaping (String) async throws -> PairLookup,
         approve: @escaping (String, Int64) async throws -> Void,
         deny: @escaping (String) async throws -> Void,
         profiles: @escaping () async throws -> [ProfileSummary],
         setUp: @escaping (TVSetupLink, String) async throws -> TVSetupAnswer = { _, _ in throw TVSetupError(status: 0, code: "") },
         hintSeen: @escaping () async throws -> Void = {},
         liveServerId: @escaping () async -> String? = { nil }) {
        self.me = me
        self.serverId = serverId
        self.liveServerId = liveServerId
        self.serverName = serverName
        self.sendSetup = setUp
        self.hintSeenCall = hintSeen
        self.targetId = me.id
        self.lookup = lookup
        self.approveCall = approve
        self.denyCall = deny
        self.loadProfiles = profiles
    }

    /// The model for the signed-in session, nil before sign-in.
    static func live(_ model: AppModel) -> PairTVModel? {
        guard let api = model.api, let me = model.me, let account = model.account else { return nil }
        let plainSession = model.plainSession
        return PairTVModel(me: me.user, serverId: account.serverId,
                           serverName: account.addresses.first.map(Self.displayAddress) ?? "",
                           lookup: { try await api.pairLookup(code: $0) },
                           approve: { _ = try await api.pairApprove(code: $0, userId: $1) },
                           deny: { try await api.pairDeny(code: $0) },
                           profiles: { try await api.profiles() },
                           setUp: { link, serverId in
                               // The address this device uses now first (a LAN one the TV
                               // reaches too); the others only when the TV cannot reach it.
                               let (active, all) = await api.resolver.snapshot()
                               let candidates = [active] + all.filter { $0 != active }
                               for (i, server) in candidates.enumerated() {
                                   do {
                                       return try await TVSetupClient.send(link, server: server, serverId: serverId,
                                                                           language: APIClient.language ?? L10n.interfaceLanguage)
                                   } catch let e as TVSetupError where e.code == "unreachable" && i < candidates.count - 1 {
                                       continue
                                   }
                               }
                               throw TVSetupError(status: 502, code: "unreachable")
                           },
                           hintSeen: { try await api.pairHintSeen() },
                           liveServerId: {
                               let active = await api.resolver.active()
                               return try? await APIClient.health(at: active, session: plainSession, timeout: 5).0.serverId
                           })
    }

    /// This device's server's id: what it answers now (asked once per sheet), else the stored one.
    func currentServerId() async -> String {
        if let answeredServerId { return answeredServerId }
        guard let live = await liveServerId(), ServerDiscovery.isServerID(live.lowercased()) else { return serverId }
        answeredServerId = live
        return live
    }

    /// «192.168.1.10:8420», «media.example».
    static func displayAddress(_ url: URL) -> String {
        guard let host = url.host() else { return url.absoluteString }
        return url.port.map { "\(host):\($0)" } ?? host
    }

    /// An administrator may pick another profile (a kid's TV). The setup step draws this list;
    /// the approval step draws `choices`.
    var picksProfile: Bool { me.isAdmin && profiles.count > 1 }

    /// What the person may sign the TV in to, for the TV that waits. From a core that knows
    /// Families it is the server's list as it is (empty: nothing is offered, and no entry is made
    /// up). From an older one it is built from what the screen always had: the person as `self`,
    /// and for an administrator the other profiles. Empty outside the approval step.
    var choices: [PairChoice] {
        guard case .found(let found) = step else { return [] }
        if let offered = found.choices { return offered }
        let own = PairChoice(id: me.id, name: me.name, avatar: me.avatar, photo: me.photo, kind: .self_, isKid: me.isKid)
        guard me.isAdmin else { return [own] }
        return [own] + profiles.filter { $0.id != me.id }
            .map { PairChoice(id: $0.id, name: $0.name, avatar: $0.avatar, photo: $0.photo, kind: .profile) }
    }

    /// The profile the TV's request is bound to (a TV that asks to switch to it): nothing to choose.
    var fixedTarget: PairTarget? {
        guard case .found(let found) = step else { return nil }
        return found.target
    }

    /// The «create a Family» hint of the TV that waits.
    var hint: PairHint {
        guard case .found(let found) = step else { return .none }
        return found.hint
    }

    private var selectedChoice: PairChoice? { choices.first { $0.id == targetId } }

    /// «Подтвердить» is possible: the chosen entry is offered and not refused for this person.
    /// A request bound to a profile has its one entry chosen from the start.
    var canApprove: Bool {
        guard !busy, let chosen = selectedChoice else { return false }
        return !chosen.disabled
    }

    /// Chooses `id` of `choices`. A refused entry, one that is not offered, or any entry of a
    /// request bound to a profile is left alone.
    func select(_ id: Int64) {
        guard fixedTarget == nil, let option = choices.first(where: { $0.id == id }), !option.disabled else { return }
        targetId = id
    }

    /// The hint is on screen: tells the server once, so that it is not offered again. A failed
    /// call changes nothing (the hint may then come once more with the next lookup, and is not
    /// sent again from here). Looking a code up never does this: only a hint that was shown counts.
    func hintShown() {
        guard hint != .none, !hintSent else { return }
        hintSent = true
        let call = hintSeenCall
        hintCall = Task { _ = try? await call() }
    }

    /// What the new code opens with: the bound profile; else the server's `selected` when it is
    /// offered and open to this person; else the first entry that is. Nothing open: the person's own
    /// id, which `canApprove` then refuses (it is a refused entry, or not offered at all).
    private func initialTarget(_ found: PairLookup) -> Int64 {
        if let target = found.target { return target.id }
        guard let offered = found.choices else { return me.id }
        let open = offered.filter { !$0.disabled }
        if let selected = found.selected, open.contains(where: { $0.id == selected }) { return selected }
        return open.first?.id ?? me.id
    }

    /// The camera read `text`. Anything but a TV's sign-in link is ignored with a note,
    /// once per different text (the camera keeps reporting what it sees).
    func scanned(_ text: String) {
        guard step == .scan else { return }
        switch TVLink.parse(text) {
        case .setup(let link)?:
            openSetup(link)
        case .pair(let link)?:
            pair(link)
        case nil:
            error = L10n.pairNotACode
        }
    }

    private func pair(_ link: PairingLink) {
        guard let sid = link.serverId, ServerDiscovery.isServerID(sid) else {
            Task { await check(link.code) }
            return
        }
        step = .checking
        error = nil
        Task {
            guard sid == (await currentServerId()).lowercased() else {
                step = .scan
                error = L10n.pairOtherServer
                return
            }
            await check(link.code)
        }
    }

    /// The typed code («abc-234» works too).
    func submit(_ typed: String) {
        guard step == .scan else { return }
        // a pasted link works too: the setup URL or the sign-in URL
        if let link = TVLink.parse(typed) {
            switch link {
            case .setup(let setup): openSetup(setup)
            case .pair(let pairing): pair(pairing)
            }
            return
        }
        guard let code = PairingCode.normalize(typed) else {
            error = L10n.pairBadCode
            return
        }
        Task { await check(code) }
    }

    func check(_ code: String) async {
        step = .checking
        error = nil
        do {
            let found = try await lookup(code)
            targetId = initialTarget(found)
            step = .found(found)
            // a core that knows Families lists every profile in `choices`
            if found.choices == nil, me.isAdmin, profiles.isEmpty {
                profiles = (try? await loadProfiles()) ?? []
            }
        } catch {
            step = .scan
            self.error = AppModel.message(for: error, fallback: L10n.pairFailed)
        }
    }

    func approve() async {
        guard case .found(let found) = step, canApprove else { return }
        busy = true
        defer { busy = false }
        error = nil
        do {
            // 0 is the caller's own profile, and a request bound to a profile: the server knows whose it is
            try await approveCall(found.code, (fixedTarget != nil || targetId == me.id) ? 0 : targetId)
            step = .done
        } catch {
            self.error = AppModel.message(for: error, fallback: L10n.pairFailed)
        }
    }

    func deny() async {
        guard case .found(let found) = step, !busy else { return }
        busy = true
        defer { busy = false }
        error = nil
        do {
            try await denyCall(found.code)
            step = .declined
        } catch {
            self.error = AppModel.message(for: error, fallback: L10n.pairFailed)
        }
    }

    private func openSetup(_ link: TVSetupLink) {
        error = nil
        setupAnswer = nil
        targetId = me.id
        step = .setup(link)
        if me.isAdmin, profiles.isEmpty {
            Task { profiles = (try? await loadProfiles()) ?? [] }
        }
    }

    /// «Настроить»: the TV gets this device's server, answers with its sign-in code, and
    /// the code is approved here for the chosen profile. The answer's `sid` must be this
    /// server's: a code of another server is never approved.
    func setUpTV() async {
        guard case .setup(let link) = step, !busy else { return }
        busy = true
        defer { busy = false }
        error = nil
        let answer: TVSetupAnswer
        if let accepted = setupAnswer {
            answer = accepted
        } else {
            do {
                answer = try await sendSetup(link, await currentServerId())
            } catch {
                self.error = Self.setupMessage(for: error)
                return
            }
        }
        guard answer.sid.lowercased() == (await currentServerId()).lowercased(), let code = PairingCode.normalize(answer.code) else {
            error = L10n.pairOtherServer
            return
        }
        setupAnswer = answer
        do {
            _ = try await lookup(code)
            try await approveCall(code, targetId == me.id ? 0 : targetId)
            step = .done
            setupAnswer = nil
        } catch {
            self.error = AppModel.message(for: error, fallback: L10n.pairFailed)
        }
    }

    /// What a refused setup means, in this app's words (the TV's own text is a fallback:
    /// it is written for the TV's web page).
    static func setupMessage(for error: Error) -> String {
        guard let e = error as? TVSetupError else {
            return error is URLError ? L10n.tvSetupNoTV : L10n.tvSetupFailed
        }
        switch e.code {
        case "expired_nonce": return L10n.tvSetupExpired
        case "unreachable": return L10n.tvSetupUnreachable
        case "server_mismatch": return L10n.tvSetupWrongServer
        // also a server too old for QR sign-in, or not set up (one code on every TV)
        case "not_antresol": return L10n.tvSetupNotRecognised
        case "rate_limited": return L10n.tvSetupTooMany
        default: return e.message ?? L10n.tvSetupFailed
        }
    }

    /// «Другой телевизор»: back to the camera.
    func again() {
        step = .scan
        error = nil
        busy = false
    }

    func clearError() { error = nil }
}

struct PairTVSheet: View {
    @State var model: PairTVModel
    var onClose: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        SheetChrome(title: L10n.pairTV, onCancel: onClose) {
            switch model.step {
            case .scan, .checking:
                PairScanStep(model: model, openSettings: openSettings)
            case .found(let found):
                PairApproveStep(model: model, found: found)
            case .setup(let link):
                PairSetupStep(model: model, link: link)
            case .done:
                EmptyStateView(title: L10n.pairDone, retryTitle: L10n.pairAnother,
                               systemImage: "checkmark.circle") { model.again() }
            case .declined:
                EmptyStateView(title: L10n.pairDeclined, message: L10n.pairDeclined, retryTitle: L10n.pairAnother,
                               systemImage: "xmark.circle") { model.again() }
            }
        }
        .announces(model.error)
        .frame(minWidth: Tokens.Control.sheetMinWidth, minHeight: Tokens.Control.sheetMinHeight)
    }

    private func openSettings() {
        #if os(iOS)
        if let url = L10n.appSettingsURL { openURL(url) }
        #endif
    }
}

/// The camera over the code field.
private struct PairScanStep: View {
    @Bindable var model: PairTVModel
    var openSettings: () -> Void
    @State private var code = ""

    var body: some View {
        ScrollView {
            VStack(spacing: Tokens.Spacing.s5) {
                #if os(iOS)
                QRScanner(onCode: model.scanned, openSettings: openSettings)
                    .frame(maxWidth: Tokens.Control.formWidth)
                #endif
                VStack(alignment: .leading, spacing: Tokens.Spacing.s2) {
                    Text(L10n.pairTypeCode)
                        .font(Tokens.Typography.captionStrong)
                        .foregroundStyle(Tokens.Colors.label2)
                    TextField(L10n.pairTypeCode, text: $code, prompt: Text(verbatim: "ABC 234").foregroundStyle(Tokens.Colors.label3))
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.characters)
                        #endif
                        .submitLabel(.go)
                        .onSubmit { model.submit(code) }
                        .onChange(of: code) { model.clearError() }
                        .inputField()
                    if let error = model.error {
                        Text(error)
                            .font(Tokens.Typography.caption)
                            .foregroundStyle(Tokens.Colors.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: Tokens.Control.formWidth)
                ActionButton(L10n.pairCheckCode, role: .accent, fill: true, busy: model.step == .checking) { model.submit(code) }
                    .frame(maxWidth: Tokens.Control.formWidth)
                    .disabled(code.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(Tokens.Spacing.s5)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
    }
}

/// Which TV asks, into which profile, and Approve / Decline. Not private: the snapshot tests draw it.
struct PairApproveStep: View {
    @Bindable var model: PairTVModel
    var found: PairLookup

    var body: some View {
        Form {
            Section {
                Label {
                    VStack(alignment: .leading, spacing: Tokens.Spacing.s0_5) {
                        Text(found.device.name.isEmpty ? L10n.pairTV : found.device.name)
                            .font(Tokens.Typography.rowTitleStrong)
                            .foregroundStyle(Tokens.Colors.label)
                        let detail = [found.device.model, found.device.version].filter { !$0.isEmpty }.joined(separator: " · ")
                        if !detail.isEmpty {
                            Text(detail).font(Tokens.Typography.meta).foregroundStyle(Tokens.Colors.label2)
                        }
                    }
                } icon: {
                    Image(systemName: "tv").foregroundStyle(Tokens.Colors.label2)
                }
                .accessibilityElement(children: .combine)
            } header: {
                Text(L10n.pairAsk)
            }
            if found.remote {
                Section {
                    Label(L10n.pairRemoteWarning, systemImage: "exclamationmark.triangle")
                        .font(Tokens.Typography.caption)
                        .foregroundStyle(Tokens.Colors.orange)
                }
            }
            if found.choices == nil && found.target == nil {
                // a core that does not know Families: the screen as it was
                PairProfileSection(model: model)
            } else {
                PairChoicesSection(model: model)
            }
            if let error = model.error {
                Section { Text(error).font(Tokens.Typography.caption).foregroundStyle(Tokens.Colors.red) }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ActionRow(fitsLabels: true) {
                ActionButton(L10n.pairDeny, fill: true) { Task { await model.deny() } }
                    .disabled(model.busy)
                ActionButton(L10n.pairApprove, role: .accent, fill: true, busy: model.busy) { Task { await model.approve() } }
                    .disabled(!model.canApprove)
            }
            .padding(.horizontal, Tokens.Spacing.s5)
            .padding(.vertical, Tokens.Spacing.s3)
        }
    }
}

/// «Войдёт в профиль»: the signed-in profile, or for an administrator a picker of all.
/// What the setup step draws, and the approval step for a core that does not know Families.
private struct PairProfileSection: View {
    @Bindable var model: PairTVModel

    var body: some View {
        Section {
            if model.picksProfile {
                ForEach(model.profiles) { p in
                    Button { model.targetId = p.id } label: {
                        profileRow(name: p.name, avatar: p.avatar, photo: p.photo, detail: p.id == model.me.id ? L10n.pairThisProfile : nil,
                                   checked: p.id == model.targetId)
                    }
                    .disabled(model.busy)
                    .accessibilityAddTraits(p.id == model.targetId ? .isSelected : [])
                }
            } else {
                profileRow(name: model.me.name, avatar: model.me.avatar, photo: model.me.photo, detail: L10n.pairThisProfile, checked: false)
            }
        } header: {
            Text(L10n.pairSignsInto)
        }
    }
}

/// «Войти на ТВ как»: «Лично» and the Families the person may open (the server's `choices`),
/// or, for a request bound to a profile, that profile alone. The «create a Family» hint comes
/// under the choices. The same rows as `PairProfileSection`.
private struct PairChoicesSection: View {
    let model: PairTVModel

    var body: some View {
        if let target = model.fixedTarget {
            Section {
                bound(target)
            }
        } else {
            Section {
                ForEach(model.choices) { choice in
                    row(choice)
                }
            } header: {
                Text(L10n.pairSignInAs)
            }
            if model.hint != .none {
                Section {
                    Label(hintText, systemImage: "person.3")
                        .font(Tokens.Typography.caption)
                        .foregroundStyle(Tokens.Colors.label2)
                        .onAppear { model.hintShown() }
                }
            }
        }
    }

    /// One offered profile. A refused one says why, in the server's words, and cannot be chosen.
    private func row(_ choice: PairChoice) -> some View {
        let chosen = choice.id == model.targetId && !choice.disabled
        return Button { model.select(choice.id) } label: {
            profileRow(name: choice.kind == .self_ ? L10n.pairChoiceSelf : choice.name, profile: choice.name,
                       avatar: choice.avatar, photo: choice.photo,
                       detail: detail(of: choice), checked: chosen,
                       detailLines: choice.whyDisabled == nil ? 1 : nil, dimmed: choice.disabled)
        }
        .disabled(model.busy || choice.disabled)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    /// «Лично» is told apart by the profile's own name; a Family by its members.
    private func detail(of choice: PairChoice) -> String? {
        if let why = choice.whyDisabled { return why }
        switch choice.kind {
        case .self_: return choice.name
        case .family: return choice.members.isEmpty ? nil : choice.members.joined(separator: ", ")
        case .profile: return nil
        }
    }

    /// The request is bound to `target`: nothing to choose, so no check. When the server refuses it
    /// for this person, its reason is the row's second line.
    private func bound(_ target: PairTarget) -> some View {
        let entry = model.choices.first { $0.id == target.id }
        return profileRow(name: L10n.pairTargetAsks(target.name), profile: target.name, avatar: target.avatar, photo: target.photo,
                          detail: entry?.whyDisabled, checked: false, dimmed: entry?.disabled == true)
    }

    /// The hint's text, and under it what to do about it: an administrator makes the Family on the
    /// web (the app has no profile management), anyone else asks one.
    private var hintText: String {
        L10n.pairFamilyHint + "\n" + (model.hint == .create ? L10n.pairHintCreateOnWeb : L10n.pairHintAskAdmin)
    }
}

extension PairChoice {
    /// Why the server refuses this entry, in its words: the `note` of a refused entry. The server
    /// sends an empty `note` for the others, and an empty one is no reason.
    var whyDisabled: String? {
        guard disabled, let note, !note.isEmpty else { return nil }
        return note
    }
}

/// The row of a profile: avatar, name, a second line, and a check for the chosen one. The avatar's
/// letter comes from `profile` (the row's own name when nil: «Лично» is not a profile's name).
/// `detailLines` caps the lines of the second line (nil: as long as it is); the name is never cut.
/// `dimmed`: a profile that cannot be chosen: the avatar and the name are quiet, the second line (the
/// reason) is not, since it is what the person has to read.
private func profileRow(name: String, profile: String? = nil, avatar: String, photo: String?, detail: String?, checked: Bool,
                        detailLines: Int? = nil, dimmed: Bool = false) -> some View {
    HStack(spacing: Tokens.Spacing.s3) {
        Avatar(name: profile ?? name, avatar: avatar, photo: photo, size: Tokens.Control.avatarToolbar)
            .opacity(dimmed ? Tokens.Opacity.disabled : 1)
        VStack(alignment: .leading, spacing: Tokens.Spacing.s0_5) {
            Text(name).foregroundStyle(Tokens.Colors.label)
                .opacity(dimmed ? Tokens.Opacity.disabled : 1)
            if let detail { Text(detail).font(Tokens.Typography.caption).foregroundStyle(Tokens.Colors.label2).lineLimit(detailLines) }
        }
        Spacer(minLength: 0)
        if checked { Image(systemName: "checkmark").foregroundStyle(.tint) }
    }
    .contentShape(Rectangle())
}

/// «Настроить телевизор»: a TV without a server asks for one. Shows the server it gets
/// (this device's) and the profile, then «Настроить».
private struct PairSetupStep: View {
    @Bindable var model: PairTVModel
    var link: TVSetupLink

    var body: some View {
        Form {
            Section {
                Label {
                    VStack(alignment: .leading, spacing: Tokens.Spacing.s0_5) {
                        Text(L10n.tvSetupTV)
                            .font(Tokens.Typography.rowTitleStrong)
                            .foregroundStyle(Tokens.Colors.label)
                        Text(verbatim: link.tvAddress).font(Tokens.Typography.meta).foregroundStyle(Tokens.Colors.label2)
                    }
                } icon: {
                    Image(systemName: "tv").foregroundStyle(Tokens.Colors.label2)
                }
                .accessibilityElement(children: .combine)
            } header: {
                Text(L10n.tvSetupTitle)
            } footer: {
                Text(L10n.tvSetupHint)
            }
            Section {
                Label {
                    Text(verbatim: model.serverName).foregroundStyle(Tokens.Colors.label)
                } icon: {
                    Image(systemName: "server.rack").foregroundStyle(Tokens.Colors.label2)
                }
            } header: {
                Text(L10n.tvSetupServer)
            }
            PairProfileSection(model: model)
            if let error = model.error {
                Section { Text(error).font(Tokens.Typography.caption).foregroundStyle(Tokens.Colors.red) }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ActionRow(fitsLabels: true) {
                ActionButton(L10n.cancel, fill: true) { model.again() }
                    .disabled(model.busy)
                ActionButton(model.setupAnswer == nil ? L10n.tvSetupAction : L10n.retry, role: .accent, fill: true,
                             busy: model.busy) { Task { await model.setUpTV() } }
            }
            .padding(.horizontal, Tokens.Spacing.s5)
            .padding(.vertical, Tokens.Spacing.s3)
        }
    }
}
