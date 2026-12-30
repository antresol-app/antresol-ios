import Foundation

/// A bookmark, highlight or note of the profile in an item
/// (`/api/annotations/{itemId}`; web `Annotation` in api/types.ts).
/// `locator` is the reading-progress locator: a CFI point (a bookmark) or
/// range (a highlight, a note), `page:N` (PDF, comics), `ms:N` in an
/// audiobook. Order is the server's, never a device clock: each accepted
/// write gets the server's time (`updatedAt`) and revision (`rev`), and the
/// row the server answers with replaces this device's copy. A change sends
/// the rev it was made on; a delete is a tombstone (`deleted`) the server
/// keeps, so a device that was offline cannot bring a deleted one back.
public struct Annotation: Codable, Sendable, Hashable, Identifiable {
    public enum Kind: String, Codable, Sendable { case bookmark, highlight, note }

    /// The four highlight colours.
    public enum Color: String, Codable, Sendable, CaseIterable { case yellow, green, blue, pink }

    public var id: String
    public var kind: Kind
    public var locator: String
    public var fraction: Double
    /// Where it is: the chapter, «Страница 12».
    public var label: String
    /// The highlighted text (at most `excerptMax` characters).
    public var excerpt: String
    public var note: String
    /// A `Color`'s raw value; "" for a bookmark.
    public var color: String
    public var createdAt: Date
    /// The server's time of its last accepted change (in a write: this device's time, a hint only).
    public var updatedAt: Date
    /// The server's revision (0: not on the server yet).
    public var rev: Int64
    public var deleted: Bool

    public static let excerptMax = 1000
    /// The server refuses a longer note (the web cuts it too).
    public static let noteMax = 10_000

    public init(id: String = Annotation.newID(), kind: Kind, locator: String, fraction: Double, label: String = "",
                excerpt: String = "", note: String = "", color: Color? = nil, createdAt: Date, updatedAt: Date? = nil, rev: Int64 = 0, deleted: Bool = false) {
        self.id = id
        self.kind = kind
        self.locator = locator
        self.fraction = min(1, max(0, fraction.isFinite ? fraction : 0))
        self.label = label
        self.excerpt = String(excerpt.prefix(Self.excerptMax))
        self.note = String(note.prefix(Self.noteMax))
        self.color = kind == .bookmark ? "" : (color ?? .yellow).rawValue
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.rev = rev
        self.deleted = deleted
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, locator, fraction, label, excerpt, note, color, createdAt, updatedAt, rev, deleted
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = try c.decode(Kind.self, forKey: .kind)
        locator = try c.decode(String.self, forKey: .locator)
        fraction = try c.decodeIfPresent(Double.self, forKey: .fraction) ?? 0
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        excerpt = try c.decodeIfPresent(String.self, forKey: .excerpt) ?? ""
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        color = try c.decodeIfPresent(String.self, forKey: .color) ?? ""
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        rev = try c.decodeIfPresent(Int64.self, forKey: .rev) ?? 0
        deleted = try c.decodeIfPresent(Bool.self, forKey: .deleted) ?? false
    }

    /// 32 random hex digits (the web makes the same).
    public static func newID() -> String {
        UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }

    public var highlightColor: Color? { Color(rawValue: color) }

    /// A highlight or a note (drawn over the text).
    public var isHighlight: Bool { kind != .bookmark }

    /// `other` (a row from the server) replaces this one: a later revision,
    /// or the same one deleted, or the same one at all (a later list wins).
    public func isReplaced(by other: Annotation) -> Bool {
        other.rev > rev || (other.rev == rev && (other.deleted || !deleted))
    }

    /// This device's unsent changes over the server's rows, unless the server
    /// already deleted one later than the change was made on.
    public static func overlay(_ stored: [Annotation], _ pending: [Annotation]) -> [Annotation] {
        var out = stored
        for p in pending {
            if let i = out.firstIndex(where: { $0.id == p.id }) {
                let s = out[i]
                if s.deleted && !p.deleted && s.rev > p.rev { continue }
                out[i] = p
            } else {
                out.append(p)
            }
        }
        return out
    }

    /// The edited copy, changed `at`.
    public func edited(note: String? = nil, color: Color? = nil, kind: Kind? = nil, at: Date) -> Annotation {
        var a = self
        if let note { a.note = String(note.prefix(Self.noteMax)) }
        if let color, (kind ?? a.kind) != .bookmark { a.color = color.rawValue }
        if let kind { a.kind = kind }
        a.updatedAt = at
        return a
    }

    /// The tombstone, made `at`.
    public func tombstone(at: Date) -> Annotation {
        var a = self
        a.excerpt = ""
        a.note = ""
        a.label = ""
        a.deleted = true
        a.updatedAt = at
        return a
    }

    /// Server rows, one per id: the latest revision of each; tombstones kept.
    public static func merge(_ lists: [Annotation]...) -> [Annotation] {
        var by: [String: Annotation] = [:]
        var order: [String] = []
        for list in lists {
            for a in list {
                if let have = by[a.id] {
                    if have.isReplaced(by: a) { by[a.id] = a }
                } else {
                    by[a.id] = a
                    order.append(a.id)
                }
            }
        }
        return order.compactMap { by[$0] }
    }

    /// What a reader shows: not deleted, in reading order.
    public static func live(_ list: [Annotation]) -> [Annotation] {
        list.filter { !$0.deleted }.sorted { a, b in
            if a.fraction != b.fraction { return a.fraction < b.fraction }
            if let pa = Locator.parsePage(a.locator), let pb = Locator.parsePage(b.locator), pa != pb { return pa < pb }
            if a.createdAt != b.createdAt { return a.createdAt < b.createdAt }
            return a.id < b.id
        }
    }

    /// An audiobook bookmark's place: `ms:N` → N.
    public static func milliseconds(_ locator: String) -> Int64? {
        guard locator.hasPrefix("ms:"), let n = Int64(locator.dropFirst(3)), n >= 0 else { return nil }
        return n
    }
}

extension APIClient {
    /// `GET /api/annotations/{itemId}`: the profile's annotations, tombstones included.
    public func annotations(itemId: Int64) async throws -> [Annotation] {
        struct List: Decodable { var annotations: [Annotation] }
        let list: List = try await get("/api/annotations/\(itemId)")
        return list.annotations
    }

    /// `PUT /api/annotations/{itemId}/{id}`: creates, changes or (deleted) deletes one; the row as stored.
    @discardableResult
    public func putAnnotation(itemId: Int64, _ a: Annotation) async throws -> Annotation {
        try await send("PUT", "/api/annotations/\(itemId)/\(a.id)", body: a)
    }
}
