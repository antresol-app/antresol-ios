import SwiftUI
import VaultCore

/// The capsule at the top of the picture while watching together (the approved mock FixA): who is in (a ring on
/// the one who speaks), a divider, then the system glass buttons — the sound (lit while its card is open), the
/// microphone (crossed when off, red when the system refused it, dimmed until the voice room is up), the reactions —
/// and «Выйти», the prominent red one. «Нет связи» takes the place of the faces' calm while the room is lost.
///
/// Where all of them do not fit (an upright phone with four or more, or «Нет связи»), at most three faces
/// overlap with «+N» for the rest, then the lost-room label keeps its glyph only: the buttons, «Выйти» among
/// them, are always whole.
///
/// The sound button opens the balance card under the capsule: the same glass group, so the card grows out of the
/// capsule, exactly as wide as the capsule (measured), its corners the capsule's, 8 pt below it.
struct TogetherCapsule: View {
    var members: [TogetherMember]
    var speaking: Set<Int64>
    var micOn: Bool
    /// The microphone was refused: it stays crossed in red, and a tap explains.
    var micDenied: Bool
    var offline: Bool
    /// The voice room is joined: until then the microphone is dimmed (a tap says why).
    var voiceReady = true
    /// The balance card under the capsule is open (the sound button stays lit).
    var soundOpen = false
    /// The film/voices balance the card sets; no card without it.
    var balance: Binding<Double>?
    var onSound: () -> Void
    var onMic: () -> Void
    var onReact: () -> Void
    var onLeave: () -> Void

    @State private var width: CGFloat?
    @Namespace private var glassSpace

    /// The capsule's height: the 44-pt buttons and its inset around them (the card's corners are half of it).
    static let height = Tokens.Control.minHit + 2 * Tokens.Control.capsuleInset
    /// The leave glyph (`OpticalCenter` moves it onto the circle's centre).
    static let leaveSymbol = "rectangle.portrait.and.arrow.right"

    private var present: [TogetherMember] {
        members.filter { $0.status != TogetherStatus.left && $0.status != TogetherStatus.declined }
    }

    var body: some View {
        GlassGroup(spacing: Tokens.Spacing.s2) {
            VStack(spacing: Tokens.Spacing.s2) {
                capsule
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                if soundOpen, let balance {
                    TogetherBalanceCard(balance: balance)
                        .frame(width: width)
                        .glass(in: RoundedRectangle(cornerRadius: Self.height / 2, style: .continuous))
                        .glassEffectID("balance", in: glassSpace)
                        .glassEffectTransition(.matchedGeometry)
                }
            }
        }
    }

    /// How the capsule gives way when it is wider than the screen: the first of these that fits.
    private struct Fit: Hashable {
        /// The most faces shown (nil: everyone, side by side).
        var faces: Int?
        /// «Нет связи» in words (else its glyph alone).
        var words = true
    }

    private static let fits = [Fit(faces: nil), Fit(faces: 3), Fit(faces: 3, words: false), Fit(faces: 2, words: false)]

    /// Who has a face and who is in «+N»: the first `limit`, and a hidden one who speaks takes the place of the
    /// last silent one, so the ring is never out of sight.
    static func faces(_ present: [TogetherMember], speaking: Set<Int64>, limit: Int?)
        -> (shown: [TogetherMember], hidden: [TogetherMember]) {
        guard let limit, present.count > limit else { return (present, []) }
        var shown = Array(present.prefix(limit))
        for talker in present.dropFirst(limit) where speaking.contains(talker.id) {
            guard let i = shown.lastIndex(where: { !speaking.contains($0.id) }) else { break }
            shown.remove(at: i)
            shown.append(talker)
        }
        let ids = Set(shown.map(\.id))
        return (shown, present.filter { !ids.contains($0.id) })
    }

    private var capsule: some View {
        ViewThatFits(in: .horizontal) {
            ForEach(Self.fits, id: \.self) { row($0) }
        }
        .padding(.vertical, Tokens.Control.capsuleInset)
        .padding(.leading, Tokens.Control.capsuleLead)
        .padding(.trailing, Tokens.Control.capsuleInset)
        .glass(in: Capsule(style: .continuous))
        .glassEffectID("capsule", in: glassSpace)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.togetherCapsule)
    }

    @ViewBuilder private func faceRow(limit: Int?) -> some View {
        let faces = Self.faces(present, speaking: speaking, limit: limit)
        let overlapped = limit != nil
        HStack(spacing: overlapped ? -Tokens.Control.togetherFaceOverlap : Tokens.Control.togetherFaceGap) {
            ForEach(faces.shown) { member in
                face(member)
                    // an opaque rim parts the overlapping ones (and a dimmed face does not show its neighbour)
                    .background {
                        if overlapped {
                            Circle().fill(Tokens.Colors.stage).padding(-Tokens.Stroke.selection)
                        }
                    }
                    .zIndex(speaking.contains(member.id) ? 1 : 0)
            }
            if !faces.hidden.isEmpty {
                Circle()
                    .fill(Tokens.Colors.glassFallbackDark)
                    .frame(width: Tokens.Control.togetherFace, height: Tokens.Control.togetherFace)
                    .overlay {
                        Text(verbatim: "+\(faces.hidden.count)")
                            .font(Tokens.Typography.captionStrong)
                            .foregroundStyle(Tokens.Colors.onMedia)
                            .lineLimit(1)
                            .minimumScaleFactor(Tokens.Control.togetherMoreMinScale)
                            .padding(.horizontal, Tokens.Spacing.s0_5)
                    }
                    .zIndex(2)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(faces.hidden.map(\.name).joined(separator: ", "))
            }
        }
    }

    private func row(_ fit: Fit) -> some View {
        HStack(spacing: Tokens.Control.togetherDividerGap) {
            faceRow(limit: fit.faces)
            if offline {
                let label = Label(L10n.togetherOffline, systemImage: "wifi.exclamationmark")
                    .font(Tokens.Typography.captionStrong)
                    .foregroundStyle(Tokens.Colors.orange)
                    .lineLimit(1)
                if fit.words {
                    label
                } else {
                    label.labelStyle(.iconOnly)
                }
            }
            Rectangle()
                .fill(Tokens.Colors.hairline)
                .frame(width: Tokens.Stroke.regular, height: Tokens.Control.togetherDivider)
            HStack(spacing: 0) {
                button("speaker.wave.2", label: L10n.togetherSound, selected: soundOpen, action: onSound)
                mic
                button(Tokens.Symbols.reactions, label: L10n.togetherReactions, action: onReact)
                leave
            }
        }
    }

    /// Where the capsule's top sits over the player: under the chrome's top row (`topRow`: its height with its
    /// padding, as the chrome reports it), the row's own gap between them, so the two never touch.
    static func top(below topRow: CGFloat) -> CGFloat { topRow + Tokens.Spacing.s3 }

    /// The least inset from the screen's sides: the chrome's top row's (the capsule itself is centred, as the
    /// system's SharePlay controls are).
    static let inset = Tokens.Spacing.s5

    private func face(_ member: TogetherMember) -> some View {
        let talking = speaking.contains(member.id)
        return Avatar(name: member.name, avatar: member.avatar, photo: member.photo, size: Tokens.Control.togetherFace)
            .opacity(member.status == TogetherStatus.invited ? Tokens.Opacity.disabled : 1)
            .overlay {
                Circle()
                    .strokeBorder(Tokens.Colors.onMedia, lineWidth: Tokens.Stroke.ring)
                    .opacity(talking ? 1 : 0)
            }
            .motion(.easeOut(duration: Tokens.Duration.instant), value: talking)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(talking ? L10n.togetherSpeaking(member.name) : member.name)
    }

    private var mic: some View {
        let label = micDenied ? L10n.togetherMicDenied : (micOn ? L10n.togetherMicOff : L10n.togetherMicOn)
        return Button(action: onMic) {
            Image(systemName: micOn ? "mic" : "mic.slash")
                .foregroundStyle(micDenied && !micOn ? Tokens.Colors.red : Tokens.Colors.onMedia)
                .opacity(voiceReady ? 1 : Tokens.Opacity.disabled)
                .capsuleGlyph()
        }
        .capsuleButtonStyle()
        .accessibilityLabel(label)
        .accessibilityAddTraits(micOn ? .isSelected : [])
    }

    private func button(_ symbol: String, label: String, selected: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).capsuleGlyph()
        }
        .capsuleButtonStyle(selected: selected)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var leave: some View {
        Button(action: onLeave) {
            Image(systemName: Self.leaveSymbol)
                .opticallyCentered(Self.leaveSymbol)
                .capsuleGlyph()
        }
        .capsuleButtonStyle(prominent: Tokens.Colors.red)
        .accessibilityLabel(L10n.togetherLeave)
    }
}

/// The five reactions in one glass row, at the bottom right of the picture (the mock's): a tap sends one.
struct TogetherReactionPicker: View {
    var emojis: [String]
    var onPick: (String) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(emojis, id: \.self) { emoji in
                Button { onPick(emoji) } label: {
                    Text(emoji)
                        .font(Tokens.Typography.reaction)
                        .frame(width: Tokens.Control.togetherTile, height: Tokens.Control.minHit)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.togetherReaction(emoji))
            }
        }
        .padding(.horizontal, Tokens.Spacing.s1)
        .glass(in: Capsule(style: .continuous))
    }
}

/// The reactions that float up the leading edge for two seconds, newest at the bottom.
struct TogetherFloatingReactions: View {
    struct Item: Identifiable, Equatable {
        var id: Int
        var emoji: String
        var name: String
    }

    var items: [Item]

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s1) {
            ForEach(items) { item in
                Text(item.emoji)
                    .font(Tokens.Typography.reaction)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .accessibilityLabel(L10n.togetherReaction(item.emoji) + ", " + item.name)
            }
        }
        .motion(.easeOut(duration: Tokens.Duration.standard), value: items)
        .allowsHitTesting(false)
    }
}
