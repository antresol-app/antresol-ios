import SwiftUI
import Testing
import VaultCore
@testable import VaultUI

/// The player chrome on black, without an AVPlayerLayer (ImageRenderer
/// cannot draw one) and with a plain AirPlay glyph in place of the route
/// picker (a platform view).
@MainActor
@Suite(.serialized) struct PlayerSnapshotTests {
    private func state(fullScreenButton: Bool) -> PlayerChromeState {
        PlayerChromeState(title: "Fixture Two", subtitle: "2021", time: 754, total: 6021, reachableEnd: 1300, playing: true,
                          waiting: false, partLabel: "Часть 1 из 2", qualityLabel: "Авто", canPictureInPicture: true,
                          showsFullScreen: fullScreenButton, isFullScreen: false, tracks: TracksModel(audio: [AudioTrack(index: 1, codec: "eac3", lang: "rus", title: "Дубляж", channels: 6), AudioTrack(index: 2, codec: "aac", lang: "eng", title: "", channels: 2)], audioIndex: 1, subtitles: [SubTrack(index: 3, codec: "subrip", lang: "rus", title: "", url: "/s.vtt")], subIndex: -1, quality: "auto", qualityInfo: nil))
    }

    private var airplayStandIn: some View {
        Image(systemName: "airplayvideo").font(.title3).foregroundStyle(Tokens.Colors.label)
    }

    @Test func chromePhone() throws {
        let view = PlayerChrome(state: state(fullScreenButton: false), actions: .init()) { airplayStandIn }
            .frame(height: 760)
            .background(Color.black)
        try SnapshotSupport.snapshot("player-chrome", view, width: 390)
    }

    @Test func chromeMac() throws {
        let view = PlayerChrome(state: state(fullScreenButton: true), actions: .init()) { airplayStandIn }
            .frame(height: 600)
            .background(Color.black)
        try SnapshotSupport.snapshot("player-chrome-mac", view, width: 1000, scale: 1)
    }

    /// «Продолжить на TV» beside AirPlay (icon A, the player's glyph size), on a phone.
    @Test func chromeWithSendToTV() throws {
        let view = PlayerChrome(state: state(fullScreenButton: false), actions: .init(sendToTV: {})) { airplayStandIn }
            .frame(height: 760)
            .background(Color.black)
        try SnapshotSupport.snapshot("player-chrome-send-to-tv", view, width: 390)
        // the glyph fills the same box as the symbols beside it
        let glyph = SendToTVGlyph().path(in: CGRect(x: 0, y: 0, width: Tokens.Control.iconGlyph, height: Tokens.Control.iconGlyph))
        #expect(glyph.boundingRect.width / Tokens.Control.iconGlyph > 0.75, "icon A spans 19 of 24")
        #expect(L10n.continueOnTV == "Продолжить на TV")
    }

    /// «Куда отправить» with two TVs, in the server's order.
    @Test func sendToTVPicker() throws {
        let tvs = [SendToTVTests.tv("k1", "Living Room"), SendToTVTests.tv("k2", "Bedroom")]
        // ImageRenderer draws no navigation bar: the sheet's title over its rows
        let view = VStack(spacing: Tokens.Spacing.s2) {
            Text(L10n.sendToTitle).font(Tokens.Typography.subsection).foregroundStyle(Tokens.Colors.label)
            SendToTVList(targets: tvs) { _ in }
        }
        .padding(.top, Tokens.Spacing.s4)
        try SnapshotSupport.snapshot("player-send-to-tv-picker", view, width: 390)
    }

    /// «Пропустить вступление», the note of an automatic skip, «Следующая
    /// серия» half filled beside «Смотреть титры», «Пропустить титры».
    @Test func skipPills() throws {
        let view = VStack(alignment: .trailing, spacing: Tokens.Spacing.s6) {
            SkipPills(pill: .skip(.intro, to: 100))
            SkipPills(pill: .skip(.recap, to: 40), note: SkipNote(kind: .recap, back: 0, shownAt: Date()))
            SkipPills(pill: .next(fill: 0.5))
            SkipPills(pill: .next(fill: nil))
            SkipPills(pill: .skipCredits(to: 1300, endsFile: true))
        }
        .padding(Tokens.Spacing.s5)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .background(Color(white: 0.3))
        try SnapshotSupport.snapshot("player-skip-pills", view, width: 390)
        #expect(SkipPills.label(.skip(.recap, to: 40)) == "Пропустить пересказ")
        #expect(SkipPills.label(.next(fill: 0)) == "Следующая серия")
        #expect(SkipPills.label(.skipCredits(to: 0, endsFile: false)) == "Пропустить титры")
    }

    @Test func subtitlesClearTheMeasuredPanel() {
        // measured: the panel's height and the gap; before that the estimate
        #expect(SubtitleOverlay.liftedInset(panel: 190, pills: false) == 190 + SubtitleOverlay.gap)
        #expect(SubtitleOverlay.liftedInset(panel: 0, pills: true) == SubtitleOverlay.liftedInset(pills: true))
        // portrait with the controls up: the lines go over a tall panel, not into it
        let place = SubtitleOverlay.placement(size: CGSize(width: 393, height: 759), insets: EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0),
                                              video: CGSize(width: 1920, height: 800), lifted: true, liftedInset: 400)
        #expect(place.top == nil && place.bottom == 400)
    }

    @Test func tracks() throws {
        let audio = [AudioTrack(index: 1, codec: "eac3", lang: "rus", title: "", channels: 6, default: true),
                     AudioTrack(index: 2, codec: "aac", lang: "eng", title: "Commentary", channels: 2)]
        let subs = [SubTrack(index: 3, codec: "subrip", lang: "rus", title: "", url: "/api/subs/3/3.vtt"),
                    SubTrack(index: 4, codec: "subrip", lang: "eng", title: "", forced: true, url: "/api/subs/3/4.vtt"),
                    SubTrack(index: 5, codec: "hdmv_pgs_subtitle", lang: "eng", title: "", burnIn: true)]
        let model = TracksModel(audio: audio, audioIndex: 1, subtitles: subs, subIndex: 3, quality: "auto",
                                qualityInfo: QualityInfo(selected: "auto", applied: "720", remote: true))
        #expect(model.hasSubtitles && model.subtitles.contains { $0.checked && $0.id >= 0 })
        #expect(model.audio.first?.detail == "5.1")
        #expect(model.subtitles.first { $0.id == 5 }?.disabled == false)
        #expect(model.qualities.first?.detail == "Вне дома — до 720p")
    }

    @Test func externalPlayback() throws {
        let view = ExternalPlaybackPlaceholder(routeName: "Apple TV")
            .frame(height: 110)
        try SnapshotSupport.snapshot("external-playback", view, width: 390)
        #expect(L10n.playingOn("Apple TV") == "Воспроизводится на Apple TV")
    }
}
