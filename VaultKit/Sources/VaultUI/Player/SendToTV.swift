import Foundation
import Observation
import SwiftUI
import VaultCore

/// «Продолжить на TV» in the player: the TVs this profile may send to (asked once when the player opens),
/// whether the button shows, and a send. One TV: a tap sends at once; more: the picker, in the server's order
/// (the one sent to last first). A send that is taken pauses the player and says «Отправлено на …»; a refusal
/// (403: that TV's profile may not play it) keeps playing and shows the server's words.
@MainActor @Observable
final class SendToTVModel {
    struct Services {
        var targets: () async throws -> [SendTarget]
        var send: (SendBody) async throws -> SendResult
        /// The player's `sendPayload(to:)`.
        var payload: (String) async -> SendBody?
        var isOffline: () -> Bool
        var pause: () -> Void
        /// A 401 reaches the app.
        var consume: (Error) -> Void = { _ in }
    }

    /// What a send came to, for a moment over the picture.
    struct Notice: Equatable, Identifiable {
        let id = UUID()
        var text: String
        var isError: Bool
    }

    static let noticeFor: Duration = .seconds(3)
    /// A refusal carries the server's sentence: longer to read.
    static let errorNoticeFor: Duration = .seconds(6)

    private(set) var targets: [SendTarget] = []
    /// The player has something a TV can play (an addon's stream: once its play-ref came).
    private(set) var hasPayload = false
    /// The picker is open.
    var picking = false
    private(set) var sending = false
    private(set) var notice: Notice?
    @ObservationIgnored private let services: Services
    @ObservationIgnored private var loaded = false

    init(services: Services) {
        self.services = services
    }

    /// The button: a TV to send to, the server in reach, and something to send.
    var visible: Bool { !targets.isEmpty && hasPayload && !services.isOffline() }

    /// Once, when the player opens. No TV, an older server (404) or a failed list: no button, no error.
    /// A load cancelled on the way (SwiftUI restarts the view's task as the player opens) leaves the list
    /// unasked, so the next call asks again.
    func load() async {
        if !loaded, !services.isOffline() {
            do {
                let list = try await services.targets()
                guard !Task.isCancelled else { return }
                targets = list
                loaded = true
            } catch {
                if error is CancellationError || Task.isCancelled { return }
                services.consume(error)
                targets = []
                loaded = true
            }
        }
        await refreshPayload()
    }

    /// The player loaded something else (another episode, another stream): whether it can be sent.
    func refreshPayload() async {
        hasPayload = await services.payload("") != nil
    }

    /// The button.
    func tap() async {
        await refreshPayload()
        guard visible, !sending else { return }
        if targets.count == 1 {
            await send(targets[0])
        } else {
            picking = true
        }
    }

    func send(_ target: SendTarget) async {
        picking = false
        guard !sending else { return }
        guard let body = await services.payload(target.deviceKey) else {
            hasPayload = false
            return
        }
        sending = true
        defer { sending = false }
        do {
            let result = try await services.send(body)
            services.pause()
            notice = Notice(text: L10n.sentTo(result.deviceName.isEmpty ? target.name : result.deviceName), isError: false)
        } catch {
            services.consume(error)
            notice = Notice(text: AppModel.message(for: error, fallback: L10n.actionFailed), isError: true)
        }
    }

    func clearNotice(_ id: UUID) {
        if notice?.id == id { notice = nil }
    }
}

extension SendToTVModel {
    /// The model of a player on screen.
    convenience init(controller: VideoPlayerController) {
        let deps = controller.deps
        let api = deps.api
        self.init(services: .init(
            targets: { try await api.targets() },
            send: { try await api.send($0) },
            payload: { [weak controller] key in await controller?.sendPayload(to: key) },
            isOffline: { deps.isOffline() },
            pause: { [weak controller] in controller?.pause() },
            consume: { deps.consume($0) }))
    }
}

/// «Куда отправить»: the TVs, in the server's order, each with the profile it is on.
struct SendToTVPicker: View {
    var targets: [SendTarget]
    var onPick: (SendTarget) -> Void
    var onClose: () -> Void

    var body: some View {
        SheetChrome(title: L10n.sendToTitle, onCancel: onClose) {
            ScrollView {
                SendToTVList(targets: targets, onPick: onPick)
            }
        }
    }
}

/// The picker's rows (a snapshot draws them without the sheet's navigation bar).
struct SendToTVList: View {
    var targets: [SendTarget]
    var onPick: (SendTarget) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(targets) { target in
                MenuRow(title: target.name, systemImage: "tv", detail: target.profile.name) { onPick(target) }
            }
        }
        .padding(.vertical, Tokens.Spacing.s2)
    }
}

/// What a send came to, at the top of the player.
struct SendToTVToast: View {
    var notice: SendToTVModel.Notice

    var body: some View {
        Toast(text: notice.text, systemImage: notice.isError ? "exclamationmark.triangle" : "checkmark.circle")
            .padding(.horizontal, Tokens.Spacing.gutter)
            .accessibilityIdentifier("send-to-tv-notice")
    }
}
