import SwiftUI

/// The large title of a tab's first screen, as the page's own first row
/// (iPhone and iPad): it scrolls away with the page under the soft scroll
/// edge, like the posters. The bar's own large title (iOS 26) with no bar
/// background slid up over the clock and, on «Кино», fought the pinned switch,
/// so the page draws the one title. The Mac window keeps its own title, so
/// there is nothing here. `caption` is a quiet line under it (what «Кино» shows,
/// when not all of it); `trailing` is a control at the row's end (an iPad's
/// bar has no room for «Кино»'s ⇅).
struct TabTitle<Trailing: View>: View {
    var title: String
    var caption: String?
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        #if os(iOS)
        HStack(alignment: .center, spacing: Tokens.Spacing.s3) {
            VStack(alignment: .leading, spacing: Tokens.Spacing.s0_5) {
                Text(title)
                    .font(Tokens.Typography.screenTitle)
                    .foregroundStyle(Tokens.Colors.label)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .accessibilityAddTraits(.isHeader)
                if let caption {
                    Text(caption)
                        .font(Tokens.Typography.meta)
                        .foregroundStyle(Tokens.Colors.label2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing()
        }
        .padding(.horizontal, Tokens.Spacing.gutter)
        #endif
    }
}

extension TabTitle where Trailing == EmptyView {
    init(title: String, caption: String? = nil) {
        self.init(title: title, caption: caption) { EmptyView() }
    }
}

/// A tab with nothing to show yet: its title over the empty state, on a page
/// that pulls down to load again (as «Видео»'s empty grid).
struct EmptyTabPage: View {
    var tab: String
    var systemImage: String
    var title: String
    var message: String
    var refresh: () async -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Spacing.s4) {
                TabTitle(title: tab)
                EmptyStateView(systemImage: systemImage, title: title, message: message)
                    .padding(.top, Tokens.Spacing.s16)
            }
            .padding(.top, Tokens.Spacing.s2)
            .padding(.bottom, Tokens.Spacing.s10)
        }
        .scrollIndicators(.hidden)
        .refreshable { await refresh() }
    }
}

/// A tab's large title that is also a menu («ТВ ⌄» → «Каналы» / «Телегид»),
/// as Apple's apps switch a tab's views from its title instead of a
/// segmented control. The ticked choice is the one shown; VoiceOver reads the
/// title and the choice.
struct TabTitleMenu<Value: Hashable>: View {
    var title: String
    var options: [Value]
    @Binding var selection: Value
    var label: (Value) -> String

    var body: some View {
        #if os(iOS)
        Menu {
            Picker(title, selection: $selection) {
                ForEach(options, id: \.self) { Text(label($0)).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: Tokens.Spacing.s2) {
                Text(title)
                    .font(Tokens.Typography.screenTitle)
                    .foregroundStyle(Tokens.Colors.label)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(Tokens.Typography.subsection)
                    .foregroundStyle(Tokens.Colors.label2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .accessibilityLabel(title)
        .accessibilityValue(label(selection))
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("tab-title-menu")
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Tokens.Spacing.gutter)
        #endif
    }
}

extension View {
    /// A full-bleed header's artwork that stretches when the page is pulled
    /// down past its top (the TV app's hero): it grows upward from its bottom
    /// edge by exactly the overscroll, so no edge of the picture and no gap
    /// above it ever shows. A visual effect only: no layout, no state, so the
    /// scroll stays smooth.
    func stretchyHeader() -> some View {
        visualEffect { content, proxy in
            let pulled = max(0, proxy.frame(in: .scrollView(axis: .vertical)).minY)
            let height = max(proxy.size.height, 1)
            let grown = (height + pulled) / height
            return content.scaleEffect(grown, anchor: .bottom)
        }
    }
}
