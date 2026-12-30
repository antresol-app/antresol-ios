import SwiftUI
import VaultCore

/// One short line over the picture about a person: «Саша говорит» (with the voice's level bars) or «Папа:
/// пауза». A glass capsule at the top, under the together capsule (and in its place while the player's buttons
/// are hidden, when the capsule is hidden too).
struct TogetherNote: View {
    var text: String
    var member: TogetherMember?
    var speaking = false

    var body: some View {
        HStack(spacing: Tokens.Spacing.s2) {
            if let member {
                Avatar(name: member.name, avatar: member.avatar, photo: member.photo, size: Tokens.Control.avatarMenu)
            }
            Text(text)
                .font(Tokens.Typography.captionStrong)
                .foregroundStyle(Tokens.Colors.label)
                .lineLimit(1)
            if speaking {
                LevelBars()
            }
        }
        .padding(.leading, member == nil ? Tokens.Spacing.s4 : Tokens.Spacing.s1)
        .padding(.trailing, Tokens.Spacing.s4)
        .padding(.vertical, Tokens.Spacing.s1)
        .glass(in: Capsule(style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .accessibilityAddTraits(.isStaticText)
    }
}

/// Four small green bars: a voice is on (the mock's level mark; decoration, the line says it).
private struct LevelBars: View {
    private static let heights: [CGFloat] = [0.4, 0.9, 0.6, 0.8]

    var body: some View {
        HStack(alignment: .center, spacing: Tokens.Spacing.s0_5) {
            ForEach(Self.heights.indices, id: \.self) { i in
                Capsule()
                    .fill(Tokens.Colors.green)
                    .frame(width: Tokens.Control.levelBarWidth, height: Tokens.Control.levelBarHeight * Self.heights[i])
            }
        }
        .frame(height: Tokens.Control.levelBarHeight)
        .accessibilityHidden(true)
    }
}

/// «Ждём Папу…»: the film is held for somebody. Everyone else with how they are, and, after twenty seconds,
/// the pill «Начать без них».
struct TogetherWaitCard: View {
    enum State: Equatable {
        /// In, and the picture is ready.
        case ready
        /// In, its picture is loading or stalls.
        case buffering
        /// Asked, and not here yet.
        case expected
    }

    struct Row: Identifiable, Equatable {
        var member: TogetherMember
        var state: State
        var id: Int64 { member.id }
    }

    var names: [String]
    var rows: [Row]
    var canStartWithout: Bool
    var onStartWithout: () -> Void

    private func caption(_ state: State) -> String {
        switch state {
        case .ready: L10n.togetherReady
        case .buffering: L10n.togetherLoading
        case .expected: L10n.togetherExpected
        }
    }

    var body: some View {
        VStack(spacing: Tokens.Spacing.s3) {
            Text(L10n.togetherWaiting(names.joined(separator: ", ")))
                .font(Tokens.Typography.subsection)
                .foregroundStyle(Tokens.Colors.label)
                .multilineTextAlignment(.center)
            HStack(alignment: .top, spacing: Tokens.Spacing.s4) {
                ForEach(rows) { row in
                    VStack(spacing: Tokens.Spacing.s1) {
                        Avatar(name: row.member.name, avatar: row.member.avatar, photo: row.member.photo, size: Tokens.Control.waitFace)
                            .opacity(row.state == .ready ? 1 : Tokens.Opacity.disabled)
                        Text(caption(row.state))
                            .font(Tokens.Typography.caption)
                            .foregroundStyle(row.state == .ready ? Tokens.Colors.green : Tokens.Colors.label2)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(row.member.name + ", " + caption(row.state))
                }
            }
            if canStartWithout {
                ActionButton(L10n.togetherStartWithout, role: .quiet, size: .compact, action: onStartWithout)
            }
        }
        .padding(Tokens.Spacing.s5)
        .frame(maxWidth: Tokens.Control.togetherCardWidth)
        .glass(in: RoundedRectangle(cornerRadius: Tokens.Radius.largeCard, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}

/// «Мама зовёт смотреть «Песчаное море»»: the invitation while the app is open (the push's own layout: the text
/// above, two equal buttons under it). The title wraps to a second line, it is never cut. «Позже» only hides it.
struct TogetherBanner: View {
    var from: TogetherProfile
    var title: String
    var onWatch: () -> Void
    var onLater: () -> Void

    var body: some View {
        VStack(spacing: Tokens.Spacing.s3) {
            HStack(spacing: Tokens.Spacing.s3) {
                Avatar(name: from.name, avatar: from.avatar, photo: from.photo, size: Tokens.Control.avatarToolbar)
                Text(L10n.togetherBanner(from.name, title))
                    .font(Tokens.Typography.cardTitle)
                    .foregroundStyle(Tokens.Colors.label)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: Tokens.Spacing.s2) {
                ActionButton(L10n.watch, role: .quiet, size: .compact, fill: true, action: onWatch)
                ActionButton(L10n.togetherLater, role: .quiet, size: .compact, fill: true, action: onLater)
            }
        }
        .padding(Tokens.Spacing.s3)
        .frame(maxWidth: Tokens.Control.togetherBannerWidth)
        .glass(in: RoundedRectangle(cornerRadius: Tokens.Radius.largeCard, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}
