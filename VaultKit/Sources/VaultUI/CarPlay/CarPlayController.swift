#if canImport(CarPlay) && os(iOS)
import CarPlay
import Observation
import OSLog
import SwiftUI
import UIKit
import VaultCore

/// The car's screen: `CarPage`s as CarPlay templates, over the app's one model.
@MainActor
public final class CarPlayController: NSObject {
    /// The root (the tab bar) counts: an audio app may be this deep.
    static let maxDepth = 5
    /// A tab's icon, in points (CarPlay Developer Guide).
    private static let tabSide = Tokens.Control.carTabGlyph
    /// Covers fetched at a time: a long list must not take the car's whole connection.
    private static let coversAtOnce = 4

    /// One list template and what it shows.
    final class Screen {
        let destination: CarDestination
        let template: CPListTemplate
        var page: CarPage?
        /// It has been on screen: the next time, its page is read again.
        var appeared = false
        var items: [(row: CarRow, item: CPListItem)] = []
        var load: Task<Void, Never>?
        var artwork: [Task<Void, Never>] = []

        init(destination: CarDestination, template: CPListTemplate) {
            self.destination = destination
            self.template = template
        }

        func cancel() {
            load?.cancel()
            artwork.forEach { $0.cancel() }
            artwork = []
        }
    }

    private let model: AppModel
    private let interface: CPInterfaceController
    private let catalog: CarCatalog
    private(set) var tabs: [Screen] = []
    private var pushed: [ObjectIdentifier: Screen] = [:]
    /// The last tap: an earlier one that is still loading gives way to it.
    private var tap = 0
    private var running = false
    /// The covers on hand, by their size in memory: a list may have hundreds.
    private let covers: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.totalCostLimit = 32 << 20
        return c
    }()
    /// The placeholders drawn so far: a page's rows share one.
    private(set) var tiles: [String: UIImage] = [:]
    /// The profile the pages belong to.
    private var profile: String?
    private var searchTask: Task<Void, Never>?
    private var searchArtwork: [Task<Void, Never>] = []
    private var searchDone: (([CPListItem]) -> Void)?
    private let nowPlaying: CarNowPlaying

    public init(model: AppModel, interface: CPInterfaceController) {
        self.model = model
        self.interface = interface
        catalog = CarCatalog(model: model)
        nowPlaying = CarNowPlaying(model: model)
    }

    /// CarPlay raises an exception, which ends the app, for a failed call that was given no completion.
    private static let report: (Bool, (any Error)?) -> Void = { _, error in
        if let error { Logger(subsystem: AppIdentifiers.logSubsystem, category: "carplay").error("\(error.localizedDescription, privacy: .public)") }
    }

    // MARK: lifecycle

    public func start() {
        running = true
        interface.delegate = self
        // configured at once: the system may show Now Playing without asking the app
        nowPlaying.push = { [weak self] list in
            guard let self else { return }
            Task { await self.push(list, keeping: Self.maxDepth) }
        }
        nowPlaying.back = { [weak self] in
            guard let self else { return }
            Task { await self.showNowPlaying() }
        }
        nowPlaying.openAlbum = { [weak self] id in
            guard let self else { return }
            tap += 1
            Task { await self.open(.album(id), tap: self.tap, from: CPNowPlayingTemplate.shared) }
        }
        nowPlaying.start()
        tabs = [(CarDestination.home, "house.fill"), (.library, "square.stack.fill"), (.books, "books.vertical.fill")].map { destination, symbol in
            let template = CPListTemplate(title: catalog.title(destination), sections: [])
            template.tabTitle = catalog.title(destination)
            template.tabImage = self.symbol(symbol, side: Self.tabSide).withRenderingMode(.alwaysTemplate)
            template.showsSpinnerWhileEmpty = true
            return Screen(destination: destination, template: template)
        }
        // the root goes up at once; the pages fill in when the app has started
        interface.setRootTemplate(CPTabBarTemplate(templates: tabs.map(\.template)), animated: false, completion: Self.report)
        Task {
            await model.carDidConnect()
            guard running else { return }
            profile = currentProfile
            reload()
            watchContent()
            watchPlayer()
        }
    }

    public func stop() {
        running = false
        interface.delegate = nil
        nowPlaying.stop()
        searchTask?.cancel()
        searchArtwork.forEach { $0.cancel() }
        finishSearch()
        (tabs + pushed.values).forEach { $0.cancel() }
        tabs = []
        pushed = [:]
        covers.removeAllObjects()
        Task { await model.carDidDisconnect() }
    }

    // MARK: what changes under the pages

    private var currentProfile: String {
        catalog.signedIn ? model.account?.storageKey ?? "" : ""
    }

    /// Library changes, the server lost or found, another profile, a save finished.
    private func watchContent() {
        guard running else { return }
        withObservationTracking {
            _ = (model.libraryVersion, model.serverUnavailable, model.account, model.phase, model.uiLanguageVersion)
            // the phases, not the entries: those change every second of a download
            _ = model.downloadCenter.phases
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.contentChanged()
                self?.watchContent()
            }
        }
    }

    private func contentChanged() {
        guard running, model.phase != .launching else { return }
        let now = currentProfile
        if now != profile {
            profile = now
            covers.removeAllObjects()
            // the old profile's pages go
            pushed.values.forEach { $0.cancel() }
            pushed = [:]
            tabs.forEach { $0.page = nil }
            if interface.templates.count > 1 { interface.popToRootTemplate(animated: false, completion: Self.report) }
        }
        tabs.forEach { $0.template.tabTitle = catalog.title($0.destination) }
        reload()
    }

    private func watchPlayer() {
        guard running else { return }
        withObservationTracking {
            let audio = model.audio
            _ = (audio.content, audio.currentTrack?.id, audio.book?.card.id, audio.chapterIndex, audio.isPlaying)
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.markPlaying()
                self?.watchPlayer()
            }
        }
    }

    private func markPlaying() {
        for screen in tabs + Array(pushed.values) {
            for (row, item) in screen.items {
                let playing = catalog.isPlaying(row)
                if item.isPlaying != playing { item.isPlaying = playing }
            }
        }
    }

    // MARK: pages

    private func reload() {
        (tabs + Array(pushed.values)).forEach(load)
    }

    private func load(_ screen: Screen) {
        screen.load?.cancel()
        screen.load = Task {
            let page = await catalog.page(screen.destination, limit: CPListTemplate.maximumItemCount)
            guard !Task.isCancelled, running else { return }
            show(page, on: screen)
        }
    }

    func show(_ page: CarPage, on screen: Screen) {
        screen.template.showsSpinnerWhileEmpty = false
        screen.template.emptyViewTitleVariants = page.message.map { [$0] } ?? []
        // an unchanged page stays as it is (its scroll position, its covers)
        guard page != screen.page else { return }
        screen.page = page
        screen.artwork.forEach { $0.cancel() }
        screen.artwork = []
        screen.items = []
        var covers: [Cover] = []
        let sections = page.sections.prefix(Int(CPListTemplate.maximumSectionCount)).map { section(for: $0, on: screen, &covers) }
        screen.template.updateSections(sections)
        screen.artwork = fetch(covers)
        markPlaying()
    }

    private func section(for section: CarSection, on screen: Screen, _ covers: inout [Cover]) -> CPListSection {
        switch section.style {
        case .shelf:
            // a shelf's own heading always has an arrow: one that opens nothing is the section's
            let items = [shelf(section, on: screen, &covers)]
            return section.more == nil ? CPListSection(items: items, header: section.title, sectionIndexTitle: nil) : CPListSection(items: items)
        case .rows:
            var items: [CPListItem] = []
            for row in section.rows { items.append(listItem(row, on: screen, &covers)) }
            return CPListSection(items: items, header: section.title, sectionIndexTitle: nil)
        }
    }

    /// The row's words and picture; its cover, when there is one to fetch, joins `covers`.
    private func plainItem(_ row: CarRow, _ covers: inout [Cover]) -> CPListItem {
        let art = art(for: row.art, size: CPListItem.maximumImageSize)
        let item = CPListItem(text: row.title, detailText: row.subtitle, image: art.image)
        if let load = art.load { covers.append(Cover(key: art.key, load: load) { item.setImage($0) }) }
        return item
    }

    private func listItem(_ row: CarRow, on screen: Screen, _ covers: inout [Cover]) -> CPListItem {
        let item = plainItem(row, &covers)
        if let progress = row.progress { item.playbackProgress = progress }
        if case .open = row.action { item.accessoryType = .disclosureIndicator }
        item.playingIndicatorLocation = .trailing
        item.userInfo = row.id
        item.handler = { [weak self] _, done in
            guard let self else { return done() }
            self.tapped(row.action, on: screen.template, done: done)
        }
        screen.items.append((row, item))
        return item
    }

    /// A line of covers (Apple Music's and Podcasts' shelves); its title opens the full list.
    private func shelf(_ section: CarSection, on screen: Screen, _ covers: inout [Cover]) -> CPListImageRowItem {
        let rows = Array(section.rows.prefix(Int(CPMaximumNumberOfGridImages)))
        let arts = rows.map { art(for: $0.art, size: CPListImageRowItemRowElement.maximumImageSize) }
        let elements = zip(rows, arts).map { row, art in
            CPListImageRowItemRowElement(image: art.image ?? UIImage(), title: row.title, subtitle: row.subtitle)
        }
        let item = CPListImageRowItem(text: section.more == nil ? nil : section.title, elements: elements, allowsMultipleLines: false)
        item.listImageRowHandler = { [weak self] _, index, done in
            guard let self, rows.indices.contains(index) else { return done() }
            self.tapped(rows[index].action, on: screen.template, done: done)
        }
        if let more = section.more {
            item.handler = { [weak self] _, done in
                guard let self else { return done() }
                self.tapped(.open(more), on: screen.template, done: done)
            }
        }
        for (element, art) in zip(elements, arts) {
            guard let load = art.load else { continue }
            covers.append(Cover(key: art.key, load: load) { image in
                element.image = image
                // the row redraws when its elements are assigned again
                item.elements = elements
            })
        }
        return item
    }

    // MARK: taps

    private func tapped(_ action: CarAction, on source: CPTemplate?, done: @escaping () -> Void) {
        tap += 1
        let mine = tap
        if case .search = action {
            if #available(iOS 27.0, *) { openSearch() }
            return done()
        }
        Task {
            defer { done() }
            if case .open(let destination) = action {
                await open(destination, tap: mine, from: source)
                return
            }
            let started = await catalog.perform(action)
            guard mine == tap, running else { return }
            if started {
                await showNowPlaying()
            } else if let message = model.audio.error ?? model.audio.toast {
                alert(message)
            }
        }
    }

    /// Loads the page, then pushes it: one push for quick taps, none when the driver has gone elsewhere.
    private func open(_ destination: CarDestination, tap mine: Int, from source: CPTemplate?) async {
        let top = interface.topTemplate
        let page = await catalog.page(destination, limit: CPListTemplate.maximumItemCount)
        guard mine == tap, running, interface.topTemplate === top else { return }
        let template = CPListTemplate(title: page.title, sections: [])
        let screen = Screen(destination: destination, template: template)
        pushed[ObjectIdentifier(template)] = screen
        show(page, on: screen)
        await push(template, keeping: Self.maxDepth)
    }

    /// Pushes so that the stack is `depth` deep at most (the deepest pages give way).
    private func push(_ template: CPTemplate, keeping depth: Int) async {
        while interface.templates.count >= depth, interface.templates.count > 1 {
            guard (try? await interface.popTemplate(animated: false)) == true else { break }
        }
        _ = try? await interface.pushTemplate(template, animated: true)
    }

    func showNowPlaying() async {
        let now = CPNowPlayingTemplate.shared
        if interface.topTemplate === now { return }
        if interface.templates.contains(where: { $0 === now }) {
            _ = try? await interface.pop(to: now, animated: true)
        } else {
            // one level is left for «Up Next» and the chapters above it
            await push(now, keeping: Self.maxDepth - 1)
        }
    }

    func alert(_ message: String) {
        guard interface.presentedTemplate == nil else { return }
        let ok = CPAlertAction(title: L10n.carOK, style: .default) { [weak self] _ in
            self?.interface.dismissTemplate(animated: true, completion: Self.report)
        }
        interface.presentTemplate(CPAlertTemplate(titleVariants: [message], actions: [ok]), animated: true, completion: Self.report)
    }

    // MARK: search

    @available(iOS 27.0, *)
    func openSearch() {
        let template = CPSearchTemplate()
        template.delegate = self
        Task { await push(template, keeping: Self.maxDepth - 1) }
    }

    private func finishSearch() {
        searchDone?([])
        searchDone = nil
    }

    // MARK: pictures

    /// A cover to fetch and where it goes.
    private struct Cover {
        let key: String
        let load: () async -> UIImage?
        let show: (UIImage) -> Void
    }

    /// Fetches the covers from the top, a few at a time, each one once however many rows it is for.
    private func fetch(_ wanted: [Cover]) -> [Task<Void, Never>] {
        var keys: [String] = []
        var rows: [String: [Cover]] = [:]
        for cover in wanted {
            if rows[cover.key] == nil { keys.append(cover.key) }
            rows[cover.key, default: []].append(cover)
        }
        var left = keys.makeIterator()
        return (0..<min(Self.coversAtOnce, keys.count)).map { _ in
            Task {
                while !Task.isCancelled, let key = left.next(), let same = rows[key] {
                    guard let image = await same[0].load(), !Task.isCancelled else { continue }
                    same.forEach { $0.show(image) }
                }
            }
        }
    }

    /// The placeholder now (none for a row without a picture), and the cover's load when there is one to fetch.
    private func art(for art: CarArt, size: CGSize) -> (image: UIImage?, key: String, load: (() async -> UIImage?)?) {
        let scale = carScale
        let hasCover = art.key != nil || art.ref != nil
        let key = "\(art.key ?? "")|\(art.ref ?? "")|\(Int(size.width))x\(Int(size.height))"
        if hasCover, let cached = covers.object(forKey: key as NSString) { return (cached, key, nil) }
        guard hasCover else { return (art.symbol.map { symbol($0, side: size.height) }, key, nil) }
        let placeholder = tile(symbol: art.symbol ?? "music.note", size: size, scale: scale)
        let model = model
        return (placeholder, key, { [weak self] in
            let local = model.currentLocalMedia
            let api = model.api
            let pixels = Int((max(size.width, size.height) * scale).rounded())
            let source = await NowPlayingBridge.coverSource(key: art.key ?? "", ref: art.ref, local: local, api: api, pixels: pixels)
            guard let cover = await NowPlayingBridge.loadCover(source, api: api, pixels: pixels) else { return nil }
            let image = await Self.fit(cover, size: size, scale: scale)
            self?.covers.setObject(image, forKey: key as NSString, cost: image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0)
            return image
        })
    }

    private var carScale: CGFloat { max(interface.carTraitCollection.displayScale, 1) }

    /// The symbol in the middle of a square, in the accent colour (it reads on a light and a dark
    /// screen): a bare symbol is as wide as it happens to be, so the rows' titles would not line up.
    private func symbol(_ name: String, side: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = carScale
        let config = UIImage.SymbolConfiguration(pointSize: side * Tokens.Control.carSymbolShare, weight: .medium)
        guard let glyph = UIImage(systemName: name, withConfiguration: config)?
            .withTintColor(UIColor(Tokens.Colors.accent), renderingMode: .alwaysOriginal) else { return UIImage() }
        let ratio = min(side / max(glyph.size.width, 1), side / max(glyph.size.height, 1), 1)
        let drawn = CGSize(width: glyph.size.width * ratio, height: glyph.size.height * ratio)
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            glyph.draw(in: CGRect(x: (side - drawn.width) / 2, y: (side - drawn.height) / 2, width: drawn.width, height: drawn.height))
        }
    }

    /// The symbol on a grey square, where a cover goes: drawn once for all the rows that show it.
    private func tile(symbol name: String, size: CGSize, scale: CGFloat) -> UIImage {
        let key = "\(name)|\(Int(size.width))x\(Int(size.height))|\(scale)"
        if let drawn = tiles[key] { return drawn }
        let image = Self.drawTile(symbol: name, size: size, scale: scale)
        tiles[key] = image
        return image
    }

    private static func drawTile(symbol name: String, size: CGSize, scale: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(Tokens.Colors.carPlaceholder).setFill()
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: size.width * Tokens.Control.carCoverCorner).fill()
            let config = UIImage.SymbolConfiguration(pointSize: size.width * Tokens.Control.carPlaceholderSymbolShare)
            guard let glyph = UIImage(systemName: name, withConfiguration: config)?
                .withTintColor(UIColor(Tokens.Colors.carPlaceholderSymbol), renderingMode: .alwaysOriginal) else { return }
            glyph.draw(at: CGPoint(x: (size.width - glyph.size.width) / 2, y: (size.height - glyph.size.height) / 2))
        }
    }

    /// The cover fills the square the car gives it, at the car's scale.
    @concurrent private nonisolated static func fit(_ cover: UIImage, size: CGSize, scale: CGFloat) async -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let rect = CGRect(origin: .zero, size: size)
            UIBezierPath(roundedRect: rect, cornerRadius: size.width * Tokens.Control.carCoverCorner).addClip()
            let ratio = max(size.width / max(cover.size.width, 1), size.height / max(cover.size.height, 1))
            let drawn = CGSize(width: cover.size.width * ratio, height: cover.size.height * ratio)
            cover.draw(in: CGRect(x: (size.width - drawn.width) / 2, y: (size.height - drawn.height) / 2,
                                  width: drawn.width, height: drawn.height))
        }
    }
}

// MARK: - appearing and leaving

extension CarPlayController: CPInterfaceControllerDelegate {
    public func templateWillAppear(_ aTemplate: CPTemplate, animated: Bool) {
        if let screen = pushed[ObjectIdentifier(aTemplate)], !screen.appeared {
            // just loaded for this very push
            screen.appeared = true
            return
        }
        let screen = pushed[ObjectIdentifier(aTemplate)] ?? tabs.first { $0.template === aTemplate }
        // a page the driver returns to shows what is so now
        if let screen, screen.page != nil { load(screen) }
    }

    public func templateDidDisappear(_ aTemplate: CPTemplate, animated: Bool) {
        let id = ObjectIdentifier(aTemplate)
        guard let screen = pushed[id], !interface.templates.contains(where: { $0 === aTemplate }) else { return }
        screen.cancel()
        pushed[id] = nil
    }
}

// MARK: - search

extension CarPlayController: CPSearchTemplateDelegate {
    public func searchTemplate(_ searchTemplate: CPSearchTemplate, updatedSearchText searchText: String,
                               completionHandler: @escaping ([CPListItem]) -> Void) {
        // the earlier letters' answer is not wanted: it is closed before the new one is asked
        searchTask?.cancel()
        finishSearch()
        searchDone = completionHandler
        searchTask = Task {
            let page = await catalog.search(searchText, limit: CPListTemplate.maximumItemCount)
            guard !Task.isCancelled else { return }
            searchArtwork.forEach { $0.cancel() }
            var covers: [Cover] = []
            var items: [CPListItem] = []
            for row in page.rows {
                let item = plainItem(row, &covers)
                item.userInfo = row.action
                items.append(item)
            }
            searchArtwork = fetch(covers)
            searchDone?(items)
            searchDone = nil
        }
    }

    public func searchTemplate(_ searchTemplate: CPSearchTemplate, selectedResult item: CPListItem,
                               completionHandler: @escaping () -> Void) {
        guard let action = item.userInfo as? CarAction else { return completionHandler() }
        tapped(action, on: searchTemplate, done: completionHandler)
    }
}
#endif
