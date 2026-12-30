import Foundation
import os
import UniformTypeIdentifiers
import VaultCore
import WebKit

/// Serves the reader under one origin, `vault-reader://app` (ES modules and
/// `fetch` do not work from file:// URLs):
/// - `vault-reader://app/<path>`: a file of the bundled reader (Resources/reader);
/// - `vault-reader://app/book/<fileId>`: the book's bytes from the `BookSource`,
///   read off the main actor.
/// Anything else is a 404. Every response allows the reader's origin.
public final class ReaderSchemeHandler: NSObject, WKURLSchemeHandler {
    public static let scheme = "vault-reader"
    public static let origin = "vault-reader://app"
    public static let indexURL = URL(string: "\(origin)/index.html")!

    /// The URL the bundle fetches a book from.
    public static func bookURL(fileId: Int64) -> URL {
        URL(string: "\(origin)/book/\(fileId)")!
    }

    private let source: BookSource
    private let root: URL?
    /// Tasks WebKit started and neither stopped nor got an answer, each with
    /// the number of its start: only these are answered, and only by the
    /// read that start began. (Not a set of stopped ones: an identifier is
    /// the object's address, and a later task can be given a freed one's;
    /// the number keeps a stopped task's read, still on its way, from
    /// answering the later task in its place.)
    private var live: [ObjectIdentifier: UInt64] = [:]
    private var starts: UInt64 = 0
    private var running: [ObjectIdentifier: Task<Void, Never>] = [:]
    /// A book that could not be read (the reader shows why).
    public var onBookError: ((Error) -> Void)?
    private let log = Logger(subsystem: AppIdentifiers.logSubsystem, category: "reader")

    public init(source: BookSource, root: URL? = ReaderBundle.directory) {
        self.source = source
        // a trailing "/" so the prefix check below matches whole path components
        self.root = root.map { URL(fileURLWithPath: $0.standardizedFileURL.path(percentEncoded: false), isDirectory: true) }
    }

    public func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        starts += 1
        let start = starts
        live[ObjectIdentifier(urlSchemeTask)] = start
        guard let url = urlSchemeTask.request.url, url.host() == "app" else {
            respond(urlSchemeTask, status: 404)
            return
        }
        let path = url.path(percentEncoded: false)
        if path.hasPrefix("/book/") {
            guard let fileId = Int64(path.dropFirst(6)) else {
                respond(urlSchemeTask, status: 404)
                return
            }
            serveBook(fileId, to: urlSchemeTask, start: start)
        } else {
            serveResource(path, to: urlSchemeTask, start: start)
        }
    }

    public func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
        let id = ObjectIdentifier(urlSchemeTask)
        live[id] = nil
        running.removeValue(forKey: id)?.cancel()
    }

    private func serveResource(_ path: String, to task: any WKURLSchemeTask, start: UInt64) {
        let relative = path.drop { $0 == "/" }
        guard let root, !relative.isEmpty else {
            respond(task, status: 404)
            return
        }
        let file = root.appending(path: String(relative)).standardizedFileURL
        // nothing outside the bundle (`..`)
        let base = root.standardizedFileURL.path(percentEncoded: false)
        guard file.path(percentEncoded: false).hasPrefix(base.hasSuffix("/") ? base : base + "/") else {
            respond(task, status: 404)
            return
        }
        // the bundle's files (the reader's scripts) are read off the main actor, as the book is
        let id = ObjectIdentifier(task)
        running[id] = Task { [weak self] in
            let data = await Self.read(file)
            guard let self, self.live[id] == start else { return }
            self.running[id] = nil
            if let data {
                self.respond(task, status: 200, type: Self.mimeType(forExtension: file.pathExtension), body: data)
            } else {
                self.respond(task, status: 404)
            }
        }
    }

    @concurrent
    private nonisolated static func read(_ file: URL) async -> Data? {
        try? Data(contentsOf: file)
    }

    private func serveBook(_ fileId: Int64, to task: any WKURLSchemeTask, start: UInt64) {
        let id = ObjectIdentifier(task)
        let source = source
        running[id] = Task { [weak self] in
            let result: Result<Data, Error>
            do {
                result = .success(try await Self.read(source, fileId))
            } catch {
                result = .failure(error)
            }
            guard let self, self.live[id] == start else { return }
            self.running[id] = nil
            switch result {
            case .success(let data):
                self.respond(task, status: 200, type: "application/octet-stream", body: data)
            case .failure(let error):
                self.log.error("book \(fileId, privacy: .public): \(String(describing: error), privacy: .public)")
                self.onBookError?(error)
                let status = if case .notFound? = error as? APIError { 404 } else { 502 }
                self.respond(task, status: status)
            }
        }
    }

    /// Reads the book off the main actor.
    private nonisolated static func read(_ source: BookSource, _ fileId: Int64) async throws -> Data {
        try await source.data(fileId: fileId)
    }

    private func respond(_ task: any WKURLSchemeTask, status: Int, type: String = "text/plain", body: Data = Data()) {
        guard live.removeValue(forKey: ObjectIdentifier(task)) != nil, let url = task.request.url else { return }
        let headers = [
            "Content-Type": type,
            "Content-Length": String(body.count),
            "Access-Control-Allow-Origin": Self.origin,
            "Cache-Control": "no-store",
        ]
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers) else { return }
        task.didReceive(response)
        if !body.isEmpty { task.didReceive(body) }
        task.didFinish()
    }

    /// The MIME type of a bundle file.
    static func mimeType(forExtension ext: String) -> String {
        switch ext.lowercased() {
        case "html", "htm": "text/html; charset=utf-8"
        case "js", "mjs": "text/javascript; charset=utf-8"
        case "css": "text/css; charset=utf-8"
        case "json", "map": "application/json"
        case "svg": "image/svg+xml"
        case "wasm": "application/wasm"
        default: UTType(filenameExtension: ext)?.preferredMIMEType ?? "application/octet-stream"
        }
    }
}
