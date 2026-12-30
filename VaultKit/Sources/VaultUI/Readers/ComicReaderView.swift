import SwiftUI
import VaultCore

/// A comic or manga volume (web ComicReader.tsx). «Постранично»: the page
/// fits the screen, one page or a spread of two on a wide screen; taps on the
/// outer thirds and swipes follow the direction, the middle shows the panels,
/// pinch or a double tap zooms. «Лента»: one vertical ribbon. The shell
/// (ReaderChrome with `ComicProgress`) is ReaderScreen's.
struct ComicReaderView: View {
    @Bindable var reader: ReaderModel
    var comic: ComicReaderModel
    @Environment(\.displayScale) private var displayScale

    /// The pages' area (the whole screen: they ignore the safe area) in pixels.
    private func stagePixels(_ geo: GeometryProxy) -> ArtworkPipeline.PixelSize {
        let insets = geo.safeAreaInsets
        return ArtworkPipeline.PixelSize(width: Int(((geo.size.width + insets.leading + insets.trailing) * displayScale).rounded(.up)),
                                         height: Int(((geo.size.height + insets.top + insets.bottom) * displayScale).rounded(.up)))
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Tokens.Colors.stage.ignoresSafeArea()
                if comic.paging.mode == .paged {
                    ComicStage(comic: comic, onCenterTap: { reader.toggleChrome() })
                        .ignoresSafeArea()
                } else {
                    ComicRibbon(comic: comic, onTap: { reader.toggleChrome() }, onNext: { reader.openNextVolume() })
                        .ignoresSafeArea()
                }
            }
            .onAppear {
                comic.wide = geo.size.width >= Tokens.Reader.wideWidth
                comic.displayScale = displayScale
                comic.stagePixels = stagePixels(geo)
                comic.start()
            }
            .onChange(of: geo.size.width) { _, w in comic.wide = w >= Tokens.Reader.wideWidth }
            .onChange(of: stagePixels(geo)) { _, pixels in comic.stagePixels = pixels }
            #if os(iOS)
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                comic.memoryWarning()
            }
            #endif
        }
    }
}

/// One page (or the failure, or a placeholder of the page's shape).
struct ComicPageView: View {
    var comic: ComicReaderModel
    var index: Int

    var body: some View {
        switch comic.images[index] {
        case .loaded(let image, _)?:
            image.resizable()
                .aspectRatio(contentMode: .fit)
                .accessibilityLabel(L10n.pageAria(index + 1))
        case .failed?:
            Button { comic.retry(index) } label: {
                VStack(spacing: Tokens.Spacing.s2) {
                    Image(systemName: "exclamationmark.triangle").font(Tokens.Typography.symbol)
                    Text(L10n.pageFailed(index + 1)).font(Tokens.Typography.caption)
                }
                .foregroundStyle(Tokens.Colors.label2)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .buttonStyle(.plain)
            .aspectRatio(comic.ratio(index), contentMode: .fit)
        case nil:
            Tokens.Colors.fill4
                .aspectRatio(comic.ratio(index), contentMode: .fit)
                .overlay { ProgressView().tint(Tokens.Colors.label2) }
        }
    }
}

/// «Постранично»: the screen's pages, fit to the stage, with taps, swipes,
/// pinch and double-tap zoom.
struct ComicStage: View {
    var comic: ComicReaderModel
    var onCenterTap: () -> Void
    @State private var scale: CGFloat = 1
    @State private var baseScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var baseOffset: CGSize = .zero
    @State private var anchor: UnitPoint = .center
    @GestureState private var dragging = false

    /// Read off the main actor too (the page decode's size limit).
    nonisolated static let maxZoom: CGFloat = 4
    static let doubleTapZoom: CGFloat = 2.5
    static let swipeDistance: CGFloat = 50

    /// Right to left: the first page of a spread is on the right.
    private var ordered: [Int] {
        comic.paging.direction == .rtl ? comic.paging.shown.reversed() : comic.paging.shown
    }

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                ForEach(Array(ordered.enumerated()), id: \.element) { pos, i in
                    ComicPageView(comic: comic, index: i)
                        .frame(maxWidth: .infinity, maxHeight: .infinity,
                               alignment: ordered.count == 1 ? .center : (pos == 0 ? .trailing : .leading))
                }
            }
            .scaleEffect(scale, anchor: anchor)
            .offset(offset)
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(taps(width: geo.size.width, size: geo.size))
            .simultaneousGesture(magnify(size: geo.size))
            .simultaneousGesture(drag(size: geo.size))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L10n.comicStageAria(comic.title, comic.paging.label))
        }
        .onChange(of: comic.paging.page) { resetZoom() }
        .onChange(of: comic.paging.mode) { resetZoom() }
        // the finger is off (or the system took it): the next drag goes on from here
        .onChange(of: dragging) { _, on in if !on { baseOffset = offset } }
    }

    private func taps(width: CGFloat, size: CGSize) -> some Gesture {
        SpatialTapGesture(count: 2)
            .onEnded { e in
                if scale > 1 {
                    resetZoom()
                } else {
                    anchor = UnitPoint(x: e.location.x / max(1, size.width), y: e.location.y / max(1, size.height))
                    scale = Self.doubleTapZoom
                    baseScale = scale
                    comic.zoom = scale
                }
            }
            .exclusively(before: SpatialTapGesture(count: 1).onEnded { e in
                // zoomed: taps do not turn
                guard scale <= 1 else { return }
                let x = e.location.x
                let zone: ReaderTapZone = x < width / 3 ? .left : x > width * 2 / 3 ? .right : .center
                if zone == .center { onCenterTap() } else { comic.tap(zone) }
            })
    }

    private func magnify(size: CGSize) -> some Gesture {
        MagnifyGesture()
            .onChanged { v in
                scale = min(Self.maxZoom, max(1, baseScale * v.magnification))
                // zoomed out, the page has less room
                offset = clamp(offset, size)
            }
            .onEnded { _ in
                if scale <= 1.02 {
                    resetZoom()
                } else {
                    baseScale = scale
                    // a drag still under way counts from its own start
                    if !dragging { baseOffset = offset }
                    // the pinch is over: the page is decoded for this zoom
                    comic.zoom = scale
                }
            }
    }

    private func drag(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .updating($dragging) { _, on, _ in on = true }
            .onChanged { v in
                guard scale > 1 else { return }
                offset = clamp(CGSize(width: baseOffset.width + v.translation.width, height: baseOffset.height + v.translation.height), size)
            }
            .onEnded { v in
                guard scale <= 1 else { return }
                // a swipe turns the page: towards the reading direction is forward
                let dx = v.translation.width, dy = v.translation.height
                if abs(dx) > Self.swipeDistance && abs(dx) > abs(dy) * 1.5 { comic.swipe(Double(dx)) }
            }
    }

    private func clamp(_ o: CGSize, _ size: CGSize) -> CGSize {
        Self.panned(o, scale: scale, anchor: anchor, size: size)
    }

    /// The offset kept where the zoomed page still covers the stage. It is
    /// scaled about `anchor`, so off the centre one side has further to go.
    nonisolated static func panned(_ o: CGSize, scale: CGFloat, anchor: UnitPoint, size: CGSize) -> CGSize {
        let w = (scale - 1) * size.width, h = (scale - 1) * size.height
        return CGSize(width: min(max(o.width, -w * (1 - anchor.x)), w * anchor.x),
                      height: min(max(o.height, -h * (1 - anchor.y)), h * anchor.y))
    }

    private func resetZoom() {
        scale = 1
        baseScale = 1
        offset = .zero
        baseOffset = .zero
        anchor = .center
        comic.zoom = 1
    }
}

/// «Лента»: every page in one vertical column; the page at the top of the
/// screen is the position.
struct ComicRibbon: View {
    var comic: ComicReaderModel
    var onTap: () -> Void
    var onNext: () -> Void
    @State private var position = ScrollPosition(idType: Int.self)

    var body: some View {
        ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
                ForEach(0..<comic.paging.count, id: \.self) { i in
                    ComicPageView(comic: comic, index: i)
                        .frame(maxWidth: Tokens.Control.pageWidth)
                        .frame(maxWidth: .infinity)
                        .id(i)
                        .onAppear { comic.need(Array(i...min(comic.paging.count - 1, i + ComicPaging.preload))) }
                }
                if comic.nextId > 0 {
                    ActionButton(L10n.nextVolumeTitle, role: .primary, action: onNext)
                        .padding(.vertical, Tokens.Spacing.s10)
                }
            }
            .scrollTargetLayout()
        }
        .scrollPosition($position, anchor: .top)
        .onTapGesture(perform: onTap)
        .onAppear { position.scrollTo(id: comic.paging.page, anchor: .top) }
        .onChange(of: position.viewID(type: Int.self)) { _, id in
            if let id { comic.ribbonShown(page: id) }
        }
        .onChange(of: comic.paging.page) { _, page in
            // the slider moved the position: scroll there
            if position.viewID(type: Int.self) != page { position.scrollTo(id: page, anchor: .top) }
        }
        .accessibilityLabel(L10n.comicRibbonAria(comic.title))
    }
}
