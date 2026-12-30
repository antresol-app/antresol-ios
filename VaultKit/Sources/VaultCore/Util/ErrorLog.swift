import Foundation

extension Error {
    /// What a log line may say about an error. Never `String(describing:)`: a
    /// failed request carries its URL (`NSErrorFailingURLStringKey`), and a
    /// media URL carries the short-lived media key (`mk=`), which a public
    /// log entry would keep. This is the domain and code (the underlying
    /// error's too) and the system's message, with any `mk=` value cut out;
    /// an `APIError` is already free of the request, so it is as it is.
    public var logDescription: String {
        if let api = self as? APIError { return String(describing: api) }
        let ns = self as NSError
        var text = "\(ns.domain)#\(ns.code)"
        if let under = ns.userInfo[NSUnderlyingErrorKey] as? NSError { text += " underlying \(under.domain)#\(under.code)" }
        return Self.withoutMediaKey("\(text): \(ns.localizedDescription)")
    }

    /// `text` with the value of every `mk=` query item replaced.
    static func withoutMediaKey(_ text: String) -> String {
        text.replacing(/\bmk=[^&\s"'>)]*/, with: "mk=<key>")
    }
}
