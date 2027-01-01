import SwiftUI
import VaultCore

/// What the series page's ↓ in the bar opens (a popover on an iPad, a sheet
/// on an iPhone), as Safari's and the TV app's download lists: the title's
/// saves under way (being prepared, downloading, in the queue), each with its
/// progress and its own ⓧ; the season's download when nothing of it runs;
/// «Озвучки · Как в настройках · 2 из 6 ›» (a page of the series' own choice of
/// voice-overs; only when an episode has more than one track);
/// «Следующие серии автоматически» (the setting lives here, not on the page);
/// «Отменить все загрузки» last. A leaf: it reads the progress in its own
/// body, so a tick of a download does not rebuild the page.
/// The button used to offer only «Отменить загрузку сезона».
struct TitleDownloadsPanel: View {
    var season: Season
    var progress: SeasonProgress
    /// The title's saves under way, in the season's order (read in this body: the progress ticks here only).
    var rows: () -> [SeasonGroup.Row]
    var media: OfflineMedia?
    /// Saving needs the server (cancelling and removing do not).
    var disabled = false
    /// «Следующие серии автоматически»: nil hides it (a season page).
    var smart: Bool?
    var download: () -> Void = {}
    var remove: () -> Void = {}
    var cancel: (SeasonGroup.Row) -> Void = { _ in }
    var cancelAll: () -> Void = {}
    var setSmart: (Bool) -> Void = { _ in }
    /// The series' voice-overs (nil: none to choose, a season page).
    var audio: TitleAudioModel?

    @State private var page: Page
    /// The rows' own height.
    @State private var height: CGFloat = 0
    enum Page { case main, audio }

    init(season: Season, progress: SeasonProgress, rows: @escaping () -> [SeasonGroup.Row], media: OfflineMedia? = nil,
         disabled: Bool = false, smart: Bool? = nil, download: @escaping () -> Void = {}, remove: @escaping () -> Void = {},
         cancel: @escaping (SeasonGroup.Row) -> Void = { _ in }, cancelAll: @escaping () -> Void = {},
         setSmart: @escaping (Bool) -> Void = { _ in }, audio: TitleAudioModel? = nil, page: Page = .main) {
        self.season = season
        self.progress = progress
        self.rows = rows
        self.media = media
        self.disabled = disabled
        self.smart = smart
        self.download = download
        self.remove = remove
        self.cancel = cancel
        self.cancelAll = cancelAll
        self.setSmart = setSmart
        self.audio = audio
        _page = State(initialValue: page)
    }

    /// The season's own row when none of it is under way: «Скачать сезон N» or «Удалить сезон с устройства».
    enum SeasonAction: Equatable { case download, remove }

    static func seasonAction(_ progress: SeasonProgress) -> SeasonAction? {
        switch progress.state {
        case .none, .partial: .download
        case .done: .remove
        case .active: nil
        }
    }

    var body: some View {
        let list = rows()
        ViewThatFits(in: .vertical) {
            measured(list)
            ScrollView { measured(list) }.scrollIndicators(.hidden)
        }
        .frame(idealWidth: Tokens.Control.downloadsPanelWidth)
        .frame(maxHeight: .infinity, alignment: .top)
        // a sheet (iPhone) is as tall as the rows
        .contentFittedSheet(height: height)
        .task(id: season.id) {
            if let first = season.episodes.min(by: { $0.episodeNo < $1.episodeNo }) { await audio?.load(episodeId: first.id) }
        }
    }

    private func measured(_ list: [SeasonGroup.Row]) -> some View {
        paged(list).onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
    }

    @ViewBuilder private func paged(_ list: [SeasonGroup.Row]) -> some View {
        if page == .audio, let audio {
            TitleAudioPage(model: audio) { page = .main }
        } else {
            content(list)
        }
    }

    private func content(_ rows: [SeasonGroup.Row]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L10n.downloadsTitle)
                .font(Tokens.Typography.subsection)
                .foregroundStyle(Tokens.Colors.label)
                .padding(.horizontal, Tokens.Spacing.s4)
                .padding(.top, Tokens.Spacing.s4)
                .padding(.bottom, Tokens.Spacing.s2)
                .accessibilityAddTraits(.isHeader)
            ForEach(rows) { row in
                ActiveDownloadRow(row: row, media: media) { cancel(row) }
                RowSeparator().padding(.leading, Tokens.Spacing.s4 + ActiveDownloadRow.artworkWidth + Tokens.Spacing.s3)
            }
            switch Self.seasonAction(progress) {
            case .download:
                MenuRow(title: L10n.downloadSeason(season.number), systemImage: "arrow.down.circle",
                        detail: progress.done > 0 ? L10n.savedOf(progress.done, progress.total) : nil, action: download)
                    .disabled(disabled)
                RowSeparator()
            case .remove:
                MenuRow(title: L10n.removeSeasonFromDevice, systemImage: "trash", destructive: true, action: remove)
                RowSeparator()
            case nil:
                EmptyView()
            }
            if let audio, audio.shown, let state = audio.state {
                MenuRow(title: L10n.audioTracks, systemImage: "waveform", detail: audio.subtitle, value: state.count, chevron: true) {
                    page = .audio
                }
                .accessibilityIdentifier("title-audio")
                RowSeparator()
            }
            if let smart {
                SmartDownloadsRow(on: smart, disabled: disabled, systemImage: "forward.end", set: setSmart)
                    .padding(.horizontal, Tokens.Spacing.s4)
                    .padding(.vertical, Tokens.Spacing.s2)
                if !rows.isEmpty { RowSeparator() }
            }
            if !rows.isEmpty {
                MenuRow(title: L10n.cancelAllDownloads, systemImage: "xmark", destructive: true, action: cancelAll)
            }
        }
        .padding(.bottom, Tokens.Spacing.s2)
    }
}
