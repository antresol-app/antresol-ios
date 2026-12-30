import Foundation
import Testing
@testable import VaultCore

/// The same cases as web/src/player/__tests__/trackPrefs.test.ts.
@Suite struct TrackPickerTests {
    func a(_ i: Int, _ lang: String, _ title: String = "", def: Bool = false) -> AudioTrack {
        AudioTrack(index: i, codec: "aac", lang: lang, title: title, default: def)
    }

    private func s(_ i: Int, _ lang: String, _ title: String = "", forced: Bool = false) -> SubTrack {
        SubTrack(index: i, codec: "subrip", lang: lang, title: title, forced: forced, url: "/api/subs/1/\(i).vtt")
    }

    func prefs(_ langs: [String] = ["ru", "en"], mode: String = "off", subs: [String] = [], custom: Bool = true) -> PlaybackPrefs {
        PlaybackPrefs(audioLangs: langs, subMode: mode, subLangs: subs, custom: custom)
    }

    // an English film with three Russian voice-overs, the original by default
    private var dubs: [AudioTrack] {
        [a(1, "eng", "Original", def: true), a(2, "rus", "VSI Moscow"), a(3, "rus", "TVShows"), a(4, "rus", "\u{41A}\u{443}\u{431}\u{438}\u{43A} \u{432} \u{43A}\u{443}\u{431}\u{435}")]
    }

    /// «Кубик в кубе» (no Cyrillic literals outside L10n, the tests included).
    private let kubik = "\u{41A}\u{443}\u{431}\u{438}\u{43A} \u{432} \u{43A}\u{443}\u{431}\u{435}"
    private let kubikCaps = "MVO \u{41A}\u{443}\u{431}\u{438}\u{43A} \u{432} \u{41A}\u{443}\u{431}\u{435} (5.1)"

    @Test func trackLanguage() {
        #expect(TrackPicker.trackLang(lang: "rus", title: "VSI Moscow") == "ru")
        #expect(TrackPicker.trackLang(lang: "English", title: "") == "en")
        #expect(TrackPicker.trackLang(lang: "und", title: kubik) == "ru")
        #expect(TrackPicker.trackLang(lang: "", title: "English 5.1") == "en")
        #expect(TrackPicker.trackLang(lang: "und", title: "Commentary") == "")
    }

    @Test func titles() {
        #expect(TrackPicker.sameTitle(kubik, kubik.lowercased()))
        #expect(TrackPicker.sameTitle(kubik, kubikCaps))
        #expect(TrackPicker.sameTitle("TVShows", "TV Shows"))
        #expect(!TrackPicker.sameTitle("TVShows", "VSI Moscow"))
        #expect(!TrackPicker.sameTitle("", ""))
    }

    @Test func seriesVoiceByTitle() {
        let next = [a(1, "eng", def: true), a(2, "rus", kubikCaps), a(3, "rus", "TVShows")]
        #expect(TrackPicker.audio(next, series: TrackChoice(lang: "rus", title: kubik), prefs: prefs()) == 2)
        // the voice is gone: the series' language
        let other = [a(1, "eng", def: true), a(2, "rus", "LostFilm")]
        #expect(TrackPicker.audio(other, series: TrackChoice(lang: "rus", title: kubik), prefs: prefs(["en"])) == 2)
    }

    @Test func profileLanguages() {
        #expect(TrackPicker.audio(dubs, series: nil, prefs: prefs()) == 2)
        #expect(TrackPicker.audio(dubs, series: nil, prefs: prefs(["en", "ru"])) == nil)
        #expect(TrackPicker.audio([a(1, "rus", "TVShows"), a(2, "rus", "Dub", def: true), a(3, "eng")], series: nil, prefs: prefs()) == nil)
        #expect(TrackPicker.audio([a(1, "jpn", def: true), a(2, "kor")], series: nil, prefs: prefs()) == nil)
        #expect(TrackPicker.audio([], series: nil, prefs: prefs()) == nil)
    }

    @Test func deviceBeforeHouseholdDefaults() {
        let english: (String) -> Bool = { TrackPicker.langCode($0) == "en" }
        let t = [a(1, "rus", def: true), a(2, "eng")]
        #expect(TrackPicker.audio(t, series: nil, prefs: prefs(custom: false), device: english) == 2)
        #expect(TrackPicker.audio(t, series: nil, prefs: prefs(), device: english) == nil)
    }

    private var subs: [SubTrack] {
        [s(3, "eng", "Forced", forced: true), s(4, "rus", "Forced", forced: true), s(5, "eng", "Full"), s(6, "rus", "Full RU"), s(7, "rus", "SDH")]
    }
    private var ru: AudioTrack { a(2, "rus", "VSI Moscow") }
    private var en: AudioTrack { a(1, "eng", def: true) }

    @Test func subtitlesOffShowsForcedOfTheAudio() {
        #expect(TrackPicker.subtitle(subs, audio: ru, series: nil, seriesOff: false, prefs: prefs()) == 4)
        #expect(TrackPicker.subtitle(subs, audio: en, series: nil, seriesOff: false, prefs: prefs()) == 3)
        #expect(TrackPicker.subtitle([s(5, "eng")], audio: ru, series: nil, seriesOff: false, prefs: prefs()) == -1)
    }

    @Test func subtitlesForeignAndAlways() {
        let foreign = prefs(["ru"], mode: "foreign", subs: ["ru", "en"])
        #expect(TrackPicker.subtitle(subs, audio: en, series: nil, seriesOff: false, prefs: foreign) == 6)
        #expect(TrackPicker.subtitle(subs, audio: ru, series: nil, seriesOff: false, prefs: foreign) == 4)
        #expect(TrackPicker.subtitle(subs, audio: ru, series: nil, seriesOff: false, prefs: prefs(mode: "always", subs: ["en"])) == 5)
        #expect(TrackPicker.subtitle(subs, audio: ru, series: nil, seriesOff: false, prefs: prefs(mode: "always")) == 6)
    }

    @Test func subtitlesOfTheSeries() {
        let p = prefs(mode: "always", subs: ["en"])
        #expect(TrackPicker.subtitle(subs, audio: ru, series: TrackChoice(lang: "rus", title: "SDH"), seriesOff: false, prefs: p) == 7)
        #expect(TrackPicker.subtitle([s(5, "eng"), s(8, "rus", "Other")], audio: ru, series: TrackChoice(lang: "rus", title: "SDH"),
                                     seriesOff: false, prefs: p) == 8)
        #expect(TrackPicker.subtitle(subs, audio: ru, series: nil, seriesOff: true, prefs: p) == 4)
    }

    @Test func imageTracksAreNeverPicked() {
        let pgs = SubTrack(index: 9, codec: "hdmv_pgs_subtitle", lang: "rus", title: "", burnIn: true)
        #expect(TrackPicker.subtitle([pgs], audio: ru, series: nil, seriesOff: false, prefs: prefs(mode: "always")) == -1)
    }

    @Test func subtitlesOfThisDevice() {
        let english: (String) -> Bool = { TrackPicker.langCode($0) == "en" }
        #expect(TrackPicker.subtitle(subs, audio: ru, series: nil, seriesOff: false, prefs: prefs(custom: false), device: .lang(english)) == 5)
        #expect(TrackPicker.subtitle(subs, audio: ru, series: nil, seriesOff: false, prefs: prefs(custom: false), device: .off) == 4)
    }

    @Test func offsetGrid() {
        #expect(TrackPicker.clampOffset(260) == 250)
        #expect(TrackPicker.clampOffset(-99_000) == -60_000)
    }

    @Test func decodesTheServerAnswer() throws {
        let json = #"{"prefs":{"audioLangs":["ru","en"],"subMode":"foreign","subLangs":[],"subSize":"l","subBackground":"solid","custom":true},"series":{"audio":{"lang":"rus","title":"TVShows"},"subtitle":null,"subtitlesOff":true},"offsets":{"9":-750}}"#
        let t = try APIClient.decoder.decode(TrackPrefs.self, from: Data(json.utf8))
        #expect(t.prefs.subMode == "foreign")
        #expect(t.series?.audio == TrackChoice(lang: "rus", title: "TVShows"))
        #expect(t.series?.subtitlesOff == true)
        #expect(t.offset(fileId: 9) == -750)
        #expect(t.offset(fileId: 10) == 0)
    }
}

extension TrackPickerTests {
    @Test func exactTitleBeforeContained() {
        let t = [a(1, "eng", def: true), a(2, "rus", "Кубик в кубе (Director’s Cut)"), a(3, "rus", "Кубик в кубе")]
        #expect(TrackPicker.audio(t, series: TrackChoice(lang: "rus", title: "Кубик в кубе"), prefs: prefs()) == 3)
    }

    @Test func codecOnlyTitlesNameNoVoice() {
        #expect(!TrackPicker.sameTitle("AC3 5.1", "AC3 5.1"))
        #expect(!TrackPicker.sameTitle("DTS", "DTS-HD MA"))
        #expect(!TrackPicker.sameTitle("Stereo", "Stereo"))
        let t = [a(1, "rus", "AC3 5.1", def: true), a(2, "eng", "Commentary"), a(3, "eng", "AC3 5.1")]
        // by language only (the first English one)
        #expect(TrackPicker.audio(t, series: TrackChoice(lang: "eng", title: "AC3 5.1"), prefs: prefs()) == 2)
    }

    @Test func shortTitleWordsAreNoTags() {
        #expect(TrackPicker.trackLang(lang: "und", title: "It") == "")
        #expect(TrackPicker.trackLang(lang: "", title: "Be Kind Rewind") == "")
        #expect(TrackPicker.trackLang(lang: "", title: "Hi-Fi") == "")
    }

    @Test func ukrainianByItsLetters() {
        #expect(TrackPicker.trackLang(lang: "und", title: "Українська озвучка") == "uk")
        #expect(TrackPicker.trackLang(lang: "und", title: "Їжак") == "uk")
        #expect(TrackPicker.trackLang(lang: "und", title: "Кубик в кубе") == "ru")
    }
}
