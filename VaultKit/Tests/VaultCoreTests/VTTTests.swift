import Foundation
import Testing
@testable import VaultCore

@Suite struct VTTTests {
    @Test func vttParse() throws {
        let cues = VTT.parse(try fixtureText("sample", ext: "vtt"))
        #expect(cues.count == 3)
        #expect(cues[0] == Cue(start: 1, end: 2.5, text: "Hello & welcome"))
        #expect(cues[1].text == "Привет,\nмир")
        #expect(cues[1].start == 3 && cues[1].end == 5)
        #expect(cues[2].start == 62.5)
        #expect(cues[2].end == 64)
        #expect(cues[2].text == "Last line")
    }

    @Test func vttParseVariants() {
        let text = "WEBVTT\r\n\r\n01:00:00,5 --> 01:00:01.25\r\nCRLF\r\n\r\nbad --> 00:01.000\r\nskipped\r\n\r\n00:00:09.000 --> 00:00:10.000\r\n<b></b>\r\n"
        let cues = VTT.parse(text)
        #expect(cues == [Cue(start: 3600.5, end: 3601.25, text: "CRLF")])
    }

    @Test func vttActive() {
        let cues = [Cue(start: 1, end: 3, text: "a"), Cue(start: 2, end: 4, text: "b"), Cue(start: 5, end: 6, text: "c")]
        #expect(cues.active(at: 0.5).isEmpty)
        #expect(cues.active(at: 1).map(\.text) == ["a"])
        #expect(cues.active(at: 2.5).map(\.text) == ["a", "b"])
        #expect(cues.active(at: 3).map(\.text) == ["b"])
        #expect(cues.active(at: 4.5).isEmpty)
        #expect(cues.active(at: 5.9).map(\.text) == ["c"])
    }

    @Test func subtitlesRetry503() async throws {
        let vtt = try fixtureText("sample", ext: "vtt")
        let n = Counter()
        let h = StubClient { _ in
            n.next() <= 2 ? .respond(.data(Data(), status: 503, headers: ["Retry-After": "0"]))
                : .respond(.data(Data(vtt.utf8), headers: ["Content-Type": "text/vtt; charset=utf-8"]))
        }
        let text = try await h.client.subtitles(path: "/api/subs/9/3.vtt")
        #expect(VTT.parse(text).count == 3)
        #expect(h.stub.requests.count == 3)
        #expect(h.stub.requests.allSatisfy { $0.header("Authorization") == "Bearer tok" })
    }

    @Test func subtitlesGiveUpAfterManyRetries() async throws {
        let h = StubClient { _ in .respond(.data(Data(), status: 503, headers: ["Retry-After": "0"])) }
        await #expect(throws: APIError.server(status: 503, message: nil)) {
            _ = try await h.client.subtitles(path: "/api/subs/9/3.vtt")
        }
        #expect(h.stub.requests.count == APIClient.subtitleRetries + 1)
    }

    @Test func subtitlesKeepsSrc() async throws {
        let h = StubClient { _ in .respond(.data(Data("WEBVTT\n".utf8))) }
        _ = try await h.client.subtitles(path: "/api/subs/9/1000.vtt?src=42")
        let req = try #require(h.stub.requests.first)
        #expect(req.path == "/api/subs/9/1000.vtt")
        #expect(req.url.query() == "src=42")
    }

    /// A long extraction answers with the cues so far (`X-Vault-Partial`);
    /// the part says so and when to ask again, `subtitles` asks until whole.
    @Test func subtitlesPartialThenWhole() async throws {
        let n = Counter()
        let h = StubClient { _ in
            n.next() == 1
                ? .respond(.data(Data("WEBVTT\n\n00:01.000 --> 00:02.000\na\n\n".utf8), headers: ["X-Vault-Partial": "1", "Retry-After": "0"]))
                : .respond(.data(Data("WEBVTT\n\n00:01.000 --> 00:02.000\na\n\n00:03.000 --> 00:04.000\nb\n\n".utf8)))
        }
        let part = try await h.client.subtitlePart(path: "/api/subs/9/3.vtt")
        #expect(part.partial)
        #expect(part.retryAfter == 0)
        #expect(VTT.parse(part.text).map(\.text) == ["a"])
        let whole = try await h.client.subtitles(path: "/api/subs/9/3.vtt")
        #expect(VTT.parse(whole).map(\.text) == ["a", "b"])
    }

    /// The subtitle request says the app asks again for partial answers, so the
    /// server may answer with the cues so far at once.
    @Test func subtitleRequestsSayTheyAskAgainForPartialAnswers() async throws {
        let h = StubClient { _ in .respond(.data(Data("WEBVTT\n".utf8))) }
        _ = try await h.client.subtitlePart(path: "/api/subs/9/3.vtt")
        let caps = try #require(h.stub.requests.first?.header("X-Vault-Caps"))
        #expect(caps == "external-audio,subs-partial")
    }
}
