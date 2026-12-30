import Foundation

/// A subtitle cue: seconds on the file's timeline and plain text.
public struct Cue: Sendable, Hashable {
    public var start: Double
    public var end: Double
    public var text: String

    public init(start: Double, end: Double, text: String) {
        self.start = start
        self.end = end
        self.text = text
    }
}

/// A minimal WebVTT parser (web timeline.ts `parseVtt`): cue timings and
/// plain text, markup removed. The server always serves WebVTT.
public enum VTT {
    public static func parse(_ text: String) -> [Cue] {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var out: [Cue] = []
        for block in normalized.split(separator: /\n{2,}/) {
            let lines = block.split(separator: "\n", omittingEmptySubsequences: false)
            guard let ti = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let halves = lines[ti].split(separator: "-->", maxSplits: 1, omittingEmptySubsequences: false)
            guard halves.count == 2,
                  let start = time(halves[0]),
                  let endToken = halves[1].split(whereSeparator: \.isWhitespace).first,
                  let end = time(endToken)
            else { continue }
            let body = lines[(ti + 1)...].joined(separator: "\n")
            let cueText = decodeEntities(body.replacing(/<[^>]*>/, with: "")).trimmingCharacters(in: .whitespacesAndNewlines)
            if !cueText.isEmpty { out.append(Cue(start: start, end: end, text: cueText)) }
        }
        return out.sorted { $0.start < $1.start }
    }

    /// `01:02:03.500`, `02:03.500` (a comma works too; 1–3 fraction digits).
    static func time(_ s: Substring) -> Double? {
        guard let m = s.trimmingCharacters(in: .whitespaces).wholeMatch(of: /(?:(\d+):)?(\d{1,2}):(\d{2})[.,](\d{1,3})/),
              let minutes = Double(m.output.2), let seconds = Double(m.output.3)
        else { return nil }
        let hours = m.output.1.flatMap { Double($0) } ?? 0
        let digits = String(m.output.4)
        let millis = Double(digits.padding(toLength: 3, withPad: "0", startingAt: 0)) ?? 0
        return hours * 3600 + minutes * 60 + seconds + millis / 1000
    }

    private static let entities = ["&amp;": "&", "&lt;": "<", "&gt;": ">", "&nbsp;": " ", "&quot;": "\"", "&#39;": "'"]

    private static func decodeEntities(_ s: String) -> String {
        s.replacing(/&(amp|lt|gt|nbsp|quot|#39);/) { m in entities[String(m.output.0)] ?? String(m.output.0) }
    }
}

extension Array where Element == Cue {
    /// The cues shown at `t` (start ≤ t < end).
    public func active(at t: Double) -> [Cue] {
        filter { $0.start <= t && t < $0.end }
    }
}
