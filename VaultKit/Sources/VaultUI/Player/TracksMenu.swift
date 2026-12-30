import SwiftUI
import VaultCore

/// Track and quality labels (web timeline.ts `audioLabel`/`subtitleLabel`,
/// QualityMenu.tsx).
enum TrackLabels {
    /// rus → «Русский»; empty and und → empty; an unknown long name is capitalised,
    /// a short code upper-cased.
    static func languageName(_ lang: String) -> String {
        let k = lang.trimmingCharacters(in: .whitespaces).lowercased()
        guard !k.isEmpty, k != "und" else { return "" }
        if let name = L10n.languageNames[k] { return name }
        return k.count > 3 ? lang.prefix(1).uppercased() + lang.dropFirst() : k.uppercased()
    }

    /// The key a remembered language choice is stored under ("rus" and "ru" match).
    static func langKey(_ lang: String) -> String {
        let n = languageName(lang)
        return n.isEmpty ? lang.lowercased() : n
    }

    /// The track title when it adds something beyond the language.
    private static func extraName(_ name: String, lang: String, langName: String) -> String {
        let n = name.trimmingCharacters(in: .whitespaces)
        // no language: the name is already the title
        guard !n.isEmpty, !langName.isEmpty else { return "" }
        let l = n.lowercased()
        if l == lang.lowercased() || l == langName.lowercased() || languageName(n) == langName { return "" }
        return n
    }

    static func channelLabel(_ ch: Int?) -> String {
        switch ch {
        case nil, 0?: ""
        case 1?: L10n.mono
        case 2?: L10n.stereo
        case 6?: "5.1"
        case 8?: "7.1"
        case let n?: L10n.channels(n)
        }
    }

    /// The audio codec in words a viewer knows («Dolby Digital»), for a track
    /// that has no language and no name: the only things to tell two of them
    /// apart are the codec and the channels. Codecs not listed show their code
    /// in capitals; no codec, nothing.
    static func codecName(_ codec: String) -> String {
        let k = codec.trimmingCharacters(in: .whitespaces).lowercased()
        switch k {
        case "": return ""
        case "ac3": return "Dolby Digital"
        case "eac3": return "Dolby Digital Plus"
        case "truehd": return "Dolby TrueHD"
        case "dts": return "DTS"
        case "dts-hd", "dtshd": return "DTS-HD"
        case "mp3": return "MP3"
        case _ where k.hasPrefix("pcm"): return "PCM"
        default: return k.uppercased()
        }
    }

    /// A row of a language's own section: the voice (the studio, else the
    /// track's title) with the channels as detail; the language when the
    /// track has no name; «Дорожка N» with the codec and the channels when
    /// it has neither.
    static func audioInLanguage(_ t: AudioTrack, position i: Int) -> (title: String, detail: String, aria: String?) {
        let lang = languageName(t.lang)
        let name = extraName(t.title, lang: t.lang, langName: lang)
        let unnamed = name.isEmpty && lang.isEmpty
        let title = !name.isEmpty ? name : !lang.isEmpty ? lang : L10n.trackN(i + 1)
        let spec = [unnamed ? codecName(t.codec) : "", channelLabel(t.channels)].filter { !$0.isEmpty }.joined(separator: " · ")
        guard t.isCleaned else { return (title, spec, nil) }
        // «Очищено» in the secondary line; read out in words
        return (title, [L10n.cleaned, spec].filter { !$0.isEmpty }.joined(separator: " · "),
                [L10n.cleanedAria(title), spec].filter { !$0.isEmpty }.joined(separator: ", "))
    }

    static func audio(_ t: AudioTrack, position i: Int) -> (title: String, detail: String, aria: String?) {
        let lang = languageName(t.lang)
        let name = t.title.trimmingCharacters(in: .whitespaces)
        let title = !lang.isEmpty ? lang : !name.isEmpty ? name : L10n.trackN(i + 1)
        let extra = extraName(name, lang: t.lang, langName: lang)
        // no language and no name: «Дорожка 1», «AAC · Стерео» (the codec tells it from the next one)
        let spec = [lang.isEmpty && name.isEmpty ? codecName(t.codec) : "", channelLabel(t.channels)].filter { !$0.isEmpty }.joined(separator: " · ")
        guard t.isCleaned else { return (title, [extra, spec].filter { !$0.isEmpty }.joined(separator: " · "), nil) }
        let what = extra.isEmpty ? L10n.cleanedAria(title) : title + ", " + L10n.cleanedAria(extra)
        return (title, [extra, L10n.cleaned, spec].filter { !$0.isEmpty }.joined(separator: " · "),
                [what, spec].filter { !$0.isEmpty }.joined(separator: ", "))
    }

    static func subtitle(_ s: SubTrack, position i: Int) -> (title: String, detail: String) {
        let lang = languageName(s.lang)
        let name = s.title.trimmingCharacters(in: .whitespaces)
        let title = !lang.isEmpty ? lang : !name.isEmpty ? name : L10n.subtitlesN(i + 1)
        var parts = [extraName(name, lang: s.lang, langName: lang)]
        if s.forced { parts.append(L10n.forcedOnly) }
        if s.burnIn { parts.append(L10n.burnedIn) }
        return (title, parts.filter { !$0.isEmpty }.joined(separator: " · "))
    }

    /// auto | original | 1080 | 720 | 480 → «Авто», «Оригинал», «1080p»…
    static let qualities = ["auto", "original", "1080", "720", "480"]

    static func qualityName(_ q: String) -> String {
        switch q {
        case "original": L10n.qualityOriginal
        case "1080", "720", "480": q + "p"
        default: L10n.qualityAuto
        }
    }

    /// What «Авто» means right now.
    static func autoDetail(_ info: QualityInfo?) -> String {
        guard let info else { return L10n.qualityPicking }
        if info.applied == "original" { return info.remote ? L10n.qualityAsInFile : L10n.qualityHomeAsInFile }
        return L10n.qualityAway(qualityName(info.applied))
    }

    /// The quality pill: «Авто · 720p» while away, else the choice.
    static func qualityPill(_ q: String, info: QualityInfo?) -> String {
        if q == "auto", let info, info.applied != "original" { return L10n.qualityAutoApplied(qualityName(info.applied)) }
        return qualityName(q)
    }
}

/// The rows of the tracks sheet: audio, subtitles, quality.
struct TracksModel: Equatable {
    struct Row: Identifiable, Equatable {
        var id: Int
        var title: String
        var detail: String
        var checked: Bool
        var disabled = false
        /// What VoiceOver reads instead of title and detail.
        var accessibilityLabel: String? = nil
    }

    /// A section of the audio menu: «Аудио», or «Аудио · Русский» when the
    /// file speaks several languages.
    struct AudioSection: Identifiable, Equatable {
        var id: String
        var title: String
        var rows: [Row]
    }

    struct QualityRow: Identifiable, Equatable {
        var id: String
        var title: String
        var detail: String?
        var checked: Bool
        /// Not offered (above «Экономия трафика»).
        var disabled = false
    }

    var audio: [Row]
    /// The audio rows as the menu shows them (empty: nothing to choose).
    var audioSections: [AudioSection] = []
    var subtitles: [Row]
    var qualities: [QualityRow]
    /// A saved copy: the subtitle rows are the file's own options, no quality.
    var local: Bool
    /// «Пропускать сам» (the profile's) → «Пересказ» / «Вступление» / «Титры»;
    /// nil when the file has no segments.
    var autoSkip: AutoSkip?
    /// «Субтитры раньше / позже» now, ms; nil while no text subtitles show.
    var subtitleOffsetMs: Int?
    /// «Очищенный перевод»: the chosen voice-over has a cleaned version — on
    /// or off, and the track the switch turns to (nil: no switch). A cleaned
    /// voice-over is not a row of its own (the web's TrackMenu).
    var cleanedToggle: (on: Bool, target: Int)?
    /// «Усиление диалогов» of the track that plays (nil: no switch).
    var dialogue: PlayDialogue?
    /// «Озвучка и источник…»: the stream's way offers its own choice (an addon's stream).
    var hasSourceChoice = false
    /// «Семья»: the other profiles' places in this video, to look at from here.
    var family: [FamilyRow] = []
    /// «Вернуться к 12:40» after a jump to one of them; nil: nothing to go back to.
    var familyBack: String?

    /// A profile's place in the playing video.
    struct FamilyRow: Identifiable, Equatable {
        /// The profile's id.
        var id: Int64
        var name: String
        /// «34:12».
        var place: String
    }

    static func == (a: TracksModel, b: TracksModel) -> Bool {
        a.audio == b.audio && a.audioSections == b.audioSections && a.subtitles == b.subtitles && a.qualities == b.qualities
            && a.local == b.local && a.autoSkip == b.autoSkip && a.hasSourceChoice == b.hasSourceChoice
            && a.family == b.family && a.familyBack == b.familyBack
            && a.subtitleOffsetMs == b.subtitleOffsetMs && a.cleanedToggle?.on == b.cleanedToggle?.on
            && a.cleanedToggle?.target == b.cleanedToggle?.target && a.dialogue == b.dialogue
    }

    /// The streaming menus (from `PlayResponse`). Subtitle row −1 is «Выключены».
    /// `dataSaver`: «Экономия трафика» plays at 480p whatever `quality` says: that row is ticked and says so,
    /// the taller ones are not offered (the choice itself is kept for when the saver goes off).
    init(audio: [AudioTrack], audioIndex: Int, subtitles: [SubTrack], subIndex: Int, quality: String, qualityInfo: QualityInfo?,
         dataSaver: Bool = false, dialogue: PlayDialogue? = nil) {
        self.dialogue = dialogue
        // a cleaned voice-over whose own track is listed: the switch, not a row
        func paired(_ t: AudioTrack) -> Bool { t.isCleaned && audio.contains { $0.index == t.cleanedFrom && !$0.isCleaned } }
        func twin(of base: Int) -> AudioTrack? { audio.first { $0.isCleaned && $0.cleanedFrom == base } }
        let current = audio.first { $0.index == audioIndex }
        let cleanedOn = current.map(paired) ?? false
        let base = cleanedOn ? (current?.cleanedFrom ?? audioIndex) : audioIndex
        let ordered = Self.menuOrder(audio).filter { !paired($0.1) }
        // a row: its own track, or with the switch on its cleaned version where it has one
        let id = { (t: AudioTrack) in cleanedOn ? (twin(of: t.index)?.index ?? t.index) : t.index }
        let rows = ordered.map { i, t in
            let l = TrackLabels.audio(t, position: i)
            return Row(id: id(t), title: l.title, detail: l.detail, checked: t.index == base, accessibilityLabel: l.aria)
        }
        if let t = twin(of: base) {
            self.cleanedToggle = (on: cleanedOn, target: cleanedOn ? base : t.index)
        }
        self.audio = rows.count > 1 || self.cleanedToggle != nil || dialogue != nil ? rows : []
        self.audioSections = Self.sections(ordered, audioIndex: base, rows: self.audio, id: id)
        self.subtitles = [Row(id: -1, title: L10n.subtitlesOff, detail: "", checked: subIndex < 0)]
            + subtitles.enumerated().map { i, s in
                let l = TrackLabels.subtitle(s, position: i)
                return Row(id: s.index, title: l.title, detail: l.detail, checked: s.index == subIndex, disabled: !s.burnIn && s.url == nil)
            }
        self.qualities = TrackLabels.qualities.map { q in
            if dataSaver {
                let on = q == DataSaver.quality
                return QualityRow(id: q, title: TrackLabels.qualityName(q), detail: on ? L10n.dataSaverUpTo : nil, checked: on, disabled: !on)
            }
            return QualityRow(id: q, title: TrackLabels.qualityName(q),
                              detail: q == "auto" ? TrackLabels.autoDetail(qualityInfo) : q == "original" ? L10n.qualityOriginalDetail : nil,
                              checked: q == quality)
        }
        local = false
    }

    /// The menu's order of the tracks, each with its position in the list
    /// (its label's fallback): a cleaned voice-over right under the track
    /// it was made from (`cleanedFrom`), the rest as the file lists them.
    static func menuOrder(_ audio: [AudioTrack]) -> [(Int, AudioTrack)] {
        let all = Array(audio.enumerated())
        func placed(_ t: AudioTrack) -> Bool {
            t.isCleaned && audio.contains { $0.index == t.cleanedFrom && !$0.isCleaned }
        }
        var out: [(Int, AudioTrack)] = []
        for (i, t) in all where !placed(t) {
            out.append((i, t))
            if !t.isCleaned { out += all.filter { placed($0.1) && $0.1.cleanedFrom == t.index } }
        }
        return out
    }

    /// One «Аудио» section, or with two languages or more a section per
    /// language in the order the file lists them (an audio file beside the
    /// video sits with its language like the file's own tracks).
    private static func sections(_ audio: [(Int, AudioTrack)], audioIndex: Int, rows: [Row], id: (AudioTrack) -> Int) -> [AudioSection] {
        guard !rows.isEmpty else { return [] }
        var order: [String] = []
        var byLang: [String: [(Int, AudioTrack)]] = [:]
        for (i, t) in audio {
            let k = TrackLabels.langKey(t.lang)
            if byLang[k] == nil { order.append(k) }
            byLang[k, default: []].append((i, t))
        }
        guard order.count >= 2 else { return [AudioSection(id: "audio", title: L10n.audioHeading, rows: rows)] }
        return order.map { k in
            let tracks = byLang[k] ?? []
            let name = tracks.first.map { TrackLabels.languageName($0.1.lang) } ?? ""
            return AudioSection(id: "audio-" + k, title: name.isEmpty ? L10n.audioHeading : L10n.audioLanguageHeading(name),
                                rows: tracks.map { i, t in
                                    let l = TrackLabels.audioInLanguage(t, position: i)
                                    return Row(id: id(t), title: l.title, detail: l.detail, checked: t.index == audioIndex, accessibilityLabel: l.aria)
                                })
        }
    }

    /// A saved copy: its subtitle and audio options by name (AVMediaSelection).
    init(localSubtitles: [String], subIndex: Int, localAudio: [String] = [], audioIndex: Int = -1) {
        audio = localAudio.count > 1
            ? localAudio.enumerated().map { i, name in Row(id: i, title: name.isEmpty ? L10n.trackN(i + 1) : name, detail: "", checked: i == audioIndex) }
            : []
        audioSections = audio.isEmpty ? [] : [AudioSection(id: "audio", title: L10n.audioHeading, rows: audio)]
        subtitles = [Row(id: -1, title: L10n.subtitlesOff, detail: "", checked: subIndex < 0)]
            + localSubtitles.enumerated().map { i, name in Row(id: i, title: name, detail: "", checked: i == subIndex) }
        qualities = []
        local = true
    }

    /// Nothing to choose (before the play answer, snapshots).
    static let none = TracksModel(localSubtitles: [], subIndex: -1)

    /// An addon's stream: the qualities it offers, by its own names, in place of the core's
    /// (nil: none to choose, no quality rows).
    func withStreamQuality(_ info: StreamQuality?) -> TracksModel {
        var m = self
        m.qualities = (info?.options ?? []).map { QualityRow(id: $0, title: $0, detail: nil, checked: $0 == info?.current) }
        return m
    }

    /// With «Семья»: the profiles' places (empty: none) and the way back from a jump.
    func withFamily(_ rows: [FamilyRow], back: String?) -> TracksModel {
        var m = self
        m.family = rows
        m.familyBack = rows.isEmpty ? nil : back
        return m
    }

    /// With «Озвучка и источник…» (the stream's way has a choice of its own).
    func withSourceChoice(_ on: Bool) -> TracksModel {
        var m = self
        m.hasSourceChoice = on
        return m
    }

    /// With the «Пропускать сам» rows (nil: the file has no segments).
    func withAutoSkip(_ autoSkip: AutoSkip?) -> TracksModel {
        var m = self
        m.autoSkip = autoSkip
        return m
    }

    var hasAutoSkip: Bool { autoSkip != nil }

    /// With the «Субтитры раньше / позже» rows (nil: none).
    func withSubtitleOffset(_ ms: Int?) -> TracksModel {
        var m = self
        m.subtitleOffsetMs = ms
        return m
    }

    /// «Выключены» alone is no choice.
    var hasSubtitles: Bool { subtitles.count > 1 }
}

/// The player's «…» (the TV app): a short system menu of categories — «Субтитры»,
/// «Аудио», «Качество», «Семья», «Пропускать сам» — each a submenu with the
/// chosen row ticked; an addon's stream adds «Озвучка и источник…». A system menu, so it draws in Liquid Glass, follows
/// Reduce Transparency and never clips. Speed is not offered: the video
/// player has no rate control. With nothing to choose there is no button.
///
/// Equatable on the model alone: the chrome re-renders on every time tick,
/// and a menu whose content is rebuilt while it is open flickers.
struct PlayerMoreMenu: View, Equatable {
    struct Actions {
        var audio: (Int) -> Void = { _ in }
        /// «Усиление диалогов» on or off.
        var dialogue: (Bool) -> Void = { _ in }
        var subtitle: (Int) -> Void = { _ in }
        var quality: (String) -> Void = { _ in }
        /// «Озвучка и источник…»: the way's step-by-step choice, over the player.
        var source: () -> Void = {}
        /// «Пропускать сам»: the recap, the intro or the credits on or off.
        var autoSkip: (PlaySegment.Kind, Bool) -> Void = { _, _ in }
        /// «Субтитры раньше / позже»: the new offset, ms.
        var subtitleOffset: (Int) -> Void = { _ in }
        /// «Семья»: look at that profile's place (its id), and «Вернуться к …».
        var family: (Int64) -> Void = { _ in }
        var familyBack: () -> Void = {}
        /// The menu opened (true) or closed: the chrome stays up meanwhile.
        var presented: (Bool) -> Void = { _ in }
    }

    var model: TracksModel
    /// «Авто · 720p»; nil leaves quality out (a saved copy).
    var qualityLabel: String?
    /// The controls show: when they do not, the button is not in the tree (its place stays).
    var shown = true
    var actions: Actions

    static func == (a: PlayerMoreMenu, b: PlayerMoreMenu) -> Bool {
        a.model == b.model && a.qualityLabel == b.qualityLabel && a.shown == b.shown
    }

    private var showsQuality: Bool { qualityLabel != nil && !model.qualities.isEmpty }

    /// Whether the menu has anything in it. A stream that lists no tracks
    /// has nothing to choose: its «…» is not drawn (a dead button looked
    /// alive, and the tap on it only hid the controls).
    var hasChoices: Bool { model.hasSubtitles || !model.audio.isEmpty || model.dialogue != nil || showsQuality || model.hasAutoSkip || model.hasSourceChoice || !model.family.isEmpty }

    var body: some View {
        if hasChoices && shown {
            menu.transition(.opacity)
        } else {
            // nothing to choose: no button (a dead one took the tap, and the controls hid under
            // it), but its place stays, so the title does not re-wrap when the choices arrive
            Color.clear
                .frame(width: Tokens.Control.minHit, height: Tokens.Control.minHit)
                .accessibilityHidden(true)
        }
    }

    private var menu: some View {
        Menu {
            Group {
                // a row per category, each a system submenu (the TV app)
                if model.hasSubtitles || model.subtitleOffsetMs != nil {
                    category(L10n.subtitlesHeading, "captions.bubble", detail: model.subtitles.first(where: \.checked)?.title, id: "player-menu-subtitles") {
                        if model.hasSubtitles {
                            Section {
                                ForEach(model.subtitles) { row in item(row) { actions.subtitle(row.id) } }
                            }
                        }
                        if let ms = model.subtitleOffsetMs {
                            offsetSection(ms)
                        }
                    }
                }
                if !model.audioSections.isEmpty || model.cleanedToggle != nil || model.dialogue != nil {
                    category(L10n.audioHeading, "waveform", detail: model.audio.first(where: \.checked)?.title, id: "player-menu-audio") {
                        ForEach(model.audioSections) { section in
                            if model.audioSections.count > 1 {
                                Section(section.title) { audioRows(section) }
                            } else {
                                // one section: its «Аудио» heading would repeat the submenu's
                                Section { audioRows(section) }
                            }
                        }
                        if model.cleanedToggle != nil || model.dialogue != nil {
                            Section {
                                // «Очищенный перевод»: the chosen voice-over without the original speech under it
                                if let c = model.cleanedToggle {
                                    Toggle(L10n.cleanedToggle, isOn: Binding(get: { c.on }, set: { _ in actions.audio(c.target) }))
                                }
                                if let d = model.dialogue { dialogueRow(d) }
                            }
                        }
                    }
                }
                if showsQuality {
                    category(L10n.quality, "dial.high", detail: qualityLabel, id: "player-menu-quality") {
                        ForEach(model.qualities) { q in
                            item(TracksModel.Row(id: 0, title: q.title, detail: q.detail ?? "", checked: q.checked, disabled: q.disabled)) { actions.quality(q.id) }
                        }
                    }
                }
                if !model.family.isEmpty {
                    category(L10n.familyTitle, "person.2", detail: nil, id: "player-menu-family") { familySection }
                }
                if model.hasAutoSkip {
                    category(L10n.autoSkip, "forward.end", detail: nil, id: "player-menu-autoskip") {
                        if let a = model.autoSkip {
                            autoSkipRow(L10n.autoSkipRecap, on: a.recap, kind: .recap)
                            autoSkipRow(L10n.autoSkipIntro, on: a.intro, kind: .intro)
                            autoSkipRow(L10n.autoSkipCredits, on: a.credits, kind: .credits)
                        }
                    }
                }
                if model.hasSourceChoice {
                    // another voice-over or source of the same title: the way's own sheet, then on from here
                    Section {
                        Button { actions.source() } label: { Label(L10n.waySourceChoice, systemImage: "list.bullet") }
                            .accessibilityIdentifier("player-source")
                    }
                }
            }
            .onAppear { actions.presented(true) }
            .onDisappear { actions.presented(false) }
        } label: {
            Image(systemName: "ellipsis")
                .font(Tokens.Typography.pageSubtitle.weight(.semibold))
                .foregroundStyle(Tokens.Colors.onMedia)
                .iconGlyph()
        }
        .mediaButtonStyle(.circle)
        // the TV app's category icons are white, not the accent
        .tint(Tokens.Colors.onMedia)
        .menuIndicator(.hidden)
        .menuOrder(.fixed)
        .fixedSize()
        .accessibilityLabel(L10n.more)
        .accessibilityValue([model.subtitles.first(where: \.checked)?.title, qualityLabel].compactMap { $0 }.joined(separator: ", "))
        .accessibilityIdentifier("player-more")
    }

    /// «Семья»: each profile's place in this video (a tap goes there; what this profile has
    /// watched stays as it was until playback goes on from there), then the way back.
    private var familySection: some View {
        Section {
            ForEach(model.family) { row in
                Button { actions.family(row.id) } label: {
                    Text(row.name)
                    Text(row.place)
                }
                .accessibilityIdentifier("player-family-\(row.id)")
            }
            if let back = model.familyBack {
                Button { actions.familyBack() } label: { Label(L10n.familyBackTo(back), systemImage: "arrow.uturn.backward") }
                    .accessibilityIdentifier("player-family-back")
            }
        }
    }

    private func audioRows(_ section: TracksModel.AudioSection) -> some View {
        ForEach(section.rows) { row in item(row) { actions.audio(row.id) } }
    }

    /// «Усиление диалогов»; «Готовится» under it while the server makes it.
    private func dialogueRow(_ d: PlayDialogue) -> some View {
        Toggle(isOn: Binding(get: { d.on }, set: { actions.dialogue($0) })) {
            Text(L10n.dialogueToggle)
            if d.isPreparing { Text(L10n.dialoguePreparing) }
        }
    }

    /// A top-level row: icon, title, the current choice under it, and a chevron
    /// into its own system submenu.
    private func category<Content: View>(_ title: String, _ icon: String, detail: String?, id: String,
                                         @ViewBuilder content: () -> Content) -> some View {
        Menu {
            content()
        } label: {
            Label(title, systemImage: icon)
            if let detail, !detail.isEmpty { Text(detail) }
        }
        .accessibilityIdentifier(id)
    }

    /// «Субтитры раньше / позже»: the value in the heading, then «Раньше»,
    /// «Позже» and the reset; a press keeps the menu open for the next one.
    private func offsetSection(_ ms: Int) -> some View {
        let step = TrackPicker.offsetStepMs
        return Section(L10n.subtitleOffsetHeading(ms)) {
            Button { actions.subtitleOffset(ms - step) } label: { Label(L10n.lyricsEarlier, systemImage: "chevron.backward") }
                .accessibilityLabel(L10n.subtitlesEarlierAria(step))
                .keepsMenuOpen()
            Button { actions.subtitleOffset(ms + step) } label: { Label(L10n.lyricsLater, systemImage: "chevron.forward") }
                .accessibilityLabel(L10n.subtitlesLaterAria(step))
                .keepsMenuOpen()
            if ms != 0 {
                Button { actions.subtitleOffset(0) } label: { Label(L10n.subtitleOffsetReset, systemImage: "arrow.counterclockwise") }
                    .keepsMenuOpen()
            }
        }
    }

    /// A «Пропускать сам» row: ticked when that kind is skipped by itself.
    private func autoSkipRow(_ title: String, on: Bool, kind: PlaySegment.Kind) -> some View {
        Toggle(title, isOn: Binding(get: { on }, set: { actions.autoSkip(kind, $0) }))
    }

    /// A row: the system checkmark, the title and its detail line.
    private func item(_ row: TracksModel.Row, action: @escaping () -> Void) -> some View {
        Toggle(isOn: Binding(get: { row.checked }, set: { _ in if !row.checked { action() } })) {
            // no icon: the system menu tints it with the accent and drops the
            // detail line; a cleaned voice-over says «Очищено» in its detail
            Text(row.title)
            if !row.detail.isEmpty { Text(row.detail) }
        }
        .disabled(row.disabled)
        .rowAccessibility(row.accessibilityLabel)
    }
}

private extension View {
    /// What VoiceOver reads for a row that says more than its text (nil: its text).
    @ViewBuilder func rowAccessibility(_ label: String?) -> some View {
        if let label { accessibilityLabel(Text(label)) } else { self }
    }

    /// A press leaves the menu open for the next one (iOS; a Mac menu closes).
    @ViewBuilder func keepsMenuOpen() -> some View {
        #if os(iOS)
        menuActionDismissBehavior(.disabled)
        #else
        self
        #endif
    }
}
