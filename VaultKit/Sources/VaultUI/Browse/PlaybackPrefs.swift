import SwiftUI
import VaultCore

/// The sound of «Настройки» (web PlaybackPrefsSheet.tsx «Звук и субтитры»), as far as
/// the app sets it (a section of «Настройки», «Аудио»): «Выбирать очищенную озвучку». A switch saved as it flips, the way
/// iOS Settings does, through its own endpoint: the other defaults
/// (languages, subtitles) are not touched and stay the web's to edit.
@MainActor @Observable
final class PlaybackPrefsModel {
    private(set) var prefs: PlaybackPrefs?
    private(set) var error: String?
    private(set) var saving = false
    @ObservationIgnored private let loadPrefs: () async throws -> PlaybackPrefs
    @ObservationIgnored private let savePrefs: (Bool) async throws -> PlaybackPrefs
    /// The load failed: «Повторить» asks again.
    private(set) var loadFailed = false

    init(load: @escaping () async throws -> PlaybackPrefs, save: @escaping (Bool) async throws -> PlaybackPrefs) {
        loadPrefs = load
        savePrefs = save
    }

    func load() async {
        loadFailed = false
        error = nil
        do {
            prefs = try await loadPrefs()
        } catch {
            loadFailed = true
            self.error = L10n.playbackPrefsLoadFailed
        }
    }

    /// Flips the switch at once, saves, and puts it back if the save fails.
    /// The switch is disabled while a save runs (a flip meanwhile is ignored).
    func setPreferCleaned(_ on: Bool) async {
        guard var p = prefs, p.preferCleaned != on, !saving else { return }
        let before = p
        p.preferCleaned = on
        prefs = p
        saving = true
        defer { saving = false }
        do {
            let saved = try await savePrefs(on)
            prefs?.preferCleaned = saved.preferCleaned
            error = nil
        } catch {
            prefs = before
            self.error = L10n.playbackPrefsSaveFailed
        }
    }
}

/// «Избранные каналы первыми» (web ProfileSettings → «Просмотр»): the
/// profile's own (a kid's too), saved as it flips (`PUT /api/channels/prefs`);
/// on by default. The «ТВ» list follows on its next load.
@MainActor @Observable
final class ChannelPrefsModel {
    private(set) var prefs: ChannelPrefs?
    private(set) var error: String?
    private(set) var saving = false
    @ObservationIgnored private let loadPrefs: () async throws -> ChannelPrefs
    @ObservationIgnored private let savePrefs: (ChannelPrefs) async throws -> ChannelPrefs

    init(load: @escaping () async throws -> ChannelPrefs, save: @escaping (ChannelPrefs) async throws -> ChannelPrefs) {
        loadPrefs = load
        savePrefs = save
    }

    /// A server without the setting (an older one): no switch.
    func load() async {
        prefs = try? await loadPrefs()
    }

    /// Flips the switch at once, saves, and puts it back if the save fails.
    func setFavoritesFirst(_ on: Bool) async {
        guard let before = prefs, before.favoritesFirst != on, !saving else { return }
        prefs = ChannelPrefs(favoritesFirst: on)
        saving = true
        defer { saving = false }
        do {
            prefs = try await savePrefs(ChannelPrefs(favoritesFirst: on))
            error = nil
        } catch {
            prefs = before
            self.error = L10n.playbackPrefsSaveFailed
        }
    }
}

/// «Просмотр», as sections of SettingsSheet's form: «Аудио» —
/// «Выбирать очищенную озвучку» (an adult's: a kid's sound is the
/// parents') — and «ТВ» — «Избранные каналы первыми» (everyone's own).
struct PlaybackPrefsSections: View {
    /// nil for a kid.
    var model: PlaybackPrefsModel?
    var channels: ChannelPrefsModel

    var body: some View {
        if let model { sound(model) }
        if let prefs = channels.prefs {
            Section {
                Toggle(L10n.favoritesFirst, isOn: Binding(get: { prefs.favoritesFirst },
                                                         set: { on in Task { await channels.setFavoritesFirst(on) } }))
                    .disabled(channels.saving)
            } header: {
                Text(L10n.tabTV)
            } footer: {
                if let error = channels.error { Text(error).foregroundStyle(Tokens.Colors.red) }
            }
        }
    }

    @ViewBuilder private func sound(_ model: PlaybackPrefsModel) -> some View {
        if let prefs = model.prefs {
            Section {
                Toggle(L10n.preferCleaned, isOn: Binding(get: { prefs.preferCleaned },
                                                         set: { on in Task { await model.setPreferCleaned(on) } }))
                    .disabled(model.saving)
            } header: {
                Text(L10n.audioHeading)
            }
        } else if model.error == nil {
            Section { LoadingView(inline: true) }
        }
        if let error = model.error {
            Section {
                Text(error).font(Tokens.Typography.caption).foregroundStyle(Tokens.Colors.red)
                if model.loadFailed {
                    Button(L10n.retry) { Task { await model.load() } }
                }
            }
        }
    }
}
