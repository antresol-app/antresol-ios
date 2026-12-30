import Foundation
import SwiftUI
import Testing
import VaultCore
@testable import VaultUI

/// «Продолжить на TV» in the player: when the button shows, one TV or the picker, and what a send does.
@MainActor
@Suite struct SendToTVTests {
    final class Calls {
        var offline = false
        var targetAsks = 0
        var sent: [SendBody] = []
        var pauses = 0
        var payloadAsks = 0
    }

    static func tv(_ key: String, _ name: String) -> SendTarget {
        SendTarget(deviceKey: key, name: name, profile: .init(id: 1, name: "Admin"), lastSeen: Date(timeIntervalSince1970: 0))
    }

    static let body = SendBody(deviceKey: "", itemId: 7, positionMs: 754_000)

    private func make(targets: Result<[SendTarget], APIError> = .success([tv("k1", "Living Room")]),
                      payload: SendBody? = body, offline: Bool = false,
                      send: Result<SendResult, APIError>? = nil,
                      firstAskHangs: Bool = false) -> (SendToTVModel, Calls) {
        let calls = Calls()
        calls.offline = offline
        let model = SendToTVModel(services: .init(
            targets: {
                calls.targetAsks += 1
                // the first ask never answers: only a cancel ends it (as URLSession's does)
                if firstAskHangs, calls.targetAsks == 1 { try await Task.sleep(for: .seconds(3600)) }
                return try targets.get()
            },
            send: { body in
                calls.sent.append(body)
                return try (send ?? .success(SendResult(id: 1, deviceName: "Living Room", expiresAt: Date()))).get()
            },
            payload: { key in
                calls.payloadAsks += 1
                guard let payload else { return nil }
                return SendBody(deviceKey: key, itemId: payload.item?.id ?? 0, positionMs: payload.positionMs)
            },
            isOffline: { calls.offline },
            pause: { calls.pauses += 1 }))
        return (model, calls)
    }

    // Review Focus 1: no TV this profile may send to (a kid, or an older server's 404): no button, no error.
    @Test func hiddenWithoutTargets() async {
        let (none, _) = make(targets: .success([]))
        await none.load()
        #expect(!none.visible)
        #expect(none.notice == nil)
        let (failed, _) = make(targets: .failure(.server(status: 500, message: "boom")))
        await failed.load()
        #expect(!failed.visible)
        #expect(failed.notice == nil, "a list that failed shows nothing either")
    }

    // Review Focus 2: an addon's stream whose play-ref has not come: the button waits for it.
    @Test func hiddenWhileNoRef() async {
        let (model, calls) = make(payload: nil)
        await model.load()
        #expect(!model.visible)
        await model.tap()
        #expect(calls.sent.isEmpty)
    }

    // Review Focus 3: the server refuses the TV (403): the player keeps playing, the toast says the server's words.
    @Test func forbiddenKeepsPlaying() async {
        let refusal = "На «Проектор» нельзя: фильм 18+"
        let (model, calls) = make(send: .failure(.forbidden(refusal, remotePasswordless: false)))
        await model.load()
        await model.tap()
        #expect(calls.sent.count == 1)
        #expect(calls.pauses == 0)
        #expect(model.notice?.text == refusal)
        #expect(model.notice?.isError == true)
    }

    // Review Focus 4: a saved copy played offline: no button.
    @Test func hiddenOffline() async {
        let (model, _) = make(offline: true)
        await model.load()
        #expect(!model.visible)
        // the list came while online, then the server went out of reach: the button goes too
        let (online, calls) = make()
        await online.load()
        #expect(online.visible)
        calls.offline = true
        #expect(!online.visible)
    }

    // SwiftUI restarts the player's task while it opens: a load cancelled mid-request asks again next time.
    @Test func cancelledLoadAsksAgain() async throws {
        let (model, calls) = make(firstAskHangs: true)
        let first = Task { await model.load() }
        // bounded: a regressed load fails here instead of hanging the run
        let deadline = ContinuousClock.now + .seconds(15)
        while calls.targetAsks == 0, ContinuousClock.now < deadline { await Task.yield() }
        try #require(calls.targetAsks > 0, "load() never asked for the targets")
        first.cancel()
        await first.value
        #expect(!model.visible)
        await model.load()
        #expect(calls.targetAsks == 2)
        #expect(model.targets.map(\.deviceKey) == ["k1"])
        #expect(model.visible)
        #expect(model.notice == nil)
        // a definitive answer is not asked for again
        await model.load()
        #expect(calls.targetAsks == 2)
    }

    @Test func oneTargetSendsAtOnceAndPauses() async {
        let (model, calls) = make()
        await model.load()
        #expect(model.visible)
        await model.tap()
        #expect(!model.picking)
        #expect(calls.sent.map(\.deviceKey) == ["k1"])
        #expect(calls.sent.first?.item?.id == 7 && calls.sent.first?.positionMs == 754_000)
        #expect(calls.pauses == 1)
        #expect(model.notice?.text == L10n.sentTo("Living Room"))
        #expect(model.notice?.isError == false)
    }

    @Test func manyTargetsShowPicker() async {
        let (model, calls) = make(targets: .success([Self.tv("k2", "Bedroom"), Self.tv("k1", "Living Room")]))
        await model.load()
        await model.tap()
        #expect(model.picking)
        #expect(calls.sent.isEmpty)
        // the server's order: the one sent to last first
        #expect(model.targets.map(\.deviceKey) == ["k2", "k1"])
        await model.send(model.targets[1])
        #expect(!model.picking)
        #expect(calls.sent.map(\.deviceKey) == ["k1"])
        #expect(calls.pauses == 1)
    }

    @Test func strings() {
        #expect(L10n.continueOnTV == "Продолжить на TV")
        #expect(L10n.sendToTitle == "Куда отправить")
        #expect(L10n.sentTo("Гостиная") == "Отправлено на Гостиная")
        #expect(L10n.english["Продолжить на TV"] == "Continue on TV")
        #expect(L10n.english["Куда отправить"] == "Send to")
        #expect(L10n.english["Отправлено на "] == "Sent to ")
    }

    // MARK: what the player sends

    @Test func libraryItemSendsItsPlace() {
        let body = VideoPlayerController.sendBody(deviceKey: "k1", itemId: 7, isStream: false, online: nil, positionSec: 754.4)
        #expect(body?.item?.id == 7 && body?.online == nil && body?.positionMs == 754_400 && body?.deviceKey == "k1")
        #expect(VideoPlayerController.sendBody(deviceKey: "k1", itemId: nil, isStream: false, online: nil, positionSec: 1) == nil)
    }

    @Test func inputStreamSendsNothing() {
        // the core's input player has no addon ref: nothing to hand over
        let api = APIClient(resolver: AddressResolver(addresses: [URL(string: "http://127.0.0.1:1")!], probe: { _ in nil }), token: "t")
        let stream = WayStream.input(api: api, info: InputInfo(id: "in1", name: "File"), title: "File", subtitle: nil)
        #expect(stream.sendOnline == nil)
        #expect(VideoPlayerController.sendBody(deviceKey: "k1", itemId: nil, isStream: true, online: nil, positionSec: 1) == nil)
    }

    @Test func wayStreamSendsItsRef() async throws {
        let api = APIClient(resolver: AddressResolver(addresses: [URL(string: "http://127.0.0.1:1")!], probe: { _ in nil }), token: "t")
        let target = WayTarget(kind: "series", tmdbId: 1399, season: 2, episode: 3)
        let run = WayRunCall(call: WayCall(way: "watch", target: target))
        let without = WayStream.direct(api: api, addon: "x-addon", run: run, play: WayPlay(url: "/s.mp4"), title: "Show", subtitle: nil)
        #expect(await without.sendOnline?() == nil, "no play-ref yet: no button")
        let with = WayStream.direct(api: api, addon: "x-addon", run: run, play: WayPlay(url: "/s.mp4", ref: "r-42"), title: "Show", subtitle: nil,
                                    poster: "/api/images/p.jpg")
        let online = try #require(await with.sendOnline?())
        #expect(online == SendOnline(addon: "x-addon", way: "watch", kind: "series", tmdbId: 1399, season: 2, episode: 3, ref: "r-42", title: "Show",
                                     poster: "/api/images/p.jpg"))
        // a movie goes with season and episode 0 (as the Android app sends it), and no poster when it has none
        let movie = WayStream.direct(api: api, addon: "x-addon", run: WayRunCall(call: WayCall(way: "watch", target: WayTarget(kind: "movie", tmdbId: 603))),
                                     play: WayPlay(url: "/m.mp4", ref: "r-1"), title: "Film", subtitle: nil)
        let film = try #require(await movie.sendOnline?())
        #expect(film.season == 0 && film.episode == 0 && film.poster == nil)
        let json = try #require(String(data: JSONEncoder().encode(film), encoding: .utf8))
        #expect(json.contains(#""season":0"#) && json.contains(#""episode":0"#))
        let body = VideoPlayerController.sendBody(deviceKey: "k1", itemId: nil, isStream: true, online: online, positionSec: 12)
        #expect(body?.online?.ref == "r-42" && body?.item == nil && body?.positionMs == 12_000)
    }

    // MARK: the glyph (icon A)

    /// The sub-paths of a path as their move/line points (a curve: its end point).
    private static func subpaths(_ path: Path) -> [[CGPoint]] {
        var out: [[CGPoint]] = []
        path.forEach { element in
            switch element {
            case .move(let p): out.append([p])
            case .line(let p), .quadCurve(let p, _), .curve(let p, _, _): out[out.count - 1].append(p)
            case .closeSubpath: break
            }
        }
        return out
    }

    private static func near(_ a: CGPoint, _ b: CGPoint) -> Bool { abs(a.x - b.x) < 0.001 && abs(a.y - b.y) < 0.001 }

    @Test func glyphGeometry() {
        let path = SendToTVGlyph().path(in: CGRect(x: 0, y: 0, width: 24, height: 24))
        let parts = Self.subpaths(path)
        #expect(parts.count == 4, "screen, stand, shaft, head")
        // M8 21h8 · M9 10.5h6 · M12.5 8l2.5 2.5-2.5 2.5
        let open: [[CGPoint]] = [[CGPoint(x: 8, y: 21), CGPoint(x: 16, y: 21)],
                                 [CGPoint(x: 9, y: 10.5), CGPoint(x: 15, y: 10.5)],
                                 [CGPoint(x: 12.5, y: 8), CGPoint(x: 15, y: 10.5), CGPoint(x: 12.5, y: 13)]]
        for (got, want) in zip(parts.dropFirst(), open) {
            #expect(got.count == want.count && zip(got, want).allSatisfy(Self.near), "\(got) != \(want)")
        }
        // rect 2.5,4 19×13 r2: its box, and circular r2 corners (on the circle at 45°, not at the square corner)
        let screen = parts[0]
        let xs = screen.map(\.x), ys = screen.map(\.y)
        #expect(abs(xs.min()! - 2.5) < 0.001 && abs(xs.max()! - 21.5) < 0.001)
        #expect(abs(ys.min()! - 4) < 0.001 && abs(ys.max()! - 17) < 0.001)
        let outline = path.strokedPath(StrokeStyle(lineWidth: 0.02))
        let d = 2 - 2 / 2.squareRoot()
        for corner in [CGPoint(x: 2.5 + d, y: 4 + d), CGPoint(x: 21.5 - d, y: 4 + d), CGPoint(x: 21.5 - d, y: 17 - d), CGPoint(x: 2.5 + d, y: 17 - d)] {
            #expect(outline.contains(corner), "the corner is not the r2 circle at \(corner)")
        }
        for edge in [CGPoint(x: 4.5, y: 4), CGPoint(x: 19.5, y: 17), CGPoint(x: 2.5, y: 6), CGPoint(x: 21.5, y: 15)] {
            #expect(outline.contains(edge), "the straight edge ends where the r2 arc starts: \(edge)")
        }
        #expect(!outline.contains(CGPoint(x: 2.5, y: 4)) && !outline.contains(CGPoint(x: 21.5, y: 17)))
        let style = SendToTVGlyph.strokeStyle(size: Tokens.Control.iconGlyph)
        #expect(abs(style.lineWidth - 1.8 / 24 * Tokens.Control.iconGlyph) < 0.001)
        #expect(style.lineCap == .round && style.lineJoin == .round)
        // drawn at the player's glyph size, scaled from 24
        let scaled = Self.subpaths(SendToTVGlyph().path(in: CGRect(x: 0, y: 0, width: 22, height: 22)))
        #expect(Self.near(scaled[3][1], CGPoint(x: 15.0 / 24 * 22, y: 10.5 / 24 * 22)))
    }
}

/// «Куда отправить» fits its rows: the bar, a menu row per TV and the list's padding, far below a half sheet.
@MainActor
@Suite struct FittedSheetTests {
    @Test func heightFollowsTheRows() {
        let two = FittedSheet.height(rows: 2, rowHeight: Tokens.Control.minHit)
        let three = FittedSheet.height(rows: 3, rowHeight: Tokens.Control.minHit)
        #expect(two == Tokens.Control.sheetBarHeight + 2 * Tokens.Control.minHit + 2 * Tokens.Spacing.s2)
        #expect(three - two == Tokens.Control.minHit)
        // no rows still leaves one row's room (the list loads with the picker)
        #expect(FittedSheet.height(rows: 0, rowHeight: Tokens.Control.minHit) == FittedSheet.height(rows: 1, rowHeight: Tokens.Control.minHit))
        #expect(two < 300)
    }
}
