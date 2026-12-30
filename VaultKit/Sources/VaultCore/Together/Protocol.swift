import Foundation

/// The room's data channel: one JSON object per message, its kind in `t`. The same format on the web and on
/// Android.
///
/// | `t`     | fields                         | meaning                                                        |
/// |---------|--------------------------------|----------------------------------------------------------------|
/// | `state` | `s`: `TogetherState`, `server`: `true`, optional | the position changed (play, pause, seek, speed, another title); `server` marks the server's own state, passed on by a client whose put it turned down |
/// | `react` | `e` (one of `reactions`), `by` | a reaction; it floats up at the left edge for 2 s on every screen |
/// | `wait`  | `by`, `waiting`                | `by` is buffering (or no longer): everyone pauses, «Ждём <имя>…» |
/// | `hello` |                                | a newcomer asks for the state; the answer is a `state`         |
///
/// docs/together.md of the public core lists the rules of seq, ready and ordering for the apps.
public enum TogetherMessage: Sendable, Hashable {
    /// `server`: the state is the server's own (a client whose put the server turned down passes it on), which
    /// wins at the same `seq`; any other state of the same `seq` is ignored.
    case state(TogetherState, server: Bool = false)
    case react(String, by: Int64)
    case wait(by: Int64, waiting: Bool)
    case hello
}

public enum TogetherProtocol {
    /// The five reactions, in the order the apps offer them: ❤️ 😂 😮 😢 👏 (escaped: the first has a variation selector).
    public static let reactions: [String] = [
        "\u{2764}\u{FE0F}", // red heart
        "\u{1F602}", // face with tears of joy
        "\u{1F62E}", // face with open mouth
        "\u{1F622}", // crying face
        "\u{1F44F}", // clapping hands
    ]

    /// How long a reaction floats on every screen (milliseconds).
    public static let reactionMs: Int64 = 2000

    /// The message as the channel carries it (UTF-8 JSON).
    public static func encode(_ message: TogetherMessage) -> Data {
        // Encoding these value types cannot fail.
        (try? encoder.encode(Wire(message))) ?? Data()
    }

    /// A message the channel carried, or nil for what is not one of ours: not JSON, an unknown `t`, a field
    /// missing or of another type, or a reaction that is not one of `reactions` (a newer client's). Never throws.
    public static func decode(_ data: Data) -> TogetherMessage? {
        guard let wire = try? decoder.decode(Wire.self, from: data) else { return nil }
        if case .react(let emoji, _) = wire.message, !reactions.contains(emoji) { return nil }
        return wire.message
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return e
    }()

    private static let decoder = JSONDecoder()

    /// The JSON shape of a message: `t` plus the fields of its kind.
    private struct Wire: Codable {
        var message: TogetherMessage

        init(_ message: TogetherMessage) {
            self.message = message
        }

        private enum CodingKeys: String, CodingKey { case t, s, e, by, waiting, server }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            switch try c.decode(String.self, forKey: .t) {
            case "state":
                // `server` is only ever the literal true; anything else reads as a state of the sender's own
                let server = (try? c.decode(Bool.self, forKey: .server)) == true
                message = .state(try c.decode(TogetherState.self, forKey: .s), server: server)
            case "react":
                message = .react(try c.decode(String.self, forKey: .e), by: try c.decode(Int64.self, forKey: .by))
            case "wait":
                message = .wait(by: try c.decode(Int64.self, forKey: .by), waiting: try c.decode(Bool.self, forKey: .waiting))
            case "hello":
                message = .hello
            case let kind:
                throw DecodingError.dataCorruptedError(forKey: .t, in: c, debugDescription: "unknown kind \(kind)")
            }
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            switch message {
            case .state(let s, let server):
                try c.encode("state", forKey: .t)
                try c.encode(s, forKey: .s)
                if server { try c.encode(true, forKey: .server) }
            case .react(let emoji, let by):
                try c.encode("react", forKey: .t)
                try c.encode(emoji, forKey: .e)
                try c.encode(by, forKey: .by)
            case .wait(let by, let waiting):
                try c.encode("wait", forKey: .t)
                try c.encode(by, forKey: .by)
                try c.encode(waiting, forKey: .waiting)
            case .hello:
                try c.encode("hello", forKey: .t)
            }
        }
    }
}
