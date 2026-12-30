import Foundation
import Testing
import VaultCore
@testable import VaultUI

/// The «…» menu's audio: one «Аудио» section for one language, a section
/// per language for several (the voice's studio as the row, the channels
/// as its detail); an audio file beside the video looks like the file's own.
@MainActor
@Suite struct ExternalAudioMenuTests {
    private let audio = [AudioTrack(index: 1, codec: "eac3", lang: "rus", title: "Дубляж", channels: 6),
                         AudioTrack(index: 2, codec: "aac", lang: "eng", title: "", channels: 2, default: true),
                         AudioTrack(index: 2000, codec: "ac3", lang: "ru", title: "LostFilm", channels: 6, external: true, src: "1a2b3c4d",
                                    studio: "LostFilm")]

    @Test func sectionPerLanguage() {
        let m = TracksModel(audio: audio, audioIndex: 2000, subtitles: [], subIndex: -1, quality: "auto", qualityInfo: nil)
        #expect(m.audioSections.map(\.title) == ["Аудио · Русский", "Аудио · Английский"])
        let ru = m.audioSections[0].rows
        #expect(ru.map(\.title) == ["Дубляж", "LostFilm"])
        #expect(ru.map(\.detail) == ["5.1", "5.1"])
        #expect(ru.map(\.checked) == [false, true])
        #expect(m.audioSections[1].rows.map(\.title) == ["Английский"])
        #expect(m.audioSections[1].rows.map(\.detail) == ["Стерео"])
        // the flat rows (VoiceOver value, older callers) stay as they were
        #expect(m.audio.map(\.title) == ["Русский", "Английский", "Русский"])
        #expect(m.audio.last?.detail == "LostFilm · 5.1")
    }

    @Test func oneLanguageOneSection() {
        let ru = [audio[0], audio[2]]
        let m = TracksModel(audio: ru, audioIndex: 1, subtitles: [], subIndex: -1, quality: "auto", qualityInfo: nil)
        #expect(m.audioSections.count == 1)
        #expect(m.audioSections[0].title == "Аудио")
        #expect(m.audioSections[0].rows == m.audio)
        #expect(m.audioSections[0].rows.map(\.detail) == ["Дубляж · 5.1", "LostFilm · 5.1"])
    }

    @Test func noChoiceNoSection() {
        let m = TracksModel(audio: [audio[0]], audioIndex: 1, subtitles: [], subIndex: -1, quality: "auto", qualityInfo: nil)
        #expect(m.audio.isEmpty && m.audioSections.isEmpty)
    }
}
