import SwiftUI
import VaultCore

/// The profiles that may be asked, as faces in centred rows (AirDrop's people): a tap marks one with the blue check;
/// one that may not watch the title is grey, and a tap on it says why in the server's words under the row.
/// All tiles are equally wide (`Tokens.Control.inviteColumn`…`inviteColumnWide`), so the faces keep one pitch and the
/// group sits on the sheet's centre line under the title; a family wider than the sheet goes on in a second centred row.
struct TogetherInviteRow: View {
    var people: [TogetherPerson]
    var selection: Set<Int64>
    /// The grey profile whose reason shows.
    var explained: Int64?
    var onTap: (TogetherPerson) -> Void

    private var reason: String? {
        guard let explained, let person = people.first(where: { $0.id == explained }), !person.ok else { return nil }
        let why = person.reason.flatMap { $0.isEmpty ? nil : $0 } ?? L10n.togetherNoReason
        return L10n.togetherCannot(person.name, why)
    }

    var body: some View {
        VStack(spacing: Tokens.Spacing.s3) {
            CenteredTiles(minWidth: Tokens.Control.inviteColumn, maxWidth: Tokens.Control.inviteColumnWide,
                          rowSpacing: Tokens.Spacing.s4) {
                ForEach(people) { person in
                    tile(person)
                }
            }
            if let reason {
                Text(reason)
                    .font(Tokens.Typography.caption)
                    .foregroundStyle(Tokens.Colors.label2)
                    .multilineTextAlignment(.center)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity)
        .motion(.easeInOut(duration: Tokens.Duration.quick), value: explained)
    }

    private func tile(_ person: TogetherPerson) -> some View {
        let selected = selection.contains(person.id)
        return Button { onTap(person) } label: {
            VStack(spacing: Tokens.Spacing.s1) {
                Avatar(name: person.name, avatar: person.avatar, photo: person.photo, size: Tokens.Control.inviteFace)
                    .overlay(alignment: .bottomTrailing) {
                        if selected { check }
                    }
                // one line at one size for every name (a row of mixed sizes reads as a mistake); a long one ends in
                // «…», never broken inside a word
                Text(person.name)
                    .font(Tokens.Typography.small)
                    .foregroundStyle(Tokens.Colors.label)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    // clear of the next tile's name
                    .padding(.horizontal, Tokens.Spacing.s0_5)
            }
            .frame(maxWidth: .infinity)
            .opacity(person.ok ? 1 : Tokens.Opacity.disabled)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(person.ok ? L10n.togetherAsk(person.name) : L10n.togetherCannot(person.name, person.reason ?? L10n.togetherNoReason))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var check: some View {
        Image(systemName: "checkmark")
            .font(Tokens.Typography.badge)
            .foregroundStyle(Tokens.Colors.onMedia)
            .frame(width: Tokens.Control.inviteCheck, height: Tokens.Control.inviteCheck)
            .background { Circle().fill(Tokens.Colors.accent) }
            .overlay { Circle().strokeBorder(Tokens.Colors.bgElevated, lineWidth: Tokens.Stroke.selection) }
    }
}

/// The invitation sheet's content, on the sheet's centre line under its title: the title that plays and where it goes
/// on from, the profiles to ask (or why there are none).
struct TogetherInviteContent: View {
    enum Phase: Equatable {
        case loading
        case failed
        case people([TogetherPerson])
    }

    var title: String
    /// «с 1:12:40».
    var place: String
    var phase: Phase
    var selection: Set<Int64>
    var explained: Int64?
    var error: String?
    var onTap: (TogetherPerson) -> Void
    var onRetry: () -> Void

    var body: some View {
        VStack(spacing: Tokens.Spacing.s5) {
            VStack(spacing: Tokens.Spacing.s0_5) {
                Text(title)
                    .font(Tokens.Typography.cardTitle)
                    .foregroundStyle(Tokens.Colors.label)
                    .lineLimit(2)
                Text(place)
                    .font(Tokens.Typography.meta)
                    .foregroundStyle(Tokens.Colors.label2)
            }
            .multilineTextAlignment(.center)
            switch phase {
            case .loading:
                ProgressView().frame(maxWidth: .infinity)
            case .failed:
                EmptyStateView(message: L10n.togetherLoadFailed, retry: onRetry)
            case .people(let people) where people.isEmpty:
                Text(L10n.togetherNobody)
                    .font(Tokens.Typography.meta)
                    .foregroundStyle(Tokens.Colors.label2)
                    .multilineTextAlignment(.center)
            case .people(let people):
                TogetherInviteRow(people: people, selection: selection, explained: explained, onTap: onTap)
            }
            if let error {
                Text(error)
                    .font(Tokens.Typography.caption)
                    .foregroundStyle(Tokens.Colors.red)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        // straight under the sheet's bar (whose own bottom margin is the gap under the title)
        .padding(.horizontal, Tokens.Spacing.s4)
        .padding(.bottom, Tokens.Spacing.s5)
    }
}

/// «Смотреть вместе»: the sheet that asks the family, with «Позвать» / «Позвать (N)» under the content. As tall as what
/// it holds (`contentFittedSheet`): no empty band between the faces and the button at the medium detent.
struct TogetherInviteSheet: View {
    typealias Phase = TogetherInviteContent.Phase

    var title: String
    var place: String
    var phase: Phase
    var selection: Set<Int64>
    var explained: Int64?
    var starting: Bool
    var error: String?
    var onTap: (TogetherPerson) -> Void
    var onInvite: () -> Void
    var onRetry: () -> Void
    var onClose: () -> Void

    @State private var barHeight: CGFloat = 0
    @State private var contentHeight: CGFloat = 0
    @State private var buttonHeight: CGFloat = 0

    var body: some View {
        SheetChrome(title: L10n.togetherTitle, onCancel: onClose) {
            ScrollView {
                TogetherInviteContent(title: title, place: place, phase: phase, selection: selection, explained: explained,
                                      error: error, onTap: onTap, onRetry: onRetry)
                    .onGeometryChange(for: CGFloat.self, of: \.size.height) { contentHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            // the sheet's grabber and bar as this sheet really draws them (the text size, the glass)
            .onGeometryChange(for: CGFloat.self, of: \.safeAreaInsets.top) { barHeight = $0 }
            .safeAreaInset(edge: .bottom) {
                TogetherInviteButton(count: selection.count, busy: starting, action: onInvite)
                    .onGeometryChange(for: CGFloat.self, of: \.size.height) { buttonHeight = $0 }
            }
        }
        .contentFittedSheet(height: contentHeight > 0 ? barHeight + contentHeight + buttonHeight : 0)
    }
}

/// «Позвать» / «Позвать (N)»: the sheet's one action, as wide as the sheet. Nobody is marked when the sheet opens
///, so it starts as «Позвать», disabled, and counts the marked from the first one.
struct TogetherInviteButton: View {
    var count: Int
    var busy: Bool
    var action: () -> Void

    static func label(count: Int) -> String { count == 0 ? L10n.togetherInviteNone : L10n.togetherInvite(count) }

    var body: some View {
        ActionButton(Self.label(count: count), role: .accent, fill: true, busy: busy, action: action)
            .disabled(count == 0)
            .padding(.horizontal, Tokens.Spacing.s4)
            .padding(.bottom, Tokens.Spacing.s2)
    }
}

/// Equal tiles in centred rows: as many to a row as fit at `minWidth`, each then as wide as the row allows up to
/// `maxWidth`, every row centred on the container's middle (the invitation's faces: one pitch whatever the names, and
/// the group on the sheet's centre line).
struct CenteredTiles: Layout {
    var minWidth: CGFloat
    var maxWidth: CGFloat
    var rowSpacing: CGFloat

    private func perRow(_ width: CGFloat?, count: Int) -> Int {
        guard let width, width.isFinite else { return max(count, 1) }
        return max(1, min(count, Int((width / minWidth).rounded(.down))))
    }

    private func tileWidth(_ width: CGFloat?, count: Int) -> CGFloat {
        guard let width, width.isFinite else { return maxWidth }
        return min(maxWidth, max(minWidth, width / CGFloat(perRow(width, count: count))))
    }

    private func rows(_ subviews: Subviews, width: CGFloat?) -> [Range<Int>] {
        let n = perRow(width, count: subviews.count)
        return stride(from: 0, to: subviews.count, by: n).map { $0..<min($0 + n, subviews.count) }
    }

    private func height(_ row: Range<Int>, _ subviews: Subviews, tile: CGFloat) -> CGFloat {
        row.map { subviews[$0].sizeThatFits(.init(width: tile, height: nil)).height }.max() ?? 0
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let tile = tileWidth(proposal.width, count: subviews.count)
        let rows = rows(subviews, width: proposal.width)
        let heights = rows.reduce(0) { $0 + height($1, subviews, tile: tile) } + rowSpacing * CGFloat(max(rows.count - 1, 0))
        let widest = CGFloat(rows.map(\.count).max() ?? 0) * tile
        return CGSize(width: proposal.width.map { $0.isFinite ? $0 : widest } ?? widest, height: heights)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let tile = tileWidth(bounds.width, count: subviews.count)
        var y = bounds.minY
        for row in rows(subviews, width: bounds.width) {
            var x = bounds.midX - CGFloat(row.count) * tile / 2
            for index in row {
                subviews[index].place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: .init(width: tile, height: nil))
                x += tile
            }
            y += height(row, subviews, tile: tile) + rowSpacing
        }
    }
}
