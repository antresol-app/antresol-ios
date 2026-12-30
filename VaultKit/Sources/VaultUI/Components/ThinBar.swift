import SwiftUI

/// Apple Music's slim bar: no thumb, thickens while held. `fraction` is the
/// fill (0...1); `onChange` reports the finger's position while it drags and
/// `onEnd` where it let go; `onCancel` tells that the system took the touch. Not `thick`, it is the video player's timeline
/// (the Apple TV app's 8 pt, `Control.videoTrack`, one track colour).
struct ThinBar: View {
    var fraction: Double
    var buffered: Double?
    var held: Bool
    /// The full audio player's thicker bar.
    var thick = false
    /// Where the chapters after the first start (0...1): the bar is cut there.
    var cuts: [Double] = []
    var quiet = false
    var track = Tokens.Colors.mediaFill
    var onChange: (Double) -> Void
    var onEnd: (Double) -> Void
    var onCancel: () -> Void = {}

    var body: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                // the film timeline has no seekable tint: the TV app's track is one colour (and a
                // fully seekable file would show it over the whole bar)
                if let buffered, thick { Capsule().fill(Tokens.Colors.onMedia3).frame(width: w * min(max(buffered, 0), 1)) }
                if !(quiet && !held) {
                    Capsule().fill(Tokens.Colors.onMedia).frame(width: w * min(max(fraction, 0), 1))
                }
            }
            .mask { ChapterCuts(cuts: cuts) }
            .clipShape(Capsule())
            // a song's played part, over the clipped track: a blend inside the
            // clip would see only the track, not the cover's colour
            .overlay(alignment: .leading) {
                if quiet && !held {
                    Capsule().fill(Tokens.Colors.vibrantBar).frame(width: w * min(max(fraction, 0), 1))
                        .blendMode(.plusLighter)
                }
            }
            .frame(height: thick ? (held ? Tokens.Control.audioTrackHeld : Tokens.Control.audioTrack)
                   : (held ? Tokens.Control.videoTrackHeld : Tokens.Control.videoTrack))
            .motion(.easeOut(duration: Tokens.Duration.instant), value: held)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .heldDrag(onChanged: { onChange(min(max($0.location.x / w, 0), 1)) },
                      onEnded: { onEnd(min(max($0.location.x / w, 0), 1)) },
                      onCancel: onCancel)
        }
    }
}

extension View {
    /// A list that runs out softly at the bottom instead of being cut mid-row.
    func bottomFade() -> some View {
        mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.9),
                                    .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
    }
}

/// The mask of a bar cut into chapters: whole, with a narrow gap at each cut.
/// More cuts than the bar can show leave it whole.
struct ChapterCuts: View {
    var cuts: [Double]
    /// Past this many the pieces are too short to read.
    static let limit = 40

    var body: some View {
        Canvas { ctx, size in
            var path = Path(CGRect(origin: .zero, size: size))
            if cuts.count < Self.limit {
                for cut in cuts where cut > 0 && cut < 1 {
                    path = path.subtracting(Path(CGRect(x: size.width * cut - Tokens.Spacing.s0_5 / 2, y: 0,
                                                        width: Tokens.Spacing.s0_5, height: size.height)))
                }
            }
            ctx.fill(path, with: .foreground)
        }
    }
}

/// One line that scrolls sideways (a marquee) when it does not fit, as in
/// Apple Music's title and artist; it stays still when it fits or with
/// Reduce Motion (then it truncates).
struct MarqueeText: View {
    var text: String
    var font: Font
    var color: Color
    /// How far a moving line runs out into the leading margin (Apple Music).
    var bleed: CGFloat = 0
    @State private var textWidth: CGFloat = 0
    @State private var boxWidth: CGFloat = 0
    @State private var start = Date()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let gap: CGFloat = 32
    private let speed: CGFloat = 30
    private let pause: Double = 2

    private var overflows: Bool { textWidth > boxWidth + 1 && boxWidth > 0 }

    var body: some View {
        label
            .lineLimit(1)
            .opacity(overflows && !reduceMotion ? 0 : 1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(GeometryReader { g in Color.clear.onAppear { boxWidth = g.size.width }.onChange(of: g.size.width) { _, w in boxWidth = w } })
            .overlay(alignment: .leading) {
                if overflows && !reduceMotion {
                    GeometryReader { box in
                    // a slow crawl: 30 frames a second are plenty (not the display's 120)
                    TimelineView(.animation(minimumInterval: 1.0 / 30)) { ctx in
                        let cycle = Double((textWidth + gap) / speed)
                        let t = ctx.date.timeIntervalSince(start).truncatingRemainder(dividingBy: cycle + pause)
                        let x = t < pause ? 0 : -CGFloat(t - pause) * speed
                        HStack(spacing: gap) { label; label }
                            .fixedSize()
                            .offset(x: x + bleed)
                            .frame(width: box.size.width + bleed, alignment: .leading)
                            .clipped()
                            // soft at the end, and at the start once it moves (Apple Music)
                            .mask(LinearGradient(stops: [.init(color: x < 0 ? .clear : .black, location: 0),
                                                         .init(color: .black, location: bleed > 0 ? bleed / (box.size.width + bleed) : 0.06),
                                                         .init(color: .black, location: 0.94), .init(color: .clear, location: 1)],
                                                 startPoint: .leading, endPoint: .trailing))
                            .offset(x: -bleed)
                    }
                    }
                }
            }
            .background(label.fixedSize().hidden().background(GeometryReader { g in Color.clear.onAppear { textWidth = g.size.width }.onChange(of: g.size.width) { _, w in textWidth = w } }))
            .padding(.leading, bleed)
            .clipped()
            .padding(.leading, -bleed)
            .onChange(of: text) { _, _ in start = Date() }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
    }

    private var label: some View {
        Text(text).font(font).foregroundStyle(color)
    }
}

/// One line that runs out under a soft edge instead of an ellipsis, as in
/// Music's mini player; it stays sharp when it fits.
struct FadingText: View {
    var text: String
    var font: Font
    var color: Color
    @State private var textWidth: CGFloat = 0
    @State private var boxWidth: CGFloat = 0

    private var overflows: Bool { textWidth > boxWidth + 1 && boxWidth > 0 }

    var body: some View {
        // the truncated line sets the size; the whole line runs out over it
        label.lineLimit(1).hidden()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(GeometryReader { g in Color.clear.onAppear { boxWidth = g.size.width }.onChange(of: g.size.width) { _, w in boxWidth = w } })
            .overlay(alignment: .leading) {
                label.fixedSize()
                    .background(GeometryReader { g in Color.clear.onAppear { textWidth = g.size.width }.onChange(of: g.size.width) { _, w in textWidth = w } })
            }
            .clipped()
            .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: overflows ? 0.82 : 1),
                                         .init(color: overflows ? .clear : .black, location: 1)],
                                 startPoint: .leading, endPoint: .trailing))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
    }

    private var label: some View {
        Text(text).font(font).foregroundStyle(color)
    }
}
