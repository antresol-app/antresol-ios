import Foundation
import Testing
import VaultCore
@testable import VaultUI

/// A track with no language and no title (a file's streams the muxer left
/// unnamed): «Дорожка N» is all the names there are, so the codec and the
/// channels under it are what tell the rows apart. No language is guessed.
@MainActor
@Suite struct UnnamedAudioTracksTests {
    private let two = [AudioTrack(index: 1, codec: "aac", lang: "", title: "", channels: 2, default: true),
                       AudioTrack(index: 2, codec: "ac3", lang: "", title: " ", channels: 6)]

    @Test func unnamedTracksShowTheirCodecAndChannels() {
        let first = TrackLabels.audio(two[0], position: 0)
        #expect(first.title == "Дорожка 1" && first.detail == "AAC · Стерео" && first.aria == nil)
        let second = TrackLabels.audio(two[1], position: 1)
        #expect(second.title == "Дорожка 2" && second.detail == "Dolby Digital · 5.1")
    }

    @Test func theMenuRowsSayTheSame() {
        let m = TracksModel(audio: two, audioIndex: 1, subtitles: [], subIndex: -1, quality: "auto", qualityInfo: nil)
        #expect(m.audio.map(\.title) == ["Дорожка 1", "Дорожка 2"])
        #expect(m.audio.map(\.detail) == ["AAC · Стерео", "Dolby Digital · 5.1"])
        // one section, no language to name it by
        #expect(m.audioSections.map(\.title) == ["Аудио"])
    }

    /// Beside a language's own section the unnamed ones sit in their own: same words.
    @Test func inASectionOfTheirOwn() {
        let named = AudioTrack(index: 3, codec: "eac3", lang: "rus", title: "Дубляж", channels: 6)
        let m = TracksModel(audio: [named] + two, audioIndex: 3, subtitles: [], subIndex: -1, quality: "auto", qualityInfo: nil)
        #expect(m.audioSections.count == 2)
        let unnamed = m.audioSections.last?.rows
        #expect(unnamed?.map(\.title) == ["Дорожка 2", "Дорожка 3"])
        #expect(unnamed?.map(\.detail) == ["AAC · Стерео", "Dolby Digital · 5.1"])
    }

    /// A track with a language or a name keeps its row as it was: no codec added.
    @Test func namedTracksAreLeftAlone() {
        let ru = AudioTrack(index: 1, codec: "ac3", lang: "rus", title: "", channels: 6)
        #expect(TrackLabels.audio(ru, position: 0).detail == "5.1")
        let studio = AudioTrack(index: 2, codec: "aac", lang: "", title: "LostFilm", channels: 2)
        let l = TrackLabels.audio(studio, position: 1)
        #expect(l.title == "LostFilm" && l.detail == "Стерео")
    }

    @Test func codecWords() {
        #expect(TrackLabels.codecName("eac3") == "Dolby Digital Plus")
        #expect(TrackLabels.codecName("truehd") == "Dolby TrueHD")
        #expect(TrackLabels.codecName("pcm_s16le") == "PCM")
        #expect(TrackLabels.codecName("wmav2") == "WMAV2")
        #expect(TrackLabels.codecName("") == "")
        // nothing known at all: the old label, nothing made up
        let bare = AudioTrack(index: 1, codec: "", lang: "", title: "")
        #expect(TrackLabels.audio(bare, position: 0) == ("Дорожка 1", "", nil))
    }
}
