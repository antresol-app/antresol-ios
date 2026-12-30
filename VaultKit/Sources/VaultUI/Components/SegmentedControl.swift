import SwiftUI

/// The one selector for «one of a few» in the app: the sort segments, the
/// «Фильмы / Сериалы» switch, seasons, the reader's margins and spacing.
/// It is the system segmented picker (iOS 26: a glass track with a sliding
/// lens, Reduce Motion, VoiceOver, a 44-pt target and the system's
/// truncation), so a page never builds a row of segment buttons of its own
/// (the design-system guard fails on that). Where a label would be cut (long
/// Russian labels at a large text size) and at the accessibility text sizes
/// it becomes a menu button instead. A choice ticks the selection haptic.
struct SegmentedControl<Value: Hashable>: View {
    enum Layout {
        /// equal segments filling the width (sort bars, reader settings)
        case bar
        /// a bar as wide as its labels (seasons next to a count)
        case fit
    }

    var label: String
    var options: [Value]
    var selected: Value?
    var layout: Layout = .bar
    var title: (Value) -> String
    var select: (Value) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.flatGlass) private var flat
    @Environment(\.dynamicTypeSize) private var typeSize

    init(_ label: String, options: [Value], selected: Value?, layout: Layout = .bar,
         title: @escaping (Value) -> String, select: @escaping (Value) -> Void) {
        self.label = label
        self.options = options
        self.selected = selected
        self.layout = layout
        self.title = title
        self.select = select
    }

    init(_ label: String, options: [Value], selection: Binding<Value>, layout: Layout = .bar,
         title: @escaping (Value) -> String) {
        self.init(label, options: options, selected: selection.wrappedValue, layout: layout, title: title) { selection.wrappedValue = $0 }
    }

    var body: some View {
        Group {
            if flat {
                flatTrack
            } else if typeSize.isAccessibilitySize {
                menu
            } else {
                // the segments while every label fits whole; a menu when one would be cut
                ViewThatFits(in: .horizontal) {
                    picker
                    menu
                }
            }
        }
        .sensoryFeedback(.selection, trigger: selected)
    }

    private var selection: Binding<Value> { Binding(get: { selected ?? options[0] }, set: choose) }

    private var picker: some View {
        Picker(label, selection: selection) {
            ForEach(options, id: \.self) { Text(title($0)).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize(horizontal: layout == .fit, vertical: false)
    }

    /// The same choice as a glass menu button showing the current option
    /// (Apple's apps do this where segments would truncate).
    private var menu: some View {
        Menu {
            Picker(label, selection: selection) {
                ForEach(options, id: \.self) { Text(title($0)).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: Tokens.Spacing.s1) {
                Text(selected.map(title) ?? label)
                Image(systemName: "chevron.up.chevron.down").font(Tokens.Typography.badge)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityValue(selected.map(title) ?? "")
        }
        .chipButtonStyle()
        .menuIndicator(.hidden)
    }

    /// Component snapshots: ImageRenderer draws a platform picker as a placeholder.
    private var flatTrack: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { v in
                Text(title(v))
                    .font(Tokens.Typography.buttonSmall)
                    .foregroundStyle(Tokens.Colors.label)
                    .frame(maxWidth: layout == .bar ? .infinity : nil, minHeight: Tokens.Control.chipHeight)
                    .padding(.horizontal, Tokens.Spacing.s3)
                    .background(v == selected ? Tokens.Colors.fill1 : .clear, in: Capsule(style: .continuous))
            }
        }
        .padding(Tokens.Spacing.s0_5)
        .background(Tokens.Colors.fill3, in: Capsule(style: .continuous))
    }

    private func choose(_ v: Value) {
        guard v != selected else { return }
        Motion.run(.snappy(duration: Tokens.Duration.sheet), reduce: reduceMotion) { select(v) }
    }
}

/// Chips side by side, wrapping onto the next line when the row is full.
struct ChipFlow: Layout {
    /// Tokens.Spacing.s2 (a Layout cannot read the main-actor tokens).
    var spacing: CGFloat = 8
    /// Each row centred (a centred page header) instead of from the leading edge.
    var centered = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews) {
            var x = bounds.minX + (centered ? max(bounds.width - row.width, 0) / 2 : 0)
            for i in row.items {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var items: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, _ subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for i in subviews.indices {
            let size = subviews[i].sizeThatFits(.unspecified)
            let next = row.items.isEmpty ? size.width : row.width + spacing + size.width
            if !row.items.isEmpty, next > width {
                rows.append(row)
                row = Row()
            }
            row.width = row.items.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.items.append(i)
        }
        if !row.items.isEmpty { rows.append(row) }
        return rows
    }
}
