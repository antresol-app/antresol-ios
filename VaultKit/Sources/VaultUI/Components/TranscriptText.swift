import SwiftUI
import VaultCore

/// A paragraph: what was said up to `spokenMs` bright, the rest dim.
struct TranscriptText: View {
    var paragraph: TranscriptParagraph
    var spokenMs: Int64?

    static func attributed(_ paragraph: TranscriptParagraph, spokenMs: Int64?) -> AttributedString {
        var out = AttributedString()
        for (i, s) in paragraph.segments.enumerated() {
            var piece = AttributedString((i > 0 ? " " : "") + s.text)
            piece.foregroundColor = spokenMs.map { s.startMs <= $0 + 1 } == true ? Tokens.Colors.onMedia : Tokens.Colors.onMedia3
            out += piece
        }
        return out
    }

    var body: some View {
        Text(Self.attributed(paragraph, spokenMs: spokenMs))
            .font(Tokens.Typography.transcript)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
    }
}
