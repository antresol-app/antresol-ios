import SwiftUI
import VaultCore

/// The words of the voice-overs a download carries.
enum DownloadAudioText {
    static func mode(_ m: DownloadAudioMode) -> String {
        switch m {
        case .usual: L10n.audioModeUsual
        case .all: L10n.audioModeAll
        case .ask: L10n.audioModeAsk
        }
    }

    /// A track's name: its title, else its language, else «Дорожка N».
    static func title(_ o: CopyAudioOption, position i: Int) -> String {
        let t = o.title.trimmingCharacters(in: .whitespaces)
        if !t.isEmpty { return t }
        let lang = TrackLabels.languageName(o.lang)
        return lang.isEmpty ? L10n.trackN(i + 1) : lang
    }

    /// «5.1», «2.0» (the checklist counts channels as a mixer does).
    static func channels(_ n: Int) -> String {
        switch n {
        case 0: ""
        case 1: L10n.mono
        case 2: "2.0"
        default: TrackLabels.channelLabel(n)
        }
    }

    /// A track's estimated size in whole megabytes («49 МБ»: an estimate has no decimals); a gigabyte and up as usual.
    static func size(_ bytes: Int64) -> String {
        bytes >= 1_000_000_000 || bytes < 1_000_000 ? L10n.fileSize(bytes) : L10n.fileSize(bytes / 1_000_000 * 1_000_000).replacingOccurrences(of: ",0 ", with: " ")
            .replacingOccurrences(of: ".0 ", with: " ")
    }

    /// «Русский · 5.1 · обычная · 49 МБ».
    static func detail(_ o: CopyAudioOption) -> String {
        var parts = [TrackLabels.languageName(o.lang), channels(o.channels)]
        if o.preferred { parts.append(L10n.audioUsual) }
        if o.original { parts.append(L10n.audioOriginal) }
        if o.bytes > 0 { parts.append(size(o.bytes)) }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// A checklist of the voice-overs a copy may carry: what is ticked goes into
/// the download. At least one stays ticked.
struct AudioChecklistState: Equatable {
    var options: [CopyAudioOption]
    var selected: Set<String>

    init(options: [CopyAudioOption], picks: [AudioPick]?, mode: DownloadAudioMode) {
        self.options = options
        selected = Set(DownloadAudio.tracks(for: picks, mode: mode, in: options).map(\.id))
    }

    var count: String { L10n.countOf(selected.count, options.count) }

    /// The tracks ticked, in the order the copy carries them.
    var chosen: [CopyAudioOption] { DownloadAudio.ordered(selected, in: options) }
    var picks: [AudioPick] { chosen.map(\.pick) }

    mutating func toggle(_ o: CopyAudioOption) {
        if selected.contains(o.id) {
            guard selected.count > 1 else { return }
            selected.remove(o.id)
        } else {
            selected.insert(o.id)
        }
    }
}

/// The rows of `AudioChecklistState` (title, «Русский · 5.1 · обычная · 49 МБ», a trailing ✓), each
/// under a separator but the first. `inset`: the rows sit in an inset list's cells (the ask sheet).
struct AudioChecklist: View {
    var state: AudioChecklistState
    var toggle: (CopyAudioOption) -> Void

    var body: some View {
        ForEach(Array(state.options.enumerated()), id: \.element.id) { i, o in
            VStack(spacing: 0) {
                if i > 0 { RowSeparator().padding(.leading, Tokens.Spacing.s4) }
                row(o, position: i)
            }
        }
    }

    func row(_ o: CopyAudioOption, position i: Int) -> some View {
        MenuRow(title: DownloadAudioText.title(o, position: i), detail: DownloadAudioText.detail(o),
                checked: state.selected.contains(o.id), tickSpace: true, wraps: true) { toggle(o) }
            .accessibilityIdentifier("audio-track-\(i)")
    }
}

/// A series' own choice of voice-overs, behind the ↓ list's «Озвучки» row: the tracks of an episode
/// of the season (indexes differ per file; each episode's download finds the same voices by
/// language and name), ticked as the title's choice says, else as Settings' rule does. A change of
/// a tick becomes the series' choice («Для этого сериала»).
@MainActor @Observable
final class TitleAudioModel {
    private(set) var state: AudioChecklistState?
    private(set) var own: Bool
    private let mode: () -> DownloadAudioMode
    private let load: (Int64) async -> CopyOptions?
    private let save: ([AudioPick]?) -> Void
    private var picks: [AudioPick]?
    private var loadedFor: Int64?

    init(picks: [AudioPick]?, mode: @escaping () -> DownloadAudioMode, load: @escaping (Int64) async -> CopyOptions?,
         save: @escaping ([AudioPick]?) -> Void) {
        self.picks = picks
        own = picks != nil
        self.mode = mode
        self.load = load
        self.save = save
    }

    /// A ready state (the catalogue, tests).
    init(state: AudioChecklistState, own: Bool) {
        self.state = state
        self.own = own
        mode = { .usual }
        load = { _ in nil }
        save = { _ in }
    }

    /// The row shows when the episode has more than one track (an older server: never).
    var shown: Bool { (state?.options.count ?? 0) > 1 }
    var subtitle: String { own ? L10n.audioForSeries : L10n.audioAsSettings }

    /// The tracks of `episodeId`'s file (once per episode).
    func load(episodeId: Int64) async {
        guard loadedFor != episodeId else { return }
        loadedFor = episodeId
        guard let options = await load(episodeId) else { return }
        state = AudioChecklistState(options: options.audio, picks: picks, mode: mode())
    }

    func toggle(_ o: CopyAudioOption) {
        guard var s = state else { return }
        s.toggle(o)
        guard s != state else { return }
        state = s
        picks = s.picks
        own = true
        save(picks)
    }

    /// «Вернуть как в настройках».
    func reset() {
        picks = nil
        own = false
        save(nil)
        if let s = state { state = AudioChecklistState(options: s.options, picks: nil, mode: mode()) }
    }
}

/// The ↓ list's page of voice-overs: «‹ Озвучки», then the checklist.
struct TitleAudioPage: View {
    var model: TitleAudioModel
    var back: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: back) {
                HStack(spacing: Tokens.Spacing.s2) {
                    Image(systemName: "chevron.left").font(Tokens.Typography.subsection)
                    Text(L10n.audioTracks).font(Tokens.Typography.subsection)
                }
                .foregroundStyle(Tokens.Colors.label)
                .frame(minHeight: Tokens.Control.minHit)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointerHover(.highlight)
            .accessibilityLabel(L10n.back)
            .accessibilityValue(L10n.audioTracks)
            .padding(.horizontal, Tokens.Spacing.s4)
            .padding(.top, Tokens.Spacing.s2)
            .accessibilityIdentifier("audio-back")
            if let state = model.state {
                AudioChecklist(state: state) { model.toggle($0) }
                if model.own {
                    RowSeparator()
                    MenuRow(title: L10n.audioBackToSettings, systemImage: "arrow.uturn.backward") { model.reset() }
                }
            }
        }
        .padding(.bottom, Tokens.Spacing.s2)
    }
}

/// Settings → «Загрузки» → «Озвучки»: the three rules, the one in use ticked, and what a track costs.
struct DownloadAudioModePage: View {
    @Binding var mode: DownloadAudioMode

    var body: some View {
        Form {
            Section {
                ForEach(DownloadAudioMode.allCases, id: \.self) { m in
                    Button { mode = m } label: {
                        HStack {
                            Text(DownloadAudioText.mode(m)).foregroundStyle(Tokens.Colors.label)
                            Spacer()
                            if m == mode {
                                Image(systemName: "checkmark")
                                    .font(Tokens.Typography.body.weight(.semibold))
                                    .foregroundStyle(Tokens.Colors.accent)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .accessibilityAddTraits(m == mode ? .isSelected : [])
                    .accessibilityIdentifier("audio-mode-\(m.rawValue)")
                }
            }
        }
        .navigationTitle(L10n.audioTracks)
        .inlineTitle()
    }
}

/// «Спрашивать каждый раз»: before a download, its quality and its voice-overs on one sheet, and
/// «Скачать · 4,5 ГБ». The tracks are an item's (a season: its first episode's; the others find the
/// same voices by language and name). A server without the list of tracks, or a file with one,
/// gets the plain quality sheet.
struct DownloadAskSheet: View {
    var title: String
    var dataSaver = false
    /// The tracks of the item at a quality (nil: no list).
    var load: (String) async -> CopyOptions?
    /// The ticks the sheet starts from: the series' own choice (nil: Settings' rule).
    var picks: () async -> [AudioPick]? = { nil }
    /// A season: how many episodes the size counts.
    var episodes = 1
    var onSave: (String, [AudioPick]?) -> Void
    var onCancel: () -> Void

    @State private var quality: String
    @State private var options: CopyOptions?
    @State private var state: AudioChecklistState?
    @State private var loaded = false

    init(title: String, dataSaver: Bool = false, episodes: Int = 1, load: @escaping (String) async -> CopyOptions?,
         picks: @escaping () async -> [AudioPick]? = { nil },
         onSave: @escaping (String, [AudioPick]?) -> Void, onCancel: @escaping () -> Void, preset: CopyOptions? = nil) {
        self.title = title
        self.dataSaver = dataSaver
        self.episodes = episodes
        self.load = load
        self.picks = picks
        self.onSave = onSave
        self.onCancel = onCancel
        _quality = State(initialValue: VideoQualityText.preselected(dataSaver: dataSaver) ?? "auto")
        _options = State(initialValue: preset)
        _state = State(initialValue: preset.map { AudioChecklistState(options: $0.audio, picks: nil, mode: .usual) })
        _loaded = State(initialValue: preset != nil)
    }

    var body: some View {
        Group {
            if loaded, (state?.options.count ?? 0) < 2 {
                // nothing to choose: the sheet every download had
                VideoQualitySheet(title: title, dataSaver: dataSaver, onSave: { onSave($0, nil) }, onCancel: onCancel)
            } else {
                SheetChrome(title: L10n.download, subtitle: title, onCancel: onCancel) {
                    content
                }
                .presentationDetents([.large])
            }
        }
        .task(id: quality) { await reload() }
    }

    private var bytes: Int64 {
        guard let options, let state else { return 0 }
        return options.bytes(with: state.chosen) * Int64(max(episodes, 1))
    }

    private var content: some View {
        List {
            Section {
                Picker(L10n.quality, selection: $quality) {
                    ForEach(VideoQualityText.choices) { Text($0.title).tag($0.id) }
                }
                .pickerStyle(.menu)
                .tint(Tokens.Colors.label2)
                .accessibilityIdentifier("ask-quality")
            }
            if let state {
                Section {
                    ForEach(Array(state.options.enumerated()), id: \.element.id) { i, o in
                        AudioChecklist(state: state) { self.state?.toggle($0) }
                            .row(o, position: i)
                            .listRowInsets(EdgeInsets())
                    }
                } header: {
                    Text(L10n.audioTracksCount(state.selected.count, state.options.count))
                } footer: {
                    Text(L10n.audioAskFooter)
                }
            } else {
                Section { LoadingView() }
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        #endif
        .safeAreaInset(edge: .bottom) {
            ActionButton(L10n.downloadSize(bytes), systemImage: "arrow.down", role: .accent, size: .regular, fill: true) {
                onSave(quality, state?.picks)
            }
            .disabled(state == nil)
            .padding(.horizontal, Tokens.Spacing.s4)
            .padding(.bottom, Tokens.Spacing.s2)
            .accessibilityIdentifier("ask-download")
        }
    }

    private func reload() async {
        let fresh = await load(quality)
        options = fresh
        if let fresh {
            // the ticks stay across a change of quality (the same file's tracks); first: the series' own choice
            let kept: [AudioPick]?
            if let state { kept = state.picks } else { kept = await picks() }
            state = AudioChecklistState(options: fresh.audio, picks: kept, mode: .usual)
        } else {
            state = nil
        }
        loaded = true
    }
}
