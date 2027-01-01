import SwiftUI
import VaultCore

// The rows of what is saved or being saved on this device, and their covers.

/// One saved item: the cover, the title, «Загружено · 1,2 ГБ» or how far
/// the save got; «Удалить с устройства» in its long-press menu (the save
/// menu's button while it runs). «Загрузки» adds the swipe and the selection.
/// A leaf composite (snapshot `app-c-download-row`).
struct DownloadRow: View, Equatable {
    var entry: OfflineEntry
    var state: SaveState
    var media: OfflineMedia?
    /// Queued in the season queue, not handed to the engine yet: «В очереди».
    var pending = false
    /// A saved episode of a smart series: «Оставить» (nil: not offered).
    var keep: Bool?
    /// «Изменить»: a tap selects the row, which does nothing of its own.
    var editing = false
    var onOpen: () -> Void = {}
    var perform: (SaveText.Action) -> Void = { _ in }
    static var artworkWidth: CGFloat { Tokens.Control.downloadArt }

    /// What the row shows. The closures are not compared: they act on `entry`.
    static func == (a: DownloadRow, b: DownloadRow) -> Bool {
        a.entry == b.entry && a.state == b.state && a.pending == b.pending && a.keep == b.keep
            && a.editing == b.editing
            && a.media?.library === b.media?.library
    }

    /// The size when saved, else the save's state (a video adds the copy's quality).
    static func detail(_ entry: OfflineEntry, state: SaveState, pending: Bool = false) -> String {
        if pending { return L10n.queuedForDownload }
        guard state == .done else { return SaveText.statusLine(state, applied: entry.appliedQuality) }
        return entry.bytes > 0 ? L10n.fileSize(entry.bytes) : L10n.savedSize
    }

    var body: some View {
        HStack(spacing: Tokens.Spacing.s3) {
            Button(action: onOpen) {
                HStack(spacing: Tokens.Spacing.s3) {
                    EntryArtwork(entry: entry, media: media)
                        .frame(width: Self.artworkWidth)
                    VStack(alignment: .leading, spacing: Tokens.Spacing.s0_5) {
                        Text(entry.title)
                            .font(Tokens.Typography.rowTitleStrong)
                            .foregroundStyle(Tokens.Colors.label)
                            .lineLimit(2)
                        if !entry.subtitle.isEmpty {
                            Text(entry.subtitle)
                                .font(Tokens.Typography.rowSubtitle)
                                .foregroundStyle(Tokens.Colors.label2)
                                .lineLimit(1)
                        }
                        HStack(spacing: Tokens.Spacing.s1) {
                            if state == .done {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(Tokens.Colors.green)
                            }
                            if keep == true {
                                Image(systemName: "pin.fill")
                                    .foregroundStyle(Tokens.Colors.label2)
                                    .accessibilityLabel(L10n.keptOnDevice)
                            }
                            Text(Self.detail(entry, state: state, pending: pending))
                                .foregroundStyle(failed ? Tokens.Colors.orange : Tokens.Colors.label2)
                        }
                        .font(Tokens.Typography.caption)
                        if !pending, let f = SaveText.fraction(state) {
                            ProgressBar(value: f)
                                .frame(maxWidth: Tokens.Control.progressWidth)
                                .padding(.top, Tokens.Spacing.s0_5)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .allowsHitTesting(!editing)
            // a saved row has no trash can of its own (HIG: a list deletes
            // through its menu); only a save in progress keeps its button
            if state != .done && !editing {
                SaveButton(state: pending ? .preparing(0) : state, style: .icon, size: .compact, kind: entry.key.kind,
                           applied: entry.appliedQuality, perform: perform)
            }
        }
        .padding(.vertical, Tokens.Spacing.s2)
        .contextMenu {
            if state == .done && !editing {
                if let keep {
                    let action: SaveText.Action = keep ? .unkeep : .keep
                    Button(action.title, systemImage: action.systemImage) { perform(action) }
                }
                Button(L10n.removeFromDevice, systemImage: "trash", role: .destructive) { perform(.remove) }
            }
        }
        .accessibilityActions {
            if state == .done {
                if let keep {
                    let action: SaveText.Action = keep ? .unkeep : .keep
                    Button(action.title) { perform(action) }
                }
                Button(L10n.removeFromDeviceAria(entry.title)) { perform(.remove) }
            }
        }
    }

    private var failed: Bool {
        if case .failed = state { return true }
        return state == .interrupted
    }
}

/// A saved item's cover: the saved file as soon as it is on the device (the
/// cover is the first file a save fetches), else the server's art (the
/// server session's URLCache keeps it), else a glyph of the kind.
struct EntryArtwork: View {
    var entry: OfflineEntry
    var media: OfflineMedia?
    /// The saved cover's file, once found.
    @State private var local: URL?

    private var square: Bool { [.album, .track, .audiobook].contains(entry.key.kind) }

    /// Where the art comes from.
    enum Source: Equatable {
        case file(URL)
        case server(String)
        case glyph
    }

    /// The saved file first; while there is none (queued, being prepared or
    /// downloading), the server's poster: never the grey glyph while the
    /// server has art for it.
    static func source(local: URL?, poster: String?) -> Source {
        if let local { return .file(local) }
        if let poster, !poster.isEmpty { return .server(poster) }
        return .glyph
    }

    /// The cover asset is on the device: the row looks for its file again.
    private var coverSaved: Bool {
        entry.assets.contains { $0.asset.localBase == "cover" && $0.finished }
    }

    private struct Lookup: Hashable {
        var key: DownloadKey
        var saved: Bool
    }

    var body: some View {
        Color.clear
            .aspectRatio(square ? 1 : 2.0 / 3.0, contentMode: .fit)
            .overlay {
                switch Self.source(local: local, poster: entry.poster) {
                case .file(let url): RemoteImage(file: url) { serverArt }
                case .server(let ref): RemoteImage(ref: ref) { fallback }
                case .glyph: fallback
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.cardSmall, style: .continuous))
            .task(id: Lookup(key: entry.key, saved: coverSaved)) {
                guard let media, coverSaved else {
                    local = nil
                    return
                }
                local = await media.savedCover(entry.key)
            }
            .accessibilityHidden(true)
    }

    /// Under a saved file that does not decode: the server's art.
    @ViewBuilder private var serverArt: some View {
        if let poster = entry.poster, !poster.isEmpty {
            RemoteImage(ref: poster) { fallback }
        } else {
            fallback
        }
    }

    private var fallback: some View {
        ZStack {
            Tokens.Colors.fill3
            Image(systemName: Self.icon(entry.key.kind))
                .font(Tokens.Typography.symbol)
                .foregroundStyle(Tokens.Colors.label3)
        }
    }

    static func icon(_ kind: DownloadKey.Kind) -> String {
        switch kind {
        case .movie: "film"
        case .episode: "tv"
        case .album, .track: "music.note"
        case .book, .comic: "book"
        case .audiobook: "headphones"
        }
    }
}

/// A save under way in `TitleDownloadsPanel`: the art, the title, the state
/// («Подготовка копии · 45 %», «Сохраняется… 62 %», «В очереди»), its bar and
/// an ⓧ that cancels it (Safari's download list). A leaf composite.
struct ActiveDownloadRow: View {
    var row: SeasonGroup.Row
    var media: OfflineMedia?
    var cancel: () -> Void = {}
    static var artworkWidth: CGFloat { Tokens.Control.activeDownloadArt }

    private var state: SaveState { row.pending ? .preparing(0) : DownloadCenter.state(of: row.entry) }

    var body: some View {
        HStack(spacing: Tokens.Spacing.s3) {
            EntryArtwork(entry: row.entry, media: media)
                .frame(width: Self.artworkWidth)
            VStack(alignment: .leading, spacing: Tokens.Spacing.s0_5) {
                Text(row.entry.title)
                    .font(Tokens.Typography.rowTitle)
                    .foregroundStyle(Tokens.Colors.label)
                    .lineLimit(1)
                Text(DownloadRow.detail(row.entry, state: state, pending: row.pending))
                    .font(Tokens.Typography.caption.monospacedDigit())
                    .foregroundStyle(failed ? Tokens.Colors.orange : Tokens.Colors.label2)
                    .lineLimit(1)
                if !row.pending, let f = SaveText.fraction(state) {
                    ProgressBar(value: f)
                        .padding(.top, Tokens.Spacing.s0_5)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            GlyphButton(systemImage: "xmark.circle.fill", label: L10n.cancelSavingAria(row.entry.title),
                        font: Tokens.Typography.rowSymbol, color: Tokens.Colors.label2, action: cancel)
                .symbolRenderingMode(.hierarchical)
                .pointerHover(.highlight)
        }
        .padding(.leading, Tokens.Spacing.s4)
        .padding(.trailing, Tokens.Spacing.s1)
        .padding(.vertical, Tokens.Spacing.s2)
    }

    private var failed: Bool {
        if case .failed = state { return true }
        return state == .interrupted
    }
}

/// The thin row over the saved items while offline: «Нет связи с сервером»
/// and «Повторить» on one line (a status, not a card). A leaf composite.
struct OfflineStatusRow: View {
    var message: String
    var systemImage: String
    var busy: Bool
    var retry: () -> Void

    var body: some View {
        HStack(spacing: Tokens.Spacing.s2) {
            Image(systemName: systemImage)
                .foregroundStyle(Tokens.Colors.label2)
                .accessibilityHidden(true)
            Text(message)
                .foregroundStyle(Tokens.Colors.label2)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Tokens.Spacing.s2)
            if busy {
                ProgressView().controlSize(.small)
            } else {
                TextButton(title: L10n.retry, font: Tokens.Typography.meta.weight(.semibold), color: Tokens.Colors.accent,
                           action: retry)
            }
        }
        .font(Tokens.Typography.meta)
        .padding(.horizontal, Tokens.Spacing.s3)
        .background(Tokens.Colors.fill4, in: RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}

/// «Следующие серии автоматически»: a setting of the title's downloads, in
/// the ↓ popover of the bar (`TitleDownloadsPanel`), not on the page.
struct SmartDownloadsRow: View {
    var on: Bool
    var disabled = false
    /// Among rows that have icons (`MenuRow`): its words start where theirs do.
    var systemImage: String?
    var set: (Bool) -> Void

    var body: some View {
        Toggle(isOn: Binding(get: { on }, set: { set($0) })) {
            HStack(spacing: Tokens.Spacing.s3) {
                if let systemImage {
                    Image(systemName: systemImage).frame(width: Tokens.Spacing.s6)
                }
                Text(L10n.smartDownloads)
            }
            .font(Tokens.Typography.body)
            .foregroundStyle(Tokens.Colors.label)
        }
        .toggleStyle(.switch)
        .tint(Tokens.Colors.accent)
        .disabled(disabled && !on)
        .frame(maxWidth: .infinity, minHeight: Tokens.Control.minHit, alignment: .leading)
    }
}
