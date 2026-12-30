import Foundation
import Testing
import VaultCore
@testable import VaultUI

/// A cleaned voice-over in the «…» menu: a native row with the studio, the
/// SF Symbol and «Очищено» in its secondary line, read out in words; and
/// «Выбирать очищенную озвучку» in «Звук и субтитры».
@MainActor
@Suite struct CleanedTrackMenuTests {
    private let audio = [
        AudioTrack(index: 1, codec: "eac3", lang: "eng", title: "", channels: 6, default: true),
        AudioTrack(index: 2, codec: "eac3", lang: "rus", title: "LostFilm", channels: 6),
        AudioTrack(index: 2000, codec: "eac3", lang: "rus", title: "LostFilm", channels: 6, external: true, src: "c1e4",
                   studio: "LostFilm", kind: .cleaned, method: "subtraction", cleanedFrom: 2),
    ]

    /// «Очищенный перевод»: the cleaned version is a switch on its studio's
    /// row, not a row of its own (the web's TrackMenu).
    @Test func cleanedIsASwitch() {
        // off: the studio chosen, the switch turns to the cleaned version
        let off = TracksModel(audio: audio, audioIndex: 2, subtitles: [], subIndex: -1, quality: "auto", qualityInfo: nil)
        #expect(off.audioSections.map(\.title) == ["Аудио · Английский", "Аудио · Русский"])
        #expect(off.audioSections[1].rows.map(\.id) == [2])
        #expect(off.audioSections[1].rows[0].checked)
        #expect(off.cleanedToggle?.on == false && off.cleanedToggle?.target == 2000)
        // on: the studio's row stays ticked, the switch turns back to it
        let on = TracksModel(audio: audio, audioIndex: 2000, subtitles: [], subIndex: -1, quality: "auto", qualityInfo: nil)
        #expect(on.audioSections[1].rows.map(\.id) == [2000])
        #expect(on.audioSections[1].rows[0].checked && on.audioSections[1].rows[0].detail == "5.1")
        #expect(on.cleanedToggle?.on == true && on.cleanedToggle?.target == 2)
        // the original: no switch
        let orig = TracksModel(audio: audio, audioIndex: 1, subtitles: [], subIndex: -1, quality: "auto", qualityInfo: nil)
        #expect(orig.cleanedToggle == nil)
        #expect(orig.audio.map(\.id) == [1, 2])
    }

    /// One voice-over and its cleaned version: still a menu (the switch).
    @Test func oneVoiceAndItsCleanedVersion() {
        let m = TracksModel(audio: Array(audio.dropFirst()), audioIndex: 2, subtitles: [], subIndex: -1, quality: "auto", qualityInfo: nil)
        #expect(m.audioSections.count == 1)
        #expect(m.audioSections[0].rows.map(\.detail) == ["LostFilm · 5.1"])
        #expect(m.cleanedToggle?.target == 2000)
    }

    /// A cleaned track whose own track is not listed stays a row with «Очищено».
    @Test func cleanedWithoutItsTrackStaysARow() {
        let tracks = [audio[0], AudioTrack(index: 2000, codec: "eac3", lang: "rus", title: "LostFilm", channels: 6, external: true,
                                          src: "c1e4", studio: "LostFilm", kind: .cleaned, method: "subtraction", cleanedFrom: 9)]
        let m = TracksModel(audio: tracks, audioIndex: 1, subtitles: [], subIndex: -1, quality: "auto", qualityInfo: nil)
        #expect(m.audio.map(\.id) == [1, 2000])
        #expect(m.audio.last?.detail == "LostFilm · Очищено · 5.1")
        #expect(m.cleanedToggle == nil)
    }

    /// «Усиление диалогов»: a switch beside the cleaned one; a single track still makes an audio menu.
    @Test func dialogueSwitch() {
        let one = [audio[1]]
        let none = TracksModel(audio: one, audioIndex: 2, subtitles: [], subIndex: -1, quality: "auto", qualityInfo: nil)
        #expect(none.dialogue == nil && none.audioSections.isEmpty)
        let d = PlayDialogue(on: true, state: "preparing")
        let m = TracksModel(audio: one, audioIndex: 2, subtitles: [], subIndex: -1, quality: "auto", qualityInfo: nil, dialogue: d)
        #expect(m.dialogue == d && m.audioSections.map(\.rows.count) == [1])
        #expect(m != none)
        var ready = m
        ready.dialogue = PlayDialogue(on: true, state: "ready")
        #expect(ready != m)
        #expect(L10n.english["Усиление диалогов"] == "Enhance Dialogue")
        #expect(L10n.english["Готовится"] == "Being prepared")
    }

    @Test func englishBadge() {
        #expect(L10n.english["Очищено"] == "Cleaned")
        #expect(L10n.english["Очищенный перевод"] == "Clean voice-over")
        #expect(L10n.english["Выбирать очищенную озвучку"] == "Prefer cleaned voice-overs")
    }

    // «Настройки» is everyone's: a kid's hold the channel order alone (its sound is the parents').
    @Test func profileMenuRowForEveryone() {
        let adult = User(id: 2, name: "Мама", avatar: "grad-1", hasPassword: false, isAdmin: false, isKid: false, maxRating: nil)
        let kid = User(id: 3, name: "Вася", avatar: "grad-2", hasPassword: false, isAdmin: false, isKid: true, maxRating: nil)
        #expect(ProfileMenu.items(for: adult) == [.downloads, .settings, .pairTV, .switchProfile])
        #expect(ProfileMenu.items(for: kid).contains(.settings))
        #expect(ProfileMenu.Item.settings.title == "Настройки")
        #expect(L10n.english["Настройки"] == "Settings")
        #expect(L10n.english["Избранные каналы первыми"] == "Favorite channels first")
    }

    @Test func favoritesFirstSavesAndRevertsOnFailure() async {
        struct Boom: Error {}
        var saved: [Bool] = []
        var fail = false
        let m = ChannelPrefsModel(load: { ChannelPrefs() }, save: { p in
            if fail { throw Boom() }
            saved.append(p.favoritesFirst)
            return p
        })
        await m.load()
        #expect(m.prefs?.favoritesFirst == true)
        await m.setFavoritesFirst(false)
        #expect(saved == [false] && m.prefs?.favoritesFirst == false && m.error == nil && !m.saving)
        fail = true
        await m.setFavoritesFirst(true)
        #expect(m.prefs?.favoritesFirst == false && m.error == L10n.playbackPrefsSaveFailed)
        // an older server without the setting: no switch
        let old = ChannelPrefsModel(load: { throw Boom() }, save: { $0 })
        await old.load()
        #expect(old.prefs == nil)
    }

    @Test func toggleSavesTheSwitchAlone() async {
        var saved: [Bool] = []
        let start = PlaybackPrefs(audioLangs: ["ru", "en"], subMode: "foreign", custom: false)
        let m = PlaybackPrefsModel(load: { start }, save: { on in saved.append(on); var r = start; r.preferCleaned = on; return r })
        await m.load()
        #expect(m.prefs?.preferCleaned == false)
        await m.setPreferCleaned(true)
        #expect(saved == [true])
        // the household's defaults stay followed
        #expect(m.prefs?.preferCleaned == true && m.prefs?.custom == false && m.error == nil && !m.saving)
    }

    /// A flip while a save runs is ignored (the switch is disabled meanwhile).
    @Test func flipDuringSaveIgnored() async {
        let gate = AsyncStream<Void>.makeStream()
        var calls = 0
        let m = PlaybackPrefsModel(load: { PlaybackPrefs(audioLangs: ["ru"]) }, save: { on in
            calls += 1
            for await _ in gate.stream { break }
            return PlaybackPrefs(audioLangs: ["ru"], preferCleaned: on)
        })
        await m.load()
        let first = Task { await m.setPreferCleaned(true) }
        while !m.saving { await Task.yield() }
        await m.setPreferCleaned(false)
        gate.continuation.yield()
        await first.value
        #expect(calls == 1 && m.prefs?.preferCleaned == true)
    }

    @Test func loadFailureOffersRetry() async {
        struct Boom: Error {}
        var fail = true
        let m = PlaybackPrefsModel(load: { if fail { throw Boom() }; return PlaybackPrefs(audioLangs: ["ru"]) }, save: { _ in PlaybackPrefs() })
        await m.load()
        #expect(m.loadFailed && m.error == L10n.playbackPrefsLoadFailed && m.prefs == nil)
        fail = false
        await m.load()
        #expect(!m.loadFailed && m.error == nil && m.prefs != nil)
    }

    @Test func toggleFailureReverts() async {
        struct Boom: Error {}
        let m = PlaybackPrefsModel(load: { PlaybackPrefs(audioLangs: ["ru"]) }, save: { _ in throw Boom() })
        await m.load()
        await m.setPreferCleaned(true)
        #expect(m.prefs?.preferCleaned == false)
        #expect(m.error == L10n.playbackPrefsSaveFailed)
    }
}
