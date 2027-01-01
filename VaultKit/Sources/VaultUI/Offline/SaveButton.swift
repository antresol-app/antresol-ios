import SwiftUI
import VaultCore

/// The words of «На это устройство» (web OfflineMenu.tsx, plus the app's
/// device-copy and interrupted states).
enum SaveText {
    /// What the menu offers in a state.
    enum Action: Equatable {
        /// `keep` / `unkeep`: «Оставить» / «Не оставлять» on a saved episode
        /// of a series with «Следующие серии автоматически».
        case save, cancel, remove, retry, keep, unkeep

        var title: String {
            switch self {
            case .save: L10n.saveToDevice
            case .cancel: L10n.cancelSaving
            case .remove: L10n.removeFromDevice
            case .retry: L10n.retry
            case .keep: L10n.keepOnDevice
            case .unkeep: L10n.dontKeepOnDevice
            }
        }

        var systemImage: String {
            switch self {
            case .save: "arrow.down.circle"
            case .cancel: "xmark"
            case .remove: "trash"
            case .retry: "arrow.clockwise"
            case .keep: "pin"
            case .unkeep: "pin.slash"
            }
        }
    }

    /// The menu's VoiceOver label.
    static var menuLabel: String { L10n.saveToDevice }

    /// Floor, like the web's `percent`.
    static func percent(_ fraction: Double) -> Int {
        Int((min(max(fraction, 0), 1) * 100).rounded(.down))
    }

    static func status(_ state: SaveState) -> String {
        switch state {
        case .none: L10n.saveToDevice
        case .preparing(let f): L10n.preparingCopy(percent(f))
        case .downloading(let f): L10n.saving(percent(f))
        case .done: L10n.savedOnDevice
        case .interrupted: L10n.downloadInterrupted
        case .failed(let f): Self.failure(f)
        }
    }

    /// The status with the quality the server makes the copy at, once it said
    /// (`CopyStatus.quality`): «Сохраняется… 10 % · Авто · 720p».
    /// While the copy is prepared the line stays short («Подготовка копии · 10 %», owner 14.12):
    /// the quality joins it once the file comes.
    static func statusLine(_ state: SaveState, applied: QualityInfo?) -> String {
        let text = status(state)
        guard let applied, state != .none, state.withoutProgress != .preparing(0) else { return text }
        return text + " · " + VideoQualityText.applied(applied)
    }

    /// The state in words with no percentage («Сохраняется…»), for a menu that
    /// must not change with every second of a download.
    static func phase(_ state: SaveState) -> String {
        switch state {
        case .preparing: L10n.preparingPrefix
        case .downloading: L10n.savingPrefix.trimmingCharacters(in: .whitespaces)
        default: status(state)
        }
    }

    /// `statusLine` without the percentage.
    static func phaseLine(_ state: SaveState, applied: QualityInfo?) -> String {
        let text = phase(state)
        guard let applied, state != .none, state.withoutProgress != .preparing(0) else { return text }
        return text + " · " + VideoQualityText.applied(applied)
    }

    /// What one tap does without a menu: nothing saved yet → save (a video
    /// then asks for the quality). Every other state opens the menu
    /// (cancel, remove, retry).
    static func directAction(_ state: SaveState) -> Action? {
        state == .none ? .save : nil
    }

    static func actions(_ state: SaveState) -> [Action] {
        switch state {
        case .none: [.save]
        case .preparing, .downloading: [.cancel]
        case .done: [.remove]
        case .interrupted, .failed: [.retry, .cancel]
        }
    }

    /// The actions with «Оставить» / «Не оставлять» first when `keep` is
    /// offered (a saved episode of a smart series: `keep` says whether it is kept).
    static func actions(_ state: SaveState, keep: Bool?) -> [Action] {
        guard let keep, state == .done else { return actions(state) }
        return [keep ? .unkeep : .keep] + actions(state)
    }

    static func failure(_ failure: DownloadFailure) -> String {
        switch failure {
        case .noSpace: L10n.noSpaceOnDevice
        case .serverNoSpace: L10n.serverNoSpace
        case .tooMany: L10n.tooManyCopies
        case .http, .other: L10n.saveFailed
        }
    }

    /// «Слушать без связи с сервером» / «Читать без связи с сервером»; nil for a video.
    static func detail(_ kind: DownloadKey.Kind) -> String? {
        switch kind {
        case .album, .track, .audiobook: L10n.listenOffline
        case .book, .comic: L10n.readOffline
        case .movie, .episode: nil
        }
    }

    static func systemImage(_ state: SaveState) -> String {
        switch state {
        case .none: "arrow.down.circle"
        case .preparing, .downloading: "arrow.down"
        case .done: "checkmark.circle.fill"
        case .interrupted: "pause.circle"
        case .failed: "exclamationmark.triangle"
        }
    }

    static func fraction(_ state: SaveState) -> Double? {
        switch state {
        case .preparing(let f), .downloading(let f): f
        default: nil
        }
    }
}

/// «На это устройство» on an item, album or book page. A leaf composite
/// (snapshot `app-c-save-button-states`): it shows the state and opens a
/// small glass menu with what can be done («Сохранить офлайн», «Отменить
/// сохранение», «Удалить с устройства», «Повторить»).
struct SaveButton: View {
    enum Style {
        /// The round glass button next to «Слушать» / «Читать».
        case icon
        /// A capsule with the status text (the snapshot and narrow rows).
        case row
        /// A compact glass circle on an episode tile.
        case mini
        /// An icon in the navigation bar (the system draws the glass).
        case toolbar
    }

    var state: SaveState
    var style: Style = .icon
    /// The circle's size (`.icon`): the height of the buttons beside it.
    var size: ControlSize = .regular
    var kind: DownloadKey.Kind = .album
    /// The idle state as a plain arrow.
    var plainArrow = false
    var disabled = false
    /// Video: the quality the server applies (shown in the menu's status line).
    var applied: QualityInfo?
    /// A saved episode of a smart series: whether it is kept («Оставить»); nil hides it.
    var keep: Bool?
    var perform: (SaveText.Action) -> Void = { _ in }

    @State private var menuOpen = false

    var body: some View {
        styled
            .disabled(disabled)
            .accessibilityLabel(SaveText.menuLabel)
            .accessibilityValue(state == .none ? "" : SaveText.status(state))
            .popover(isPresented: $menuOpen) {
                SaveMenu(state: state, kind: kind, applied: applied, keep: keep) { action in
                    menuOpen = false
                    perform(action)
                }
                .presentationCompactAdaptation(.popover)
            }
    }

    private func tap() {
        if let action = SaveText.directAction(state) {
            perform(action)
        } else {
            menuOpen = true
        }
    }

    private var statusText: String { state == .none ? L10n.saveToDevice : SaveText.status(state) }

    @ViewBuilder private var styled: some View {
        switch style {
        case .icon:
            Button(action: tap) {
                if plainArrow && state == .none {
                    // a round button holds a plain arrow (Apple Podcasts), not an arrow in a circle
                    Image(systemName: "arrow.down").font(Tokens.Typography.pageSubtitle.weight(.semibold)).iconGlyph()
                } else {
                    SaveIcon(state: state)
                }
            }
            .iconButtonStyle(size)
        case .mini:
            Button(action: tap) { SaveIcon(state: state).scaleEffect(Tokens.Control.miniGlyphScale) }
                .iconButtonStyle(.compact)
        case .toolbar:
            Button(action: tap) { SaveIcon(state: state) }
                .barItem()
        case .row:
            Button(action: tap) {
                Label { Text(statusText) } icon: { SaveIcon(state: state) }
            }
            .actionButtonStyle(size: .compact)
        }
    }
}

/// «На это устройство» of a page, wired to the app: the round glass button.
/// Saving needs the server; a saved copy can still be removed offline.
struct ItemSaveButton: View {
    @Bindable var model: AppModel
    var request: DownloadRequest
    var style: SaveButton.Style = .icon
    var size: ControlSize = .regular
    var plainArrow = false

    var body: some View {
        let state = model.downloadCenter.state(for: request.key)
        SaveButton(state: state, style: style, size: size, kind: request.key.kind, plainArrow: plainArrow, disabled: model.serverUnavailable && state == .none) {
            model.saveAction($0, request: request)
        }
    }
}

extension View {
    /// «На это устройство» of a music page in the navigation bar.
    func saveToolbarItem(model: AppModel, request: DownloadRequest?) -> some View {
        toolbar {
            if let request {
                ToolbarItem(placement: .primaryAction) { ItemSaveButton(model: model, request: request, style: .toolbar) }
            }
        }
    }
}

/// The state's icon; a ring shows how far a save got.
struct SaveIcon: View {
    var state: SaveState
    /// The item page's tile (the size of the other tiles' icons).
    var large = false

    var body: some View {
        ZStack {
            if let f = SaveText.fraction(state) {
                Circle().stroke(Tokens.Colors.fill2, lineWidth: Tokens.Stroke.ring)
                Circle()
                    .trim(from: 0, to: max(0.02, f))
                    .stroke(Tokens.Colors.accent, style: StrokeStyle(lineWidth: Tokens.Stroke.ring, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: SaveText.systemImage(state))
                    .font(Tokens.Typography.badge)
            } else {
                Image(systemName: SaveText.systemImage(state))
                    .font(large ? Tokens.Typography.pageSubtitle.weight(.medium) : Tokens.Typography.icon)
                    .foregroundStyle(color)
            }
        }
        .frame(width: large ? Tokens.Control.iconGlyphLarge : Tokens.Control.iconGlyph,
               height: large ? Tokens.Control.iconGlyphLarge : Tokens.Control.iconGlyph)
        .accessibilityHidden(true)
    }

    private var color: Color {
        switch state {
        case .done: Tokens.Colors.green
        case .failed: Tokens.Colors.orange
        default: Tokens.Colors.label
        }
    }
}

/// «На это устройство» as rows of a page's «…»: the actions, under the state once a copy is under way. It is given
/// the phase (no progress): a menu is rebuilt by every change of what it reads.
struct SaveMenuItems: View {
    var state: SaveState
    var applied: QualityInfo?
    var offline = false
    var perform: (SaveText.Action) -> Void

    var body: some View {
        Section {
            ForEach(SaveText.actions(state), id: \.self) { action in
                Button { perform(action) } label: { Label(action.title, systemImage: action.systemImage) }
                    // saving needs the server; a saved copy can still be removed offline
                    .disabled(offline && action != .remove && action != .cancel)
            }
        } header: {
            if state != .none { Text(SaveText.phaseLine(state, applied: applied)) }
        }
    }
}

/// The menu behind «На это устройство»: the state, then the actions.
struct SaveMenu: View {
    var state: SaveState
    var kind: DownloadKey.Kind
    var applied: QualityInfo?
    var keep: Bool?
    var choose: (SaveText.Action) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if state != .none {
                HStack(spacing: Tokens.Spacing.s3) {
                    SaveIcon(state: state)
                    Text(SaveText.statusLine(state, applied: applied))
                        .font(Tokens.Typography.buttonSmall)
                        .foregroundStyle(Tokens.Colors.label2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, Tokens.Spacing.s4)
                .padding(.vertical, Tokens.Spacing.s3)
                RowSeparator()
            }
            ForEach(SaveText.actions(state, keep: keep), id: \.title) { action in
                MenuRow(title: action.title, systemImage: action.systemImage,
                        detail: action == .save ? SaveText.detail(kind) : nil, destructive: action == .remove) { choose(action) }
            }
        }
        .padding(.vertical, Tokens.Spacing.s2)
        .frame(minWidth: Tokens.Control.menuWidth)
    }
}
