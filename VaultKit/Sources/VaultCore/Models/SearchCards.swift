import Foundation

// The cards of the apps' protocol: an addon may answer a search text with
// them beside its titles. The app knows nothing of what a card stands for:
// it shows the addon's words and passes `way` and `ref` back as they came.

/// A card of `GET x/app/search`: one thing with one button.
public struct SearchCard: Decodable, Sendable, Hashable, Identifiable {
    /// Opaque: sent with the first step, the state question and a cancel.
    public var ref: String
    /// Opaque: sent with every call, and the key of the card's state.
    public var way: String
    /// The button's words.
    public var label: String
    public var title: String
    public var detail: String?
    /// An absolute URL or a path on the server.
    public var poster: String?
    /// The library's item of what the card stands for, when there is one.
    public var libraryItemId: Int64?
    /// Which library page `libraryItemId` opens: `book`, `audiobook` or
    /// `album`; without it, the video page.
    public var libraryKind: String?
    /// The picture's shape: `portrait` (a book's cover) or `square` (an
    /// album's); without it, wide.
    public var art: String?
    /// Where the card's way stood when the search answered.
    public var state: WayState?

    public var id: String { ref }

    public init(ref: String, way: String, label: String, title: String, detail: String? = nil, poster: String? = nil,
                libraryItemId: Int64? = nil, libraryKind: String? = nil, art: String? = nil, state: WayState? = nil) {
        self.ref = ref
        self.way = way
        self.label = label
        self.title = title
        self.detail = detail
        self.poster = poster
        self.libraryItemId = libraryItemId
        self.libraryKind = libraryKind
        self.art = art
        self.state = state
    }

    private enum CodingKeys: String, CodingKey { case ref, way, label, title, detail, poster, libraryItemId, libraryKind, art, state }

    /// A card without a ref, a way, a button's words or a title does not
    /// decode (the list drops it).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ref = try c.decode(String.self, forKey: .ref)
        way = try c.decode(String.self, forKey: .way)
        label = try c.decode(String.self, forKey: .label).trimmingCharacters(in: .whitespacesAndNewlines)
        title = try c.decode(String.self, forKey: .title).trimmingCharacters(in: .whitespacesAndNewlines)
        guard [ref, way, label, title].allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            throw DecodingError.dataCorruptedError(forKey: .ref, in: c, debugDescription: "not a card")
        }
        detail = try? c.text(.detail)
        poster = try? c.text(.poster)
        libraryItemId = (try? c.decodeIfPresent(Int64.self, forKey: .libraryItemId)).flatMap { $0 > 0 ? $0 : nil }
        libraryKind = try? c.text(.libraryKind)
        art = try? c.text(.art)
        state = try? c.decodeIfPresent(WayState.self, forKey: .state)
    }
}

/// `POST x/app/step`, `run` and `cancel` for a card: its way and a ref (the
/// card's own, or the one of the row chosen).
public struct CardCall: Encodable, Sendable, Hashable {
    public var way: String
    public var ref: String

    public init(way: String, ref: String) {
        self.way = way
        self.ref = ref
    }
}
