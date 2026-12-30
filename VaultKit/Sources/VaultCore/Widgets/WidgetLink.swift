import Foundation

/// What a tap on a widget opens: `antresol://<what>/<id>?…`. `user` is the
/// profile the widget showed: another one signed in since only opens the app.
/// An invitation's link (`antresol://together/<id>`, from the server's page
/// behind the Telegram button) names no profile: `user` is empty, and the
/// server decides whether the session is the signed-in profile's.
public struct WidgetLink: Hashable, Sendable {
    public enum Target: Hashable, Sendable {
        /// A library page by the card's kind («movie», «book», «album»…).
        case page(kind: String, id: Int64)
        /// Starts a film or an episode where it was left.
        case play(Int64)
        /// A followed title that may not be in the library.
        case title(kind: String, tmdbId: Int64)
        case channel(Int64)
        /// Joins a «Смотреть вместе» session (the invitation's push and link): `antresol://together/<id>`.
        case together(Int64)
    }

    public static let scheme = "antresol"
    public var target: Target
    /// `ServerAccount.storageKey`.
    public var user: String

    public init(_ target: Target, user: String) {
        self.target = target
        self.user = user
    }

    public var url: URL {
        var c = URLComponents()
        c.scheme = Self.scheme
        var items = [URLQueryItem(name: "user", value: user)]
        switch target {
        case let .page(kind, id):
            c.host = "page"
            c.path = "/\(id)"
            items.append(URLQueryItem(name: "kind", value: kind))
        case .play(let id):
            c.host = "play"
            c.path = "/\(id)"
        case let .title(kind, id):
            c.host = "title"
            c.path = "/\(id)"
            items.append(URLQueryItem(name: "kind", value: kind))
        case .channel(let id):
            c.host = "channel"
            c.path = "/\(id)"
        case .together(let id):
            c.host = "together"
            c.path = "/\(id)"
        }
        c.queryItems = items
        return c.url!
    }

    public init?(url: URL) {
        guard url.scheme?.lowercased() == Self.scheme, let c = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let id = Int64(c.path.dropFirst()), id > 0 else { return nil }
        func value(_ name: String) -> String? { c.queryItems?.first { $0.name == name }?.value }
        let kind = value("kind") ?? ""
        guard let user = value("user") ?? (c.host == "together" ? "" : nil) else { return nil }
        switch c.host {
        case "page": target = .page(kind: kind, id: id)
        case "play": target = .play(id)
        case "title" where kind == "movie" || kind == "series": target = .title(kind: kind, tmdbId: id)
        case "channel": target = .channel(id)
        case "together": target = .together(id)
        default: return nil
        }
        self.user = user
    }
}

extension WidgetLink.Target {
    /// A «Смотреть вместе» session's link.
    public var isTogether: Bool {
        if case .together = self { return true }
        return false
    }
}
