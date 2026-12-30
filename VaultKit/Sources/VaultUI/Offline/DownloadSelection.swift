import VaultCore

/// What «Изменить» of «Загрузки» can select: an item's row, or a season's
/// heading (all its episodes at once).
enum DownloadListItem: Hashable {
    case entry(DownloadKey)
    case season(String)
}

/// The edit mode of «Загрузки»: whether it is on and the rows selected in it.
/// A season's heading holds nothing of its own: it is selected while all its
/// rows are.
struct DownloadEditing: Equatable {
    private(set) var isActive = false
    private(set) var keys: Set<DownloadKey> = []

    mutating func begin() {
        isActive = true
        keys = []
    }

    /// «Готово».
    mutating func end() {
        isActive = false
        keys = []
    }

    /// The list's selection; `seasons`: each heading's rows.
    func items(seasons: [String: [DownloadKey]]) -> Set<DownloadListItem> {
        let whole = seasons.filter { !$0.value.isEmpty && keys.isSuperset(of: $0.value) }.keys
        return Set(keys.map(DownloadListItem.entry)).union(whole.map(DownloadListItem.season))
    }

    /// The list changed its selection to `items`: what was tapped is what
    /// differs from before (a heading stands for all its rows).
    mutating func select(_ items: Set<DownloadListItem>, seasons: [String: [DownloadKey]]) {
        let before = self.items(seasons: seasons)
        func rows(_ item: DownloadListItem) -> [DownloadKey] {
            switch item {
            case .entry(let key): [key]
            case .season(let id): seasons[id] ?? []
            }
        }
        for item in before.subtracting(items) { keys.subtract(rows(item)) }
        for item in items.subtracting(before) { keys.formUnion(rows(item)) }
    }

    func isAllSelected(_ all: [DownloadKey]) -> Bool {
        !all.isEmpty && keys.isSuperset(of: all)
    }

    /// «Выбрать все», or «Снять выбор» once everything is.
    mutating func toggleAll(_ all: [DownloadKey]) {
        keys = isAllSelected(all) ? [] : Set(all)
    }

    /// The list now holds `all`: a row that left is no longer selected, and an
    /// empty list leaves the mode.
    mutating func listChanged(_ all: [DownloadKey]) {
        keys.formIntersection(all)
        if all.isEmpty { end() }
    }
}
