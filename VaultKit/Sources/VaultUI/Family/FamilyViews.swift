import SwiftUI
import VaultCore

/// An avatar inside its progress ring: a share of a series or comic done, else of the item; a check
/// when finished (the web's RingAvatar).
struct RingAvatar: View {
    var member: FamilyMember
    var size: CGFloat = Tokens.Control.familyFace

    var body: some View {
        Avatar(name: member.name, avatar: member.avatar, photo: member.photo, size: size)
            .padding(Tokens.Control.familyRingGap + Tokens.Stroke.ring)
            .overlay {
                Circle().stroke(Tokens.Colors.fill2, lineWidth: Tokens.Stroke.ring)
                if member.ring > 0 {
                    Circle()
                        .trim(from: 0, to: member.ring)
                        .stroke(member.finished ? Tokens.Colors.green : Tokens.Colors.label,
                                style: StrokeStyle(lineWidth: Tokens.Stroke.ring, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if member.finished {
                    Image(systemName: "checkmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Tokens.Colors.labelInverse, Tokens.Colors.green)
                        .font(Tokens.Typography.small)
                }
            }
            .accessibilityHidden(true)
    }
}

/// The quiet line under a page's actions: the profiles' avatars in rings, «Семья» over
/// who is where («Мама · С1, Э2 · 17 мин, ещё 2»). A tap opens the list.
struct FamilyLine: View {
    var kind: FamilyKind
    var members: [FamilyMember]
    var chapters: [BookChapter] = []
    var alignment: HorizontalAlignment = .leading
    var action: () -> Void

    /// How many faces the line shows before «+N».
    static let faces = 4

    var body: some View {
        Button(action: action) {
            HStack(spacing: Tokens.Spacing.s3) {
                HStack(spacing: 0) {
                    ForEach(members.prefix(Self.faces)) { RingAvatar(member: $0) }
                    if members.count > Self.faces {
                        Text("+\(members.count - Self.faces)")
                            .font(Tokens.Typography.captionStrong)
                            .foregroundStyle(Tokens.Colors.label2)
                            .padding(.horizontal, Tokens.Spacing.s2)
                            .frame(minHeight: Tokens.Control.familyFace)
                            .background(Tokens.Colors.fill2, in: Capsule())
                    }
                }
                VStack(alignment: .leading, spacing: Tokens.Spacing.s0_5) {
                    Text(L10n.familyTitle)
                        .font(Tokens.Typography.small.weight(.semibold))
                        .textCase(.uppercase)
                        .tracking(Tokens.Typography.eyebrowTracking)
                        .foregroundStyle(Tokens.Colors.label3)
                    HStack(spacing: Tokens.Spacing.s1) {
                        Text(FamilyText.summary(kind, members, chapters: chapters))
                            .lineLimit(1)
                        if members.count > 1 {
                            Text("· " + L10n.familyMore(members.count - 1))
                                .foregroundStyle(Tokens.Colors.label3)
                                .lineLimit(1)
                                .layoutPriority(1)
                        }
                    }
                    .font(Tokens.Typography.caption.weight(.medium))
                    .foregroundStyle(Tokens.Colors.label2)
                }
                Image(systemName: "chevron.forward")
                    .font(Tokens.Typography.small.weight(.semibold))
                    .foregroundStyle(Tokens.Colors.label3)
            }
            .padding(.vertical, Tokens.Spacing.s1)
            .frame(minHeight: Tokens.Control.minHit, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(FamilyText.lineAria(kind, members, chapters: chapters))
        .accessibilityIdentifier("family-line")
        .frame(maxWidth: .infinity, alignment: alignment == .center ? .center : .leading)
    }
}

/// The list the line opens: everyone's place, when they were there, and the button that
/// continues from it. Choosing one takes that place as this profile's own, then `onOpen`.
struct FamilySheet: View {
    var title: String
    var kind: FamilyKind
    /// Read here, so the rows follow a jump under way (the button spins) and its refusal.
    var family: FamilyModel
    var chapters: [BookChapter] = []
    var onJump: (FamilyMember) -> Void
    var onClose: () -> Void

    private var busy: Int64? { family.busy }

    var body: some View {
        SheetChrome(title: L10n.familyTitle, subtitle: title, onCancel: onClose) {
            List {
                Section {
                    ForEach(family.members) { m in row(m) }
                } footer: {
                    if let problem = family.problem {
                        Text(problem).foregroundStyle(Tokens.Colors.red).accessibilityIdentifier("family-problem")
                    }
                }
            }
            #if os(iOS)
            .listStyle(.insetGrouped)
            #endif
        }
    }

    private func row(_ m: FamilyMember) -> some View {
        let label = FamilyText.jumpLabel(kind, m)
        return HStack(alignment: .top, spacing: Tokens.Spacing.s3) {
            RingAvatar(member: m, size: Tokens.Control.familyFaceRow)
            VStack(alignment: .leading, spacing: Tokens.Spacing.s0_5) {
                Text(FamilyText.name(m))
                    .font(Tokens.Typography.rowTitleStrong)
                    .foregroundStyle(Tokens.Colors.label)
                    .lineLimit(2)
                Text([FamilyText.place(kind, m, chapters: chapters), FamilyText.when(m)].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(Tokens.Typography.rowSubtitle)
                    .foregroundStyle(Tokens.Colors.label2)
                if !label.isEmpty {
                    ActionButton(label, systemImage: kind == .book || kind == .comic ? "book" : "play.fill", size: .compact, busy: busy == m.userId) {
                        onJump(m)
                    }
                    .disabled(busy != nil && busy != m.userId)
                    .accessibilityLabel(L10n.familyJumpAria(label, m.name))
                    .accessibilityIdentifier("family-jump-\(m.userId)")
                    .padding(.top, Tokens.Spacing.s2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, Tokens.Spacing.s1)
        .accessibilityElement(children: .contain)
    }
}

/// The line and its sheet for a page: the page reads `family` (its own `FamilyModel`) and
/// says how to open the item at a place once it is this profile's own. The sheet closes
/// first, then `open` runs: a player does not open over a sheet that is still on its way out.
struct FamilySection: View {
    var family: FamilyModel
    var model: AppModel
    var title: String
    var kind: FamilyKind
    var chapters: [BookChapter] = []
    var alignment: HorizontalAlignment = .leading
    var open: (FamilyMember) -> Void

    @State private var sheet = false
    @State private var pending: FamilyMember?

    var body: some View {
        if !family.members.isEmpty {
            FamilyLine(kind: kind, members: family.members, chapters: chapters, alignment: alignment) {
                family.clearProblem()
                sheet = true
            }
            .sheet(isPresented: $sheet, onDismiss: {
                if let m = pending {
                    pending = nil
                    open(m)
                }
            }) {
                FamilySheet(title: title, kind: kind, family: family, chapters: chapters,
                            onJump: { m in
                                Task {
                                    if await family.take(m, model: model) {
                                        pending = m
                                        sheet = false
                                    }
                                }
                            },
                            onClose: { sheet = false })
                    .halfSheet()
            }
        }
    }
}

/// «Семья» on the page of a title off the library (the web's TitleFamily): a quiet line for each profile that stopped
/// there, «Anna: 0:43 — продолжить отсюда», their face beside it. A tap continues from that place (`onContinue`): the
/// addon takes it as this profile's own, then its way plays the title on. Nothing is drawn when nobody can be continued
/// from (finished, only a next episode, no addon that has it).
struct TitleFamilyLines: View {
    var kind: FamilyKind
    /// Read here, so a line follows a jump under way (it spins, the others wait) and its refusal.
    var family: FamilyModel
    /// A way's run is under way (the page's or this line's): the lines wait for it.
    var locked = false
    var onContinue: (FamilyMember) -> Void

    static func rows(_ members: [FamilyMember]) -> [FamilyMember] { members.filter(\.continuesTitle) }

    var body: some View {
        let rows = Self.rows(family.members)
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: Tokens.Spacing.s1) {
                ForEach(rows) { m in line(m) }
                if let problem = family.problem {
                    Text(problem)
                        .font(Tokens.Typography.caption)
                        .foregroundStyle(Tokens.Colors.red)
                        .accessibilityIdentifier("family-problem")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func line(_ m: FamilyMember) -> some View {
        let text = FamilyText.stoppedAt(kind, m)
        return Button { onContinue(m) } label: {
            HStack(spacing: Tokens.Spacing.s3) {
                RingAvatar(member: m)
                Text(text)
                    .font(Tokens.Typography.caption.weight(.medium))
                    .foregroundStyle(Tokens.Colors.label)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if family.busy == m.userId {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "play.fill")
                        .font(Tokens.Typography.small.weight(.semibold))
                        .foregroundStyle(Tokens.Colors.label3)
                }
            }
            .padding(.vertical, Tokens.Spacing.s1)
            .frame(minHeight: Tokens.Control.minHit, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(family.busy != nil || locked)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("title-family-\(m.userId)")
    }
}
