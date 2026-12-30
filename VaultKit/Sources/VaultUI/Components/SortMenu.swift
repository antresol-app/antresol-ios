import SwiftUI

/// «Сортировка» of a list or grid page: one ↑↓ item in the navigation bar
/// whose menu ticks the current order (Music's «Сортировать»). It takes
/// no room above the content, unlike a row of sort segments. `inPage`: the
/// same menu as a glass circle in the page's own title row, for a bar with no
/// room (an iPad's tab bar leaves the bar's end two items).
struct SortMenu<Value: Hashable, Extra: View>: View {
    var options: [Value]
    @Binding var selection: Value
    var title: (Value) -> String
    var inPage = false
    /// What follows the sort in the same menu («Кино»'s «Показать»).
    @ViewBuilder var extra: () -> Extra

    var body: some View {
        let menu = Menu {
            Picker(L10n.sortLabel, selection: $selection) {
                ForEach(options, id: \.self) { Text(title($0)).tag($0) }
            }
            .pickerStyle(.inline)
            extra()
        } label: {
            if inPage {
                Image(systemName: "arrow.up.arrow.down").iconGlyph()
            } else {
                Image(systemName: "arrow.up.arrow.down")
            }
        }
        .accessibilityLabel(L10n.sortLabel)
        .accessibilityValue(title(selection))
        if inPage {
            menu.iconButtonStyle().menuIndicator(.hidden)
        } else {
            menu.barItem()
        }
    }
}

extension SortMenu where Extra == EmptyView {
    init(options: [Value], selection: Binding<Value>, title: @escaping (Value) -> String) {
        self.init(options: options, selection: selection, title: title) { EmptyView() }
    }
}

extension View {
    /// The page's SortMenu in the navigation bar.
    func sortMenu<Value: Hashable>(_ options: [Value], selection: Binding<Value>, title: @escaping (Value) -> String) -> some View {
        toolbar {
            // before the downloads badge and the avatar, which stays trailing-most (Apple's account button)
            #if os(iOS)
            ToolbarItem(placement: .topBarTrailing) {
                SortMenu(options: options, selection: selection, title: title)
            }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            #else
            ToolbarItem(placement: .primaryAction) {
                SortMenu(options: options, selection: selection, title: title)
            }
            #endif
        }
    }
}
