import Foundation
import MediaPlayer
import Testing
import VaultCore
@testable import VaultUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

@MainActor
@Suite(.serialized, .mediaCenter) struct NowPlayingTests {
    private let base = AudioPlayerTests()

    @Test func speedLabels() {
        #expect(L10n.rateLabel(0.75) == "0,75×")
        #expect(L10n.rateLabel(1) == "1×")
        #expect(L10n.rateLabel(1.25) == "1,25×")
        #expect(L10n.rateLabel(3) == "3×")
        // the picker's circles: one decimal at most, «×» on the chosen one only
        #expect(SpeedSteps.all.allSatisfy { SpeedPicker.circleText($0, chosen: false).count <= 3 })
        #expect(SpeedPicker.circleText(1.3, chosen: true) == "1,3×")
        #expect(SpeedPicker.circleText(0.8, chosen: false) == "0,8")
    }

    @Test func chapterLengths() {
        #expect(L10n.shortDuration(20) == "1 мин")
        #expect(L10n.shortDuration(7_560) == "2 ч 6 мин")
    }

    @Test func sleepLabels() {
        #expect(SleepOption.all.map(L10n.sleepLabel) == ["До конца главы", "1 час", "45 минут", "30 минут", "15 минут", "10 минут", "5 минут", "Выкл."])
    }

    @Test func nowPlayingBookCommands() async throws {
        let server = FakeServer()
        let m = try await base.signedIn(server)
        server.route("PUT /api/progress/30", status: 204, body: Data())
        let engine = FakeAudioEngine()
        let p = base.player(m, engine)
        try await base.playBook(m, server, fromMs: 60_000)
        engine.becomeReady()
        // the real centers (suites that drive players hold `.mediaCenter`)
        let center = MPRemoteCommandCenter.shared()
        #expect(center.skipBackwardCommand.preferredIntervals.map(\.doubleValue) == [15])
        #expect(center.skipForwardCommand.preferredIntervals.map(\.doubleValue) == [30])
        #expect(center.changePlaybackRateCommand.supportedPlaybackRates.map(\.doubleValue) == SpeedSteps.all)
        for c in [center.skipBackwardCommand, center.skipForwardCommand, center.changePlaybackRateCommand, center.nextTrackCommand,
                  center.previousTrackCommand, center.playCommand, center.pauseCommand, center.changePlaybackPositionCommand] as [MPRemoteCommand] {
            #expect(c.isEnabled, "\(c)")
        }
        // the bridge's snapshot is what the center holds
        let commands = p.nowPlaying.commands
        #expect(commands.skipBackward == [15])
        #expect(commands.skipForward == [30])
        #expect(commands.enabled.isSuperset(of: ["skipBackward", "skipForward", "changePlaybackRate", "nextTrack", "previousTrack"]))
        #expect(commands.rates == SpeedSteps.all)
        // next/previous track move between chapters
        p.nowPlaying.handle(.nextTrack)
        await p.settle()
        #expect(p.time == 1800)
        p.nowPlaying.handle(.skipForward(30))
        await p.settle()
        #expect(p.time == 1830)
        p.nowPlaying.handle(.previousTrack) // 30 s into «Two»: back to its start
        await p.settle()
        #expect(p.time == 1800)
        p.nowPlaying.handle(.skipBackward(15))
        await p.settle()
        #expect(p.time == 1785)
        p.nowPlaying.handle(.changeRate(2))
        #expect(p.rate == 2)
        let info = try #require(p.nowPlaying.last)
        #expect(info.defaultRate == 2)
        #expect(info.title == "Book")
        let published = try #require(MPNowPlayingInfoCenter.default().nowPlayingInfo)
        #expect(published[MPMediaItemPropertyTitle] as? String == "Book")
        #expect(published[MPNowPlayingInfoPropertyDefaultPlaybackRate] as? Double == 2)
        #expect(published[MPMediaItemPropertyPlaybackDuration] as? Double == 5400)
        // music: no skips, no rate
        await base.play(m, try base.album())
        let music = p.nowPlaying.commands
        #expect(music.enabled.isDisjoint(with: ["skipBackward", "skipForward", "changePlaybackRate"]))
        #expect(music.enabled.isSuperset(of: ["nextTrack", "previousTrack", "changePlaybackPosition"]))
        #expect(!center.skipBackwardCommand.isEnabled)
        #expect(!center.skipForwardCommand.isEnabled)
        #expect(!center.changePlaybackRateCommand.isEnabled)
        #expect(center.nextTrackCommand.isEnabled)
        p.stop()
    }

    @Test func nowPlayingUsesLocalCover() async throws {
        let server = FakeServer()
        let m = try await base.signedIn(server)
        let api = try #require(m.api)
        let file = FileManager.default.temporaryDirectory.appending(path: "cover-\(UUID().uuidString).png")
        try Self.png().write(to: file)
        let saved = SavedAudio(covers: ["album:9": file])
        let local = await NowPlayingBridge.coverSource(key: "album:9", ref: "/api/images/local/9/poster", local: saved, api: api)
        #expect(local == .local(file))
        let remote = await NowPlayingBridge.coverSource(key: "album:9", ref: "/api/images/local/9/poster", local: NoLocalMedia(), api: api)
        // the lock screen asks the server for the step of the artwork's size, not the original
        #expect(remote == .remote(URL(string: "\(server.base)/api/images/local/9/poster?w=1280")!))
        // a row in the car asks for its own small step
        let row = await NowPlayingBridge.coverSource(key: "album:9", ref: "/api/images/local/9/poster", local: NoLocalMedia(), api: api, pixels: 132)
        #expect(row == .remote(URL(string: "\(server.base)/api/images/local/9/poster?w=160")!))
        let none = await NowPlayingBridge.coverSource(key: "album:9", ref: nil, local: NoLocalMedia(), api: api)
        #expect(none == .none)
        // the local file is read, the server is not asked
        server.route("GET /api/images/local/9/poster", body: try Self.png())
        let image = await NowPlayingBridge.loadCover(.local(file), api: api)
        #expect(image != nil)
        #expect(!server.requests.contains { $0.path.hasPrefix("/api/images/") })
        #expect(await NowPlayingBridge.loadCover(remote, api: api) != nil)
        #expect(server.requests.contains { $0.path == "/api/images/local/9/poster" })
        // a large cover is decoded at the artwork's size, not its own (400 × 600 here)
        let page = try #require(DemoData.directory?.appending(path: "comics/page-0.jpg"))
        let small = try #require(await NowPlayingBridge.loadCover(.local(page), api: api, pixels: 120))
        #expect(max(small.size.width, small.size.height) == 120)
        let whole = try #require(await NowPlayingBridge.loadCover(.local(page), api: api))
        #expect(max(whole.size.width, whole.size.height) == 600)
    }

    @Test func artworkOffMain() async throws {
        let image = try #require(Self.image())
        let artwork = NowPlayingBridge.artwork(image)
        let ok = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            DispatchQueue.global().async {
                let drawn = artwork.image(at: CGSize(width: 32, height: 32))
                c.resume(returning: drawn != nil)
            }
        }
        #expect(ok)
    }

    // MARK: AirPlay

    @Test func routeStyleAudioPrefersSpeakers() {
        #expect(RouteStyle.audio.prioritizesVideoDevices == false)
        #expect(RouteStyle.video.prioritizesVideoDevices == true)
    }

    @Test func audioSessionPlanLongForm() {
        #expect(AudioSessionConfig.plan(spoken: false) == AudioSessionPlan(mode: .normal, longForm: true))
        #expect(AudioSessionConfig.plan(spoken: true) == AudioSessionPlan(mode: .spokenAudio, longForm: true))
        #expect(AudioSessionConfig.videoPlan == AudioSessionPlan(mode: .moviePlayback, longForm: false))
    }

    /// «Смотреть вместе»: the film and the voice share `.playAndRecord` in the media mode (`.default`: the call modes
    /// turn the loudspeaker down and put Bluetooth headphones in the call profile), the film out of the loudspeaker,
    /// over A2DP to headphones, never mixed with other apps; the video's own plan has no options and no microphone.
    @Test func audioSessionPlanForTheVoice() {
        let plan = AudioSessionConfig.voicePlan
        #expect(plan.mode == .normal && plan.recording && !plan.longForm)
        #expect(plan.options == [.allowBluetoothA2DP, .defaultToSpeaker, .bluetoothHighQualityRecording])
        #expect(AudioSessionConfig.videoPlan.options.isEmpty && !AudioSessionConfig.videoPlan.recording)
        #expect(AudioSessionConfig.plan(spoken: true).options.isEmpty)
    }

    /// The call mode is the fallback only where the film would reach the microphone and the system cannot take it
    /// out: from the phone's own speaker or earpiece without echo-cancelled input. Headphones need neither.
    @Test func theCallModeIsOnlyTheFallbackForABuiltInSpeakerWithoutEchoCancelledInput() {
        func mode(_ cancels: Bool, _ builtIn: Bool) -> AudioSessionPlan.Mode {
            AudioSessionConfig.plan(voiceEchoCancelled: cancels, outputIsBuiltIn: builtIn).mode
        }
        #expect(mode(true, true) == .normal, "the system cancels the film out of the microphone")
        #expect(mode(true, false) == .normal)
        #expect(mode(false, false) == .normal, "headphones: nothing to cancel, and they stay on A2DP")
        #expect(mode(false, true) == .voiceChat)
        let fallback = AudioSessionConfig.plan(voiceEchoCancelled: false, outputIsBuiltIn: true)
        #expect(fallback.recording && !fallback.longForm && fallback.options == [.allowBluetoothA2DP, .defaultToSpeaker])
    }

    /// AirPods that can record at full bandwidth do it over A2DP with their own microphone (iOS 26
    /// `.bluetoothHighQualityRecording`), never through the call profile (no HFP in any plan), and only in the
    /// media mode, the one the option is valid in; the system ignores it on a route that cannot. A plan without the
    /// microphone, or in the call mode, has none of it, and the fallback drops it.
    @Test func theBluetoothMicrophoneIsAskedForOnlyInTheMediaMode() {
        func hq(_ cancels: Bool, _ builtIn: Bool) -> Bool {
            AudioSessionConfig.plan(voiceEchoCancelled: cancels, outputIsBuiltIn: builtIn).options.contains(.bluetoothHighQualityRecording)
        }
        #expect(hq(false, false), "AirPods or other Bluetooth output, nothing to cancel")
        #expect(hq(true, true), "the phone's speaker with the system's echo cancelling: the option is ignored without a Bluetooth route")
        #expect(!hq(false, true), "the call mode: the option is only valid in the media mode")
        #expect(!AudioSessionConfig.videoPlan.options.contains(.bluetoothHighQualityRecording))
        #expect(!AudioSessionConfig.plan(spoken: false).options.contains(.bluetoothHighQualityRecording))
        // asked for without a microphone or in another mode, it is not kept
        let silent = AudioSessionPlan(mode: .normal, longForm: false, recording: false, bluetoothHighQualityRecording: true)
        #expect(silent.options.isEmpty && !silent.bluetoothHighQualityRecording)
        #expect(!AudioSessionPlan(mode: .voiceChat, longForm: false, recording: true, bluetoothHighQualityRecording: true).bluetoothHighQualityRecording)
        // the fallback is the plan as it was before the option
        let fallback = AudioSessionConfig.voicePlan.withoutBluetoothMicrophone
        #expect(fallback == AudioSessionPlan(mode: .normal, longForm: false, recording: true))
        #expect(fallback.options == [.allowBluetoothA2DP, .defaultToSpeaker])
    }

    /// A session that is leaving as another starts does not take the other's voice with it.
    @Test func theVoiceStaysWhileAnySessionHasIt() {
        #expect(!AudioSessionConfig.voiceActive)
        AudioSessionConfig.activateForTogether()
        AudioSessionConfig.activateForTogether()
        AudioSessionConfig.deactivateTogether(videoPlays: false)
        #expect(AudioSessionConfig.voiceActive)
        AudioSessionConfig.deactivateTogether(videoPlays: false)
        #expect(!AudioSessionConfig.voiceActive)
        // a leave nobody entered changes nothing
        AudioSessionConfig.deactivateTogether(videoPlays: false)
        #expect(!AudioSessionConfig.voiceActive)
    }

    /// The player closed in a session: its own deactivation found the session busy (the voice room still held the
    /// input), so when the last voice has left, and no other video has taken the session, it goes off then, with the
    /// others told. A player that stays open gets its own plan back; another voice still on, or another video playing,
    /// leaves the session alone.
    @Test func theSessionGoesOffAfterTheVoiceLeavesWhenNoVideoHasItNow() {
        func step(plays: Bool, voicesLeft: Int = 0, video: Bool = false) -> AudioSessionConfig.LeaveStep {
            AudioSessionConfig.leaveStep(videoPlays: plays, voicesLeft: voicesLeft, videoSessionOn: video)
        }
        #expect(step(plays: false) == .deactivate)
        #expect(step(plays: false, video: true) == .none, "another video opened before the room let go")
        #expect(step(plays: false, voicesLeft: 1) == .none, "another session still has the voice")
        #expect(step(plays: true) == .resumeVideo)
        #expect(step(plays: true, video: true) == .resumeVideo)
        #expect(step(plays: true, voicesLeft: 1) == .none)
    }

    /// A 4×4 PNG.
    static func png() throws -> Data {
        let base64 = "iVBORw0KGgoAAAANSUhEUgAAAAQAAAAECAYAAACp8Z5+AAAAEklEQVR4nGP438DwHxkzkC4AAFBPJ+HrAPilAAAAAElFTkSuQmCC"
        return try #require(Data(base64Encoded: base64))
    }

    static func image() -> PlatformImage? {
        guard let data = try? png() else { return nil }
        return PlatformImage(data: data)
    }

    /// «Ещё» in «Сейчас играет» reads the song's star now (`tracks/{id}`).
    @Test func nowPlayingRefreshesStar() async throws {
        let server = FakeServer()
        let m = try await base.signedIn(server)
        let album = try base.album()
        var three = try #require(album.first { $0.id == 12 })
        #expect(!three.starred)
        three.starred = true
        server.route("GET /api/music/tracks/12", body: try APIClient.encoder.encode(three))
        await m.refreshStar(of: 12)
        #expect(server.requests.last?.path == "/api/music/tracks/12")
        #expect(m.shown(album[2]).starred)
        #expect(NowPlayingMusicTools(song: album[2], model: m, queueOpen: false, onQueue: {}).menuItems.contains(.star(true)))
        // offline: nothing asked, the star stays
        m.isOffline = true
        let before = server.requests.count
        await m.refreshStar(of: 12)
        #expect(server.requests.count == before)
        #expect(m.shown(album[2]).starred)
    }

    /// The grabber and a swipe down collapse «Сейчас играет» (Apple Music).
    @Test func nowPlayingSwipeDownCollapses() {
        #expect(NowPlayingDismiss.label == "Свернуть")
        // far enough, or fast enough
        #expect(NowPlayingDismiss.closes(translation: CGSize(width: 0, height: 130), predictedEnd: CGSize(width: 0, height: 140)))
        #expect(NowPlayingDismiss.closes(translation: CGSize(width: 4, height: 40), predictedEnd: CGSize(width: 4, height: 400)))
        // short and slow: springs back
        #expect(!NowPlayingDismiss.closes(translation: CGSize(width: 0, height: 60), predictedEnd: CGSize(width: 0, height: 90)))
        // up, or sideways (the scrubber): never
        #expect(!NowPlayingDismiss.closes(translation: CGSize(width: 0, height: -200), predictedEnd: CGSize(width: 0, height: -400)))
        #expect(!NowPlayingDismiss.closes(translation: CGSize(width: 220, height: 130), predictedEnd: CGSize(width: 400, height: 300)))
        // the screen follows the finger down only
        #expect(NowPlayingDismiss.offset(CGSize(width: 2, height: 50)) == 50)
        #expect(NowPlayingDismiss.offset(CGSize(width: 0, height: -50)) == 0)
        #expect(NowPlayingDismiss.offset(CGSize(width: 80, height: 20)) == 0)
    }

    /// Review I1/I2: a drag that starts sideways never collapses.
    @Test func nowPlayingSwipeStartsDownwards() {
        // the first movement decides: a seek that starts sideways and drifts down stays a seek
        #expect(!NowPlayingDismiss.starts(CGSize(width: 18, height: 3)))
        #expect(NowPlayingDismiss.starts(CGSize(width: 2, height: 17)))
        #expect(!NowPlayingDismiss.starts(CGSize(width: 0, height: -17)))
    }
}

/// A released scrubber keeps showing where the finger let go until the
/// player gets there (the line jumped back to the old time, then forward).
@MainActor struct ScrubberTargetTests {
    @Test func holdsTheTargetUntilThePlayerGetsThere() {
        #expect(!Scrubber.reached(10, target: 120))
        #expect(!Scrubber.reached(121.6, target: 120))
        #expect(Scrubber.reached(119.2, target: 120))
        #expect(Scrubber.reached(120.4, target: 120))
    }
}

@MainActor struct NowPlayingMenuLineTests {
    @Test func aShortNameIsLeftAlone() {
        #expect(NowPlayingSongMenu.menuLine("Load (Remastered)") == "Load (Remastered)")
    }

    @Test func aLongNameIsCutToOneLine() {
        let cut = NowPlayingSongMenu.menuLine("Load (Remastered Deluxe Anniversary Box Set Edition)")
        #expect(cut == "Load (Remastered Delu\u{2026}")
        #expect(cut.count <= 22)
    }
}
