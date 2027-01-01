import SwiftUI
import VaultCore

/// «Загрузки» (the profile menu, the toolbar badge): what this
/// profile saved, the space it takes and what is left, the other profiles'
/// share with «Удалить», and «Загружать только по Wi-Fi».
struct DownloadsView: View {
    @Bindable var model: AppModel
    @State private var confirmOthers = false
    @State private var editing = DownloadEditing()
    @State private var confirmSelected = false
    /// The row or the season whose delete is being asked about.
    @State private var deleting: DownloadKey?
    @State private var deletingSeason: String?
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    private var center: DownloadCenter { model.downloadCenter }

    var body: some View {
        let shelves = Self.sections(center)
        let groups = center.seasonGroups
        let seasons = Self.seasonKeys(groups)
        let rows = Self.rows(shelves, groups: groups, ungrouped: center.ungroupedEpisodes)
        let keys = rows.map(\.entry.key)
        let empty = center.entries.isEmpty && center.queued.isEmpty

        List(selection: Binding(get: { editing.items(seasons: seasons) }, set: { editing.select($0, seasons: seasons) })) {
            StorageSummary(used: center.usedBytes, free: center.freeBytes, others: center.otherProfilesBytes,
                           canRemoveOthers: model.canRemoveOtherProfiles) {
                confirmOthers = true
            }
            .plainLine(top: Tokens.Spacing.s4)
            HStack {
                Text(L10n.wifiOnly).font(Tokens.Typography.body).foregroundStyle(Tokens.Colors.label)
                Spacer(minLength: Tokens.Spacing.s3)
                Toggle(L10n.wifiOnly, isOn: Binding(get: { center.wifiOnly }, set: { center.wifiOnly = $0 }))
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
            .tint(Tokens.Colors.accent)
            .padding(.horizontal, Tokens.Spacing.s4)
            .frame(minHeight: Tokens.Control.height)
            .surface()
            .plainLine(top: Tokens.Spacing.s6)
            if center.queueNoSpace {
                Label(L10n.noSpaceOnDevice, systemImage: "exclamationmark.triangle")
                    .font(Tokens.Typography.body)
                    .foregroundStyle(Tokens.Colors.orange)
                    .plainLine(top: Tokens.Spacing.s6)
            }
            if let error = model.savedError {
                Text(error)
                    .font(Tokens.Typography.body)
                    .foregroundStyle(Tokens.Colors.red)
                    .plainLine(top: Tokens.Spacing.s6)
            }
            if empty {
                EmptyDownloads(title: L10n.nothingSaved, hint: nil, systemImage: "arrow.down.circle")
                    .plainLine(top: Tokens.Spacing.s6)
            } else {
                ForEach(shelves) { section in
                    SectionHeader(section.title)
                        .plainLine(top: Tokens.Spacing.s6, bottom: Tokens.Spacing.s2)
                    if section.kind == .episode {
                        ForEach(groups) { group in
                            seasonHeader(group)
                            ForEach(group.rows) { row in
                                line(row, keep: center.keep(row.entry.key), last: row.id == group.rows.last?.id)
                            }
                        }
                        let ungrouped = center.ungroupedEpisodes
                        ForEach(ungrouped) { entry in
                            line(SeasonGroup.Row(entry: entry, pending: false), last: entry.id == ungrouped.last?.id)
                        }
                    } else {
                        ForEach(section.entries) { entry in
                            line(SeasonGroup.Row(entry: entry, pending: false), last: entry.id == section.entries.last?.id)
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .environment(\.defaultMinListRowHeight, 0)
        .scrollContentBackground(.hidden)
        .scrollIndicators(.hidden)
        .contentMargins(.bottom, Tokens.Spacing.s4, for: .scrollContent)
        .background(Tokens.Colors.bg)
        .task { await center.refresh() }
        .onChange(of: keys) { _, now in editing.listChanged(now) }
        // a failed open belongs to this screen only (the offline home shows its own)
        .onDisappear {
            model.savedError = nil
            editing.end()
        }
        .alert(L10n.otherProfiles(L10n.fileSize(center.otherProfilesBytes)), isPresented: $confirmOthers) {
            Button(L10n.delete, role: .destructive) { model.removeOtherProfiles() }
            Button(L10n.cancel, role: .cancel) {}
        }
        // the system large title: it folds into the bar on scroll and names
        // the page in the back button's menu (HIG Navigation bars)
        .navigationTitle(L10n.downloadsTitle)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.large)
        .environment(\.editMode, .constant(editing.isActive ? .active : .inactive))
        .navigationBarBackButtonHidden(editing.isActive)
        // the selection's bar takes the tab bar's place (Photos, Files)
        .toolbar(editing.isActive && sizeClass == .compact ? .hidden : .automatic, for: .tabBar)
        .toolbar {
            if editing.isActive {
                ToolbarItem(placement: .topBarLeading) {
                    Button(editing.isAllSelected(keys) ? L10n.deselectAll : L10n.selectAll) {
                        withAnimation { editing.toggleAll(keys) }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    SheetConfirmButton(label: L10n.done) { withAnimation { editing.end() } }
                }
                ToolbarSpacer(.flexible, placement: .bottomBar)
                ToolbarItem(placement: .bottomBar) {
                    Button(editing.keys.isEmpty ? L10n.delete : L10n.deleteDownloads(editing.keys.count), role: .destructive) {
                        confirmSelected = true
                    }
                    .tint(Tokens.Colors.red)
                    .disabled(editing.keys.isEmpty)
                    .confirmationDialog(L10n.deleteDownloads(editing.keys.count), isPresented: $confirmSelected) {
                        Button(L10n.deleteDownloads(editing.keys.count), role: .destructive) { deleteSelected() }
                        Button(L10n.cancel, role: .cancel) {}
                    }
                }
            } else if !empty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L10n.edit) { withAnimation { editing.begin() } }
                        .accessibilityIdentifier("downloads-edit")
                }
            }
        }
        #endif
    }

    /// An item's row: a swipe deletes it (the TV app asks first) or cancels
    /// its save; in edit mode it is selected instead.
    private func line(_ row: SeasonGroup.Row, keep: Bool? = nil, last: Bool) -> some View {
        let entry = row.entry
        let action = Self.swipeAction(DownloadCenter.state(of: entry), pending: row.pending)
        return DownloadRow(entry: entry, state: DownloadCenter.state(of: entry), media: center.media, pending: row.pending,
                           keep: keep, editing: editing.isActive, onOpen: { open(entry) }, perform: { perform(row, $0) })
            .equatable()
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                // no destructive role: the list would take the row out before the answer
                Button(action == .cancel ? L10n.cancel : L10n.delete, systemImage: action == .cancel ? "xmark" : "trash") {
                    if action == .cancel { perform(row, .cancel) } else { deleting = entry.key }
                }
                .tint(Tokens.Colors.red)
            }
            // an alert: a dialog of a row is a bubble over the rows above it, and does not say whose it is
            .alert(entry.title, isPresented: presented($deleting, entry.key)) {
                Button(L10n.deleteDownloads(1), role: .destructive) { perform(row, .remove) }
                Button(L10n.cancel, role: .cancel) {}
            }
            .tag(DownloadListItem.entry(entry.key))
            .listRowBackground(rowBackground(editing.keys.contains(entry.key)))
            .selectionDisabled(!editing.isActive)
            .listRowInsets(EdgeInsets(top: 0, leading: Tokens.Spacing.gutter, bottom: 0, trailing: Tokens.Spacing.gutter))
            .listRowSeparator(.hidden, edges: .top)
            .listRowSeparator(last ? .hidden : .visible, edges: .bottom)
            .listRowSeparatorTint(Tokens.Colors.separator)
            .alignmentGuide(.listRowSeparatorLeading) { d in d[.leading] + DownloadRow.artworkWidth + Tokens.Spacing.s3 }
            .alignmentGuide(.listRowSeparatorTrailing) { d in d[.trailing] }
    }

    private func seasonHeader(_ group: SeasonGroup) -> some View {
        SeasonHeader(group: group, editing: editing.isActive) {
            center.cancelSeason(seriesId: group.seriesId, season: group.season)
        }
        .contextMenu {
            if !editing.isActive {
                Button(L10n.removeSeasonFromDevice, systemImage: "trash", role: .destructive) { deletingSeason = group.id }
            }
        }
        .accessibilityAction(named: L10n.removeSeasonFromDevice) { deletingSeason = group.id }
        .alert(group.seriesTitle + " · " + L10n.seasonLabel(group.season), isPresented: presented($deletingSeason, group.id)) {
            Button(L10n.removeSeasonFromDevice, role: .destructive) {
                center.removeSeason(seriesId: group.seriesId, season: group.season, episodes: group.rows.map(\.entry.key.id))
            }
            Button(L10n.cancel, role: .cancel) {}
        }
        .tag(DownloadListItem.season(group.id))
        .listRowBackground(rowBackground(editing.keys.isSuperset(of: group.rows.map(\.entry.key))))
        .selectionDisabled(!editing.isActive)
        .plainRow(top: Tokens.Spacing.s2, bottom: Tokens.Spacing.s1)
    }

    /// A selected row is marked quietly, as in Apple's lists: without it the list fills it with the tint.
    private func rowBackground(_ selected: Bool) -> Color {
        selected ? Tokens.Colors.fill3 : Tokens.Colors.bg
    }

    /// Whether the dialog of `id` is up (each row asks in its own place).
    private func presented<ID: Equatable>(_ asked: Binding<ID?>, _ id: ID) -> Binding<Bool> {
        Binding(get: { asked.wrappedValue == id }, set: { if !$0 && asked.wrappedValue == id { asked.wrappedValue = nil } })
    }

    private func open(_ entry: OfflineEntry) {
        if let route = Self.route(entry.key) {
            model.open(route)
        } else {
            Task { await model.openSong(entry) }
        }
    }

    private func perform(_ row: SeasonGroup.Row, _ action: SaveText.Action) {
        if row.pending {
            center.cancel(row.entry.key)
        } else {
            model.run(action, on: row.entry)
        }
    }

    private func deleteSelected() {
        center.remove(Array(editing.keys))
        withAnimation { editing.end() }
    }

    /// What a swipe does: a save under way or queued is cancelled, anything else is deleted.
    static func swipeAction(_ state: SaveState, pending: Bool) -> SaveText.Action {
        pending || state.isActive ? .cancel : .remove
    }

    /// Every row of the screen, top to bottom.
    static func rows(_ shelves: [OfflineSection], groups: [SeasonGroup], ungrouped: [OfflineEntry]) -> [SeasonGroup.Row] {
        shelves.flatMap { section in
            section.kind == .episode
                ? groups.flatMap(\.rows) + ungrouped.map { SeasonGroup.Row(entry: $0, pending: false) }
                : section.entries.map { SeasonGroup.Row(entry: $0, pending: false) }
        }
    }

    /// The rows under each season's heading.
    static func seasonKeys(_ groups: [SeasonGroup]) -> [String: [DownloadKey]] {
        Dictionary(groups.map { ($0.id, $0.rows.map(\.entry.key)) }, uniquingKeysWith: +)
    }

    /// The shelves, with «Сериалы» while only queued episodes are there yet.
    static func sections(_ center: DownloadCenter) -> [OfflineSection] {
        var list = center.sections
        if !center.queued.isEmpty, !list.contains(where: { $0.kind == .episode }) {
            let at = list.firstIndex { $0.kind != .movie } ?? list.endIndex
            list.insert(OfflineSection(title: L10n.tabSeries, kind: .episode, entries: []), at: at)
        }
        return list
    }

    /// What a tap on a song row does (a song has no page of its own).
    enum SongTap: Equatable {
        /// From the device (`openSaved`).
        case playSaved
        /// Not all on the device yet: from the server.
        case playOnline
        /// Stopped and offline: «Повторить», the row's first action.
        case retry
    }

    /// A finished song plays from the device; an unfinished one plays from
    /// the server while it is reachable. Offline, a stopped save is retried
    /// and a running one does nothing (its row shows the progress).
    static func songTap(_ state: SaveState, online: Bool) -> SongTap? {
        if state == .done { return .playSaved }
        if online { return .playOnline }
        switch state {
        case .interrupted, .failed: return .retry
        default: return nil
        }
    }

    /// The page of a saved item; nil for a song (a tap plays it, `songTap`).
    static func route(_ key: DownloadKey) -> Route? {
        switch key.kind {
        case .movie, .episode: .item(key.id)
        case .album: .album(key.id)
        case .track: nil
        case .book: .book(key.id)
        case .audiobook: .audiobook(key.id)
        case .comic: .comicSeries(key.id)
        }
    }
}

/// A heading and its rows.
struct DownloadSection: View {
    var section: OfflineSection
    var media: OfflineMedia?
    var open: (OfflineEntry) -> Void
    var perform: (OfflineEntry, SaveText.Action) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s2) {
            SectionHeader(section.title)
            // lazy: an album of a hundred songs does not build them all
            LazyVStack(spacing: 0) {
                ForEach(section.entries) { entry in
                    DownloadRow(entry: entry, state: DownloadCenter.state(of: entry), media: media,
                                onOpen: { open(entry) }, perform: { perform(entry, $0) })
                        .equatable()
                    if entry.id != section.entries.last?.id {
                        RowSeparator().padding(.leading, DownloadRow.artworkWidth + Tokens.Spacing.s3)
                    }
                }
            }
        }
    }
}

/// The heading of a season on «На этом устройстве»: the series, the season,
/// how far its saves got and «Отменить загрузку сезона»; its episodes are the
/// rows under it. A leaf composite.
struct SeasonHeader: View {
    var group: SeasonGroup
    var editing = false
    var cancel: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s1) {
            HStack(alignment: .center, spacing: Tokens.Spacing.s3) {
                VStack(alignment: .leading, spacing: Tokens.Spacing.s0_5) {
                    Text(group.seriesTitle)
                        .font(Tokens.Typography.subsection)
                        .foregroundStyle(Tokens.Colors.label)
                        .lineLimit(2)
                    Text(group.cancellable ? L10n.seasonLabel(group.season) + " · " + L10n.savedOf(group.done, group.rows.count)
                         : L10n.seasonLabel(group.season))
                        .font(Tokens.Typography.meta)
                        .foregroundStyle(Tokens.Colors.label2)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L10n.seasonGroupAria(series: group.seriesTitle, season: group.season, done: group.done,
                                                         total: group.rows.count))
                .accessibilityAddTraits(.isHeader)
                Spacer(minLength: Tokens.Spacing.s3)
                if group.cancellable && !editing {
                    Button(action: cancel) {
                        Image(systemName: "xmark").iconGlyph()
                    }
                    .iconButtonStyle(.compact)
                    .accessibilityLabel(L10n.cancelSeasonAria(series: group.seriesTitle, season: group.season))
                }
            }
            if group.done < group.rows.count {
                ProgressBar(value: group.fraction)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension View {
    /// A list row with the page's margins and no line of its own.
    fileprivate func plainRow(top: CGFloat = 0, bottom: CGFloat = 0) -> some View {
        listRowInsets(EdgeInsets(top: top, leading: Tokens.Spacing.gutter, bottom: bottom, trailing: Tokens.Spacing.gutter))
            .listRowSeparator(.hidden)
    }

    /// The same, never selected.
    fileprivate func plainLine(top: CGFloat = 0, bottom: CGFloat = 0) -> some View {
        plainRow(top: top, bottom: bottom).selectionDisabled()
    }
}

/// «Загружено», «Свободно» and the other profiles' share with «Удалить».
/// A leaf composite (snapshot `app-c-storage-summary`).
struct StorageSummary: View {
    var used: Int64
    var free: Int64?
    var others: Int64
    /// Adults only (`AppModel.canRemoveOtherProfiles`).
    var canRemoveOthers = true
    var removeOthers: () -> Void = {}

    static func othersLabel(_ bytes: Int64) -> String { L10n.otherProfiles(L10n.fileSize(bytes)) }

    var body: some View {
        VStack(spacing: 0) {
            line(L10n.savedSize, L10n.fileSize(used))
            if let free {
                divider
                line(L10n.freeSpace, L10n.fileSize(free))
            }
            if let free, free + used > 0 {
                ProgressBar(value: Double(used) / Double(free + used))
                    .padding(.horizontal, Tokens.Spacing.s4)
                    .padding(.bottom, Tokens.Spacing.s3)
                    .accessibilityHidden(true)
            }
            if others > 0 {
                divider
                HStack {
                    Text(Self.othersLabel(others))
                        .font(Tokens.Typography.body)
                        .foregroundStyle(Tokens.Colors.label)
                    Spacer(minLength: Tokens.Spacing.s3)
                    if canRemoveOthers {
                        TextButton(title: L10n.delete, font: Tokens.Typography.rowTitleStrong, color: Tokens.Colors.red,
                                   alignment: .trailing, action: removeOthers)
                    }
                }
                .frame(minHeight: Tokens.Control.minHit)
                .padding(.horizontal, Tokens.Spacing.s4)
            }
        }
        .surface()
    }

    private var divider: some View {
        RowSeparator().padding(.leading, Tokens.Spacing.s4)
    }

    private func line(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).font(Tokens.Typography.body).foregroundStyle(Tokens.Colors.label)
            Spacer(minLength: Tokens.Spacing.s3)
            Text(value).font(Tokens.Typography.body.monospacedDigit()).foregroundStyle(Tokens.Colors.label2)
        }
        .padding(.horizontal, Tokens.Spacing.s4)
        .frame(minHeight: Tokens.Control.minHit)
        .accessibilityElement(children: .combine)
    }
}

/// The empty state of both screens.
struct EmptyDownloads: View {
    var title: String
    var hint: String?
    var systemImage: String

    var body: some View {
        EmptyStateView(systemImage: systemImage, title: title, message: hint, fill: false)
            .frame(maxWidth: .infinity)
            .padding(.vertical, Tokens.Spacing.s12)
    }
}
