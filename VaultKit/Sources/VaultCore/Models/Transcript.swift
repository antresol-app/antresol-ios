import Foundation

/// A piece of speech with its place; milliseconds from the start of the book.
public struct TranscriptSegment: Codable, Sendable, Hashable {
    public var startMs: Int64
    public var endMs: Int64
    public var text: String

    public init(startMs: Int64, endMs: Int64, text: String) {
        self.startMs = startMs
        self.endMs = endMs
        self.text = text
    }
}

/// `GET /api/books/{id}/transcript`.
public struct Transcript: Codable, Sendable, Hashable {
    public var language: String
    public var segments: [TranscriptSegment]

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        language = try c.decodeIfPresent(String.self, forKey: .language) ?? ""
        segments = try c.list(.segments)
    }
}

/// A paragraph of the transcript as the player shows it.
public struct TranscriptParagraph: Sendable, Hashable, Identifiable {
    public var id: Int
    /// The chapter's title above its first paragraph.
    public var heading: String?
    public var segments: [TranscriptSegment]

    public init(id: Int, heading: String?, segments: [TranscriptSegment]) {
        self.id = id
        self.heading = heading
        self.segments = segments
    }

    public var startMs: Int64 { segments.first?.startMs ?? 0 }
    public var endMs: Int64 { segments.last?.endMs ?? 0 }

    /// A silence this long starts a paragraph.
    public static let pauseMs: Int64 = 1500
    /// From this length a paragraph ends at the next sentence end, and from
    /// twice it ends anyway.
    public static let length = 280

    /// The segments as paragraphs: split at chapters, long pauses and, once
    /// long enough, sentence ends.
    public static func build(_ segments: [TranscriptSegment], chapters: [BookChapter]) -> [TranscriptParagraph] {
        let timeline = AudiobookTimeline(parts: [], chapters: chapters)
        var out: [TranscriptParagraph] = []
        var chapter: Int?
        var count = 0
        for var s in segments {
            s.text = s.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if s.text.isEmpty { continue }
            let now = timeline.chapterIndex(at: s.startMs)
            let newChapter = now != chapter
            if let last = out.last?.segments.last, !newChapter, s.startMs - last.endMs <= pauseMs,
               !(count >= length && (last.text.last.map { ".!?…»\"".contains($0) } ?? false)), count < 2 * length {
                out[out.count - 1].segments.append(s)
                count += s.text.count
            } else {
                chapter = now
                let heading = newChapter ? now.map { chapters[$0].title } : nil
                out.append(TranscriptParagraph(id: out.count, heading: heading, segments: [s]))
                count = s.text.count
            }
        }
        return out
    }

    /// The paragraph being spoken (or last spoken) at `ms`; nil before the first.
    public static func index(at ms: Int64, in paragraphs: [TranscriptParagraph]) -> Int? {
        // 1 ms of slack, like the chapters
        var low = 0, high = paragraphs.count
        while low < high {
            let mid = (low + high) / 2
            if paragraphs[mid].startMs <= ms + 1 { low = mid + 1 } else { high = mid }
        }
        return low > 0 ? low - 1 : nil
    }
}
