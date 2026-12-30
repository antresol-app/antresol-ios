import PDFKit
import SwiftUI
import VaultCore

/// What the reader asks of the PDF view: page turns (←/→, Space), the
/// zoom of «−» / «+» / «По ширине», the scrubber's and the contents' jumps,
/// the outline and the search.
@MainActor
public protocol PDFControl: AnyObject {
    func next()
    func previous()
    func zoomIn()
    func zoomOut()
    func fitWidth()
    /// 1-based.
    func go(toPage page: Int)
    /// The outline as contents entries (`page:N` hrefs).
    func outline() -> [ReaderTocEntry]
    /// Searches for a word or phrase off the main thread (PDFKit's
    /// `beginFindString`): the hits arrive in batches, highlighted, the last
    /// batch with `done`; at most `PDFReaderView.maxHits`. A new search or
    /// `clearSearch` cancels the running one.
    func search(_ query: String, onHits: @escaping @MainActor ([ReaderSearchHit], _ done: Bool) -> Void)
    /// Shows the hit at `index` of the last search.
    func showHit(_ index: Int)
    func clearSearch()
}

/// A PDF in PDFKit (web PdfReader.tsx): one continuous vertical column of
/// pages, scaled to the width, on the night page. It opens at the saved
/// page, then reports the page on screen (`page:N`) and whether the end of
/// the document is visible.
struct PDFReaderView {
    /// The document on disk (PDFKit reads pages as it needs them).
    var url: URL
    /// The 1-based page to open at, for a document of `total` pages.
    var startPage: (_ total: Int) -> Int
    var onOpened: (_ total: Int) -> Void
    var onFailed: () -> Void
    var onShown: (_ page: Int, _ total: Int, _ atEnd: Bool) -> Void
    /// A tap on the page (the panels show or hide).
    var onTap: () -> Void
    var onControl: (PDFControl) -> Void

    static let zoomStep: CGFloat = 1.2
    static let maxHits = 300
    /// The shell's round «✕» (44 pt and a margin) the restored page starts below.
    static let chromeHeight = Tokens.Control.readerCloseRoom

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor
    final class Coordinator: NSObject, PDFControl {
        weak var view: PDFView?
        var parent: PDFReaderView?
        private var observers: [NSObjectProtocol] = []
        /// Reports start once the saved page is on screen.
        private var restored = false
        private var lastReport: (Int, Bool)?
        private var hits: [PDFSelection] = []
        /// The running search's observers and its unsent hits.
        private var findObservers: [NSObjectProtocol] = []
        private var pending: [ReaderSearchHit] = []

        func open(_ view: PDFView, parent: PDFReaderView) {
            self.view = view
            self.parent = parent
            guard let doc = PDFDocument(url: parent.url), doc.pageCount > 0, !doc.isLocked else {
                // after this update pass: the reader's state changes
                DispatchQueue.main.async { parent.onFailed() }
                return
            }
            view.document = doc
            let total = doc.pageCount
            for name in [Notification.Name.PDFViewPageChanged, .PDFViewVisiblePagesChanged, .PDFViewScaleChanged] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: view, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.report() }
                })
            }
            parent.onControl(self)
            DispatchQueue.main.async { [weak self] in
                guard let self, let view = self.view else { return }
                let start = parent.startPage(total)
                if start > 1, let page = doc.page(at: start - 1) {
                    view.go(to: page)
                    // the page's top just below the panels (web: offsetTop − 64)
                    Self.lift(view, by: PDFReaderView.chromeHeight)
                }
                parent.onOpened(total)
                self.restored = true
                self.report()
            }
        }

        /// Scrolls the document back by `points` (towards its start).
        static func lift(_ view: PDFView, by points: CGFloat) {
            #if os(iOS)
            guard let scroll = view.subviews.compactMap({ $0 as? UIScrollView }).first else { return }
            let y = max(-scroll.adjustedContentInset.top, scroll.contentOffset.y - points - view.safeAreaInsets.top)
            scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: y), animated: false)
            #else
            guard let scroll = view.documentView?.enclosingScrollView else { return }
            let clip = scroll.contentView
            var origin = clip.bounds.origin
            origin.y += clip.isFlipped ? -points : points
            clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: origin, size: clip.bounds.size)).origin)
            scroll.reflectScrolledClipView(clip)
            #endif
        }

        func close() {
            clearSearch()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
        }

        /// The current page and whether the bottom of the last page is visible.
        func report() {
            guard restored, let view, let doc = view.document, let page = view.currentPage else { return }
            let n = doc.index(for: page) + 1
            let end = atEnd(view, doc)
            guard lastReport.map({ $0 != (n, end) }) ?? true else { return }
            lastReport = (n, end)
            parent?.onShown(n, doc.pageCount, end)
        }

        private func atEnd(_ view: PDFView, _ doc: PDFDocument) -> Bool {
            guard let last = doc.page(at: doc.pageCount - 1), view.visiblePages.contains(last) else { return false }
            let r = view.convert(last.bounds(for: view.displayBox), from: last)
            #if os(macOS)
            return view.isFlipped ? r.maxY <= view.bounds.maxY + 2 : r.minY >= view.bounds.minY - 2
            #else
            return r.maxY <= view.bounds.maxY + 2
            #endif
        }

        @objc func tapped() { parent?.onTap() }

        // MARK: PDFControl

        func next() {
            guard let view, view.canGoToNextPage else { return }
            view.goToNextPage(nil)
        }

        func previous() {
            guard let view, view.canGoToPreviousPage else { return }
            view.goToPreviousPage(nil)
        }

        func zoomIn() { zoom(by: PDFReaderView.zoomStep) }
        func zoomOut() { zoom(by: 1 / PDFReaderView.zoomStep) }

        func fitWidth() {
            view?.autoScales = true
        }

        func go(toPage page: Int) {
            guard let view, let doc = view.document, doc.pageCount > 0,
                  let target = doc.page(at: min(max(1, page), doc.pageCount) - 1) else { return }
            view.go(to: target)
        }

        func outline() -> [ReaderTocEntry] {
            guard let doc = view?.document, let root = doc.outlineRoot else { return [] }
            var items: [ReaderTocEntry] = []
            func walk(_ node: PDFOutline, depth: Int) {
                for i in 0..<node.numberOfChildren {
                    guard let child = node.child(at: i) else { continue }
                    if let page = child.destination?.page {
                        let label = (child.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        items.append(ReaderTocEntry(label: label.isEmpty ? L10n.pageAria(doc.index(for: page) + 1) : label,
                                                    href: Locator.page(doc.index(for: page) + 1), depth: depth))
                    }
                    walk(child, depth: depth + 1)
                }
            }
            walk(root, depth: 0)
            return items
        }

        func search(_ query: String, onHits: @escaping @MainActor ([ReaderSearchHit], _ done: Bool) -> Void) {
            clearSearch()
            guard let view, let doc = view.document else {
                onHits([], true)
                return
            }
            var finished = false
            let finish: @MainActor () -> Void = { [weak self] in
                guard let self, !finished else { return }
                finished = true
                self.endFind(doc)
                onHits(self.pending, true)
                self.pending = []
            }
            let center = NotificationCenter.default
            nonisolated(unsafe) let pdf = doc
            let pdfView = view
            // PDFKit searches on its own thread; the observers run on the main queue
            findObservers.append(center.addObserver(forName: .PDFDocumentDidFindMatch, object: pdf, queue: .main) { [weak self] note in
                // posted on the main queue (`queue: .main`): the selection is not shared
                nonisolated(unsafe) let found = note.userInfo?["PDFDocumentFoundSelection"] as? PDFSelection
                MainActor.assumeIsolated {
                    guard let self, !finished, let found else { return }
                    self.hits.append(found)
                    self.pending.append(Self.hit(found, index: self.hits.count - 1, query: query, doc: pdf))
                    pdfView.highlightedSelections = self.hits
                    if self.hits.count >= PDFReaderView.maxHits {
                        finish()
                    } else if self.pending.count >= 20 {
                        onHits(self.pending, false)
                        self.pending = []
                    }
                }
            })
            findObservers.append(center.addObserver(forName: .PDFDocumentDidEndFind, object: pdf, queue: .main) { _ in
                MainActor.assumeIsolated { finish() }
            })
            pdf.beginFindString(query, withOptions: [.caseInsensitive, .diacriticInsensitive])
        }

        /// A hit and the line around it.
        private static func hit(_ sel: PDFSelection, index: Int, query: String, doc: PDFDocument) -> ReaderSearchHit {
            let match = sel.string ?? query
            let line = sel.copy() as? PDFSelection
            line?.extendForLineBoundaries()
            let text = (line?.string ?? match).replacingOccurrences(of: "\n", with: " ")
            let excerpt: ReaderSearchHit.Excerpt
            if let r = text.range(of: match, options: [.caseInsensitive, .diacriticInsensitive]) {
                excerpt = .init(pre: String(text[..<r.lowerBound]), match: String(text[r]), post: String(text[r.upperBound...]))
            } else {
                excerpt = .init(pre: "", match: match, post: "")
            }
            let page = sel.pages.first.map { doc.index(for: $0) + 1 } ?? 1
            return ReaderSearchHit(cfi: Locator.page(page) + "#\(index)", excerpt: excerpt)
        }

        /// Stops listening (and searching).
        private func endFind(_ doc: PDFDocument?) {
            findObservers.forEach(NotificationCenter.default.removeObserver)
            findObservers = []
            if doc?.isFinding == true { doc?.cancelFindString() }
        }

        func showHit(_ index: Int) {
            guard let view, hits.indices.contains(index) else { return }
            let hit = hits[index]
            view.currentSelection = hit
            view.go(to: hit)
        }

        func clearSearch() {
            endFind(view?.document)
            pending = []
            hits = []
            view?.highlightedSelections = nil
            view?.clearSelection()
        }

        private func zoom(by factor: CGFloat) {
            guard let view else { return }
            let scale = min(view.maxScaleFactor, max(view.minScaleFactor, view.scaleFactor * factor))
            view.autoScales = false
            view.scaleFactor = scale
        }
    }

    @MainActor
    static func makePDFView(_ coordinator: Coordinator, parent: PDFReaderView) -> PDFView {
        let view = PDFView()
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.autoScales = true
        view.displaysPageBreaks = true
        #if os(iOS)
        view.backgroundColor = .black
        let tap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.tapped))
        tap.cancelsTouchesInView = false
        view.addGestureRecognizer(tap)
        #else
        view.backgroundColor = .black
        let click = NSClickGestureRecognizer(target: coordinator, action: #selector(Coordinator.tapped))
        click.delaysPrimaryMouseButtonEvents = false
        view.addGestureRecognizer(click)
        #endif
        coordinator.open(view, parent: parent)
        return view
    }
}

#if os(iOS)
extension PDFReaderView: UIViewRepresentable {
    func makeUIView(context: Context) -> PDFView { Self.makePDFView(context.coordinator, parent: self) }
    func updateUIView(_ view: PDFView, context: Context) { context.coordinator.parent = self }
    static func dismantleUIView(_ view: PDFView, coordinator: Coordinator) { coordinator.close() }
}
#else
extension PDFReaderView: NSViewRepresentable {
    func makeNSView(context: Context) -> PDFView { Self.makePDFView(context.coordinator, parent: self) }
    func updateNSView(_ view: PDFView, context: Context) { context.coordinator.parent = self }
    static func dismantleNSView(_ view: PDFView, coordinator: Coordinator) { coordinator.close() }
}
#endif
