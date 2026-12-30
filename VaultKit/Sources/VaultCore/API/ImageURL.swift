import Foundation

/// Resolves an image reference from the API to a URL, like the web's
/// `imageUrl` (web/src/api/client.ts): an absolute http(s) URL is kept, a
/// path (`/api/…`) is joined to the server, a bare name maps to
/// `/api/images/<name>`, and nil or empty gives nil. With `width` (pixels)
/// the server's own image is asked for at the smallest step at least that
/// wide (`?w=`, the web's `sized`), so a card does not download the original.
public func imageURL(server: URL, ref: String?, width: Int? = nil) -> URL? {
    guard let ref, !ref.isEmpty else { return nil }
    let lower = ref.lowercased()
    if lower.hasPrefix("https://") || lower.hasPrefix("http://") {
        return URL(string: ref)
    }
    let path: String
    if ref.hasPrefix("/") {
        path = ref
    } else {
        guard let name = ref.addingPercentEncoding(withAllowedCharacters: uriComponentAllowed) else { return nil }
        path = "/api/images/\(name)"
    }
    return URL(string: width.map { sized(path, width: $0) } ?? path, relativeTo: server)?.absoluteURL
}

/// The widths the server shrinks an image to (`?w=`, internal/api/images.go
/// imageWidths); the steps are shared with the web, so its copies are reused.
public let imageWidths = [160, 240, 320, 480, 640, 960, 1280, 1920]

/// The smallest step at least `width` px wide; nil when none is.
public func imageWidthStep(_ width: Int) -> Int? {
    imageWidths.first { $0 >= width }
}

/// The server's image at the step for `width`; another path (a video frame
/// `/api/images/frame/…` has one size, a path with a query) as it is.
private func sized(_ path: String, width: Int) -> String {
    guard path.hasPrefix("/api/images/"), !path.contains("?"), !path.hasPrefix("/api/images/frame/"),
          let step = imageWidthStep(width) else { return path }
    return "\(path)?w=\(step)"
}

/// The characters JavaScript's encodeURIComponent leaves alone.
private let uriComponentAllowed: CharacterSet = {
    var set = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
    set.insert(charactersIn: "-_.!~*'()")
    return set
}()
