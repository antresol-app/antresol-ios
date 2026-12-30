import SwiftUI
import Testing
import VaultCore
@testable import VaultUI

/// «ТВ»: a channel card (the logo tile: snapshots draw no remote image),
/// a section's row and the live player's chrome, on the captured channels.
@MainActor
@Suite(.serialized) struct TVSnapshotTests {
    private func channels() throws -> [Channel] {
        try APIClient.decoder.decode(ChannelList.self, from: FakeServer.capture("channels")).channels
    }

    /// The programme a third of the way through.
    private func now(_ c: Channel) -> Date {
        guard let p = c.now else { return Date() }
        return p.start.addingTimeInterval(p.end.timeIntervalSince(p.start) / 3)
    }

    /// The one numbered list: rows with the still (snapshots draw the
    /// placeholder), the programme, progress with «до …» and «Далее …»; the
    /// last channel tinted, a favourite starred.
    @Test func channelList() throws {
        let all = Channels.sorted(try channels())
        let view = VStack(alignment: .leading, spacing: Tokens.Spacing.s3) {
            ForEach(all) { c in
                ChannelListRow(channel: c, now: now(c), isLast: c.id == 3)
                    .padding(.horizontal, Tokens.Spacing.s4)
                    .background(c.id == 3 ? Tokens.Colors.fill4 : Tokens.Colors.bg)
            }
        }
        .padding(.vertical, 16)
        .background(Tokens.Colors.bg)
        try SnapshotSupport.snapshot("channel-list", view, width: 390)
    }

    /// A logo falls back to the guide icon, then to the initials: a row never
    /// shows an empty box (no picture: no still).
    @Test func logoFallsBackToTheGuideIconThenInitials() throws {
        #expect(ChannelLogo.sources("/a.png", "https://x/b.png") == ["/a.png", "https://x/b.png"])
        #expect(ChannelLogo.sources(nil, "https://x/b.png") == ["https://x/b.png"])
        #expect(ChannelLogo.sources("", nil).isEmpty)
        #expect(ChannelLogo.sources("/a.png", "/a.png") == ["/a.png"])
        // a channel without either: its initials in the box, and the row draws
        let bare = Channel(id: 1, number: 7, name: "Первый канал HD", category: "")
        let view = ChannelListRow(channel: bare, now: Date()).padding(.horizontal, Tokens.Spacing.s4)
        try SnapshotSupport.snapshot("channel-row-initials", view, width: 390)
    }

    /// A kid is not told to wait for films: the channels are the adults' to add.
    @Test func emptyTabForAKid() {
        #expect(TVHomeText.emptyMessage(isKid: true) == "Попросите взрослого добавить каналы.")
        #expect(TVHomeText.emptyMessage(isKid: false) == L10n.tvEmptyHint)
    }

    /// The upright picture's controls say nothing the info under the picture says
    /// (LIVE, the times): with and without a programme they draw the same.
    @Test func uprightControlsRepeatNothing() throws {
        let channel = try #require(try channels().first { $0.now != nil })
        func image(_ program: ChannelProgram?, behind: Bool) throws -> [UInt8] {
            var state = LiveChromeState(channel: channel, program: program, next: nil, now: now(channel), canZap: true)
            state.behindLive = behind
            let view = LiveVideoControls(state: state, actions: .init(), playing: true, transport: true, togglePlay: {}) { Color.clear }
                .frame(height: 219).background(Color.black)
            return SnapshotSupport.rgba(try SnapshotSupport.render(view, width: 390, scale: 1))
        }
        #expect(try image(channel.now, behind: false) == image(nil, behind: true))
    }

    @Test func liveChrome() throws {
        let channel = try #require(try channels().first { $0.now?.subtitle != nil })
        let state = LiveChromeState(channel: channel, program: channel.now, next: channel.next, now: now(channel), canZap: true,
                                    canPictureInPicture: true, audio: channel.now?.audio, subtitles: channel.now?.subtitles,
                                    audioSelected: channel.now?.audio?.first)
        let view = LiveChrome(state: state, actions: .init()) { Color.clear }
            .frame(height: 600)
            .background(Color.black)
        try SnapshotSupport.snapshot("live-chrome", view, width: 1000, scale: 1)
    }

    /// The chrome with the channel guide at the leading side.
    @Test func liveGuide() throws {
        let all = Channels.sorted(try channels())
        let section = (channels: Array(all.prefix(4)), id: 0)
        let channel = section.channels[0]
        let state = LiveChromeState(channel: channel, program: channel.now, next: channel.next, now: now(channel), canZap: true,
                                    guide: section.channels, canPictureInPicture: true)
        // a renderer draws no scroll view: the guide's rows stand in the panel
        let view = LiveChrome(state: state, guide: true, actions: .init()) { Color.clear }
            .frame(height: 600)
            .background(Color.black)
        try SnapshotSupport.snapshot("live-guide", view, width: 1000, scale: 1)
    }
}
