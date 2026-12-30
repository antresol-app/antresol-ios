import Foundation
import Testing
import VaultCore
@testable import VaultUI

/// Records the calls a reader sends to the bundle.
@MainActor
final class FakeReaderControl: ReaderControl {
    var calls: [ReaderCall] = []
    func send(_ call: ReaderCall) { calls.append(call) }
}

@MainActor
@Suite(.serialized) struct ReaderModelTests {
    /// Saves recorded by the fake services.
    @MainActor final class Saves {
        var positions: [ReadingPosition] = []
        var ok = true
    }

    private func book(locator: String? = nil) -> BookDetail {
        BookDetail(card: Card(id: 5, kind: "book", title: "Крошечная книга"), kind: "book",
                   files: [BookFile(id: 7, format: "EPUB", size: 2305)], readFileId: 7,
                   progress: locator.map { BookProgress(fraction: 0.1, locator: $0) })
    }

    /// The annotations the fake services keep (the server's copy is `remote`).
    @MainActor final class Notes {
        var local: [Annotation] = []
        var remote: [Annotation]?
        var written: [Annotation] = []
        /// The server refuses every write.
        var refuse = false
        var store: ReaderAnnotations {
            ReaderAnnotations(local: { Annotation.live(self.local) },
                              refresh: { self.remote.map { Annotation.live(Annotation.merge(self.local, $0)) } },
                              write: { a in
                                  self.written.append(a)
                                  if self.refuse { return AnnotationWrite(current: a, refused: true) }
                                  // the server's row: its revision
                                  var stored = a
                                  stored.rev = Int64(self.written.count)
                                  self.local = Annotation.merge(self.local, [stored])
                                  return AnnotationWrite(current: stored, refused: false)
                              },
                              failed: { [] })
        }
    }

    private func makeReader(_ saves: Saves, book: BookDetail? = nil, offline: Bool = false, notes: Notes? = nil) -> ReaderModel {
        let b = book ?? self.book()
        var services = ReaderServices(
            loadBook: { b },
            record: { pos, _ in saves.positions.append(pos) },
            send: { saves.ok },
            source: FakeBookSource(),
            defaults: UserDefaults(suiteName: UUID().uuidString)!
        )
        services.debounce = .milliseconds(50)
        services.chromeDelay = .milliseconds(50)
        services.offline = { offline }
        services.annotations = notes?.store
        return ReaderModel(bookId: b.card.id, services: services)
    }

    private func settle() async { try? await Task.sleep(for: .milliseconds(200)) }

    private func until(_ condition: () -> Bool) async {
        await eventually { condition() }
    }

    @Test func readerCommandTarget() async throws {
        let model = AppModel(defaults: UserDefaults(suiteName: UUID().uuidString)!, tokens: MemoryTokenStore())
        let reader = makeReader(Saves())
        let control = FakeReaderControl()
        reader.control = control
        model.present(reader)
        model.readerAppeared()
        #expect(model.commandTarget === reader)
        #expect(model.hasCommandTarget)
        reader.step(1)
        reader.step(-1)
        reader.togglePlay()
        #expect(control.calls == [.next, .prev, .next])
        #expect(control.calls.map(\.script) == ["vault.next()", "vault.prev()", "vault.next()"])
        reader.close()
        #expect(model.reader == nil)
        #expect(model.commandTarget == nil)
        #expect(!model.hasCommandTarget)
    }

    /// ui-app-3: «Поиск по книге» is up: the menu's plain Space and ←/→ must
    /// not take the keys typed into its field. ⌘W still closes the reader.
    @Test func searchSheetReleasesPlainKeys() async throws {
        let model = AppModel(defaults: UserDefaults(suiteName: UUID().uuidString)!, tokens: MemoryTokenStore())
        let reader = makeReader(Saves())
        reader.control = FakeReaderControl()
        model.present(reader)
        model.readerAppeared()
        func enabled(_ title: String) -> Bool? { MacCommands.bindings(model: model).first { $0.title == title }?.enabled }
        #expect(enabled(L10n.play) == true)
        reader.sheet = .search
        #expect(!model.hasCommandTarget)
        #expect(enabled(L10n.play) == false)
        #expect(enabled(L10n.back) == false)
        #expect(enabled(L10n.nextUp) == false)
        #expect(enabled(L10n.close) == true)
        #expect(model.commandTarget === reader)
        reader.sheet = nil
        #expect(model.hasCommandTarget)
        #expect(enabled(L10n.play) == true)
        reader.close()
    }

    @Test func readyOpensTheBookAtTheSavedPosition() async throws {
        let reader = makeReader(Saves(), book: book(locator: "epubcfi(/6/4!/4/2)"))
        let control = FakeReaderControl()
        reader.control = control
        await reader.load()
        reader.handle(.ready)
        guard case .open(let req) = try #require(control.calls.first) else {
            Issue.record("no open: \(control.calls)")
            return
        }
        #expect(req.url == "vault-reader://app/book/7")
        #expect(req.format == "EPUB")
        #expect(req.locator == "epubcfi(/6/4!/4/2)")
        #expect(req.prefs == ReaderPrefs())
    }

    @Test func readerSavesOnlyAfterAMove() async throws {
        let saves = Saves()
        let reader = makeReader(saves)
        reader.control = FakeReaderControl()
        await reader.load()
        reader.handle(.ready)
        reader.handle(.relocate(cfi: "epubcfi(/6/2!/4,/2,/6/1:43)", fraction: 0, chapter: "Глава первая"))
        // a re-layout at the same place (prefs, rotation) is not a move
        reader.handle(.relocate(cfi: "epubcfi(/6/2!/4,/2,/4/1:20)", fraction: 0, chapter: "Глава первая"))
        await settle()
        #expect(saves.positions.isEmpty)
        #expect(reader.chapter == "Глава первая")
        #expect(reader.fraction == 0)

        reader.step(1)
        reader.handle(.relocate(cfi: "epubcfi(/6/4!/4,/2,/6/1:43)", fraction: 0.5, chapter: "Глава вторая"))
        await until { !saves.positions.isEmpty }
        #expect(saves.positions == [ReadingPosition(locator: "epubcfi(/6/4!/4,/2,/6/1:43)", fraction: 0.5)])
    }

    @Test func settlingOpenPositionIsNotAMove() async throws {
        let saves = Saves()
        let reader = makeReader(saves)
        reader.control = FakeReaderControl()
        await reader.load()
        // foliate reports a coarse point first, then the settled page
        reader.handle(.relocate(cfi: "epubcfi(/6/2!/4)", fraction: 0.5, chapter: ""))
        reader.handle(.relocate(cfi: "epubcfi(/6/2!/4,/2,/6/1:43)", fraction: 0.5, chapter: ""))
        await settle()
        #expect(saves.positions.isEmpty)
        // a reopen goes to the settled page
        let control = FakeReaderControl()
        reader.control = control
        reader.handle(.ready)
        guard case .open(let req) = control.calls.first else { Issue.record("no open"); return }
        #expect(req.locator == "epubcfi(/6/2!/4,/2,/6/1:43)")
    }

    @Test func swipeInsideTheOpeningElementIsAMove() async throws {
        let saves = Saves()
        let reader = makeReader(saves)
        reader.control = FakeReaderControl()
        await reader.load()
        // the opening page starts at a whole element...
        reader.handle(.relocate(cfi: "epubcfi(/6/2!/4,/2,/2/18/1:10)", fraction: 0, chapter: ""))
        // ...and a swipe (no tap, no command) lands on a page that starts inside it
        reader.handle(.relocate(cfi: "epubcfi(/6/2!/4,/2/18/1:50,/2/30/1:5)", fraction: 0.1, chapter: ""))
        await until { !saves.positions.isEmpty }
        #expect(saves.positions.map(\.locator) == ["epubcfi(/6/2!/4,/2/18/1:50,/2/30/1:5)"])
    }

    /// The web content process died before any move: the reloaded page
    /// settles again (a coarse point, then the page), which is not a move.
    @Test func crashReloadSettlesAgainWithoutASave() async throws {
        let saves = Saves()
        let reader = makeReader(saves, book: book(locator: "epubcfi(/6/4!/4/2/6)"))
        reader.control = FakeReaderControl()
        await reader.load()
        reader.handle(.ready)
        reader.handle(.relocate(cfi: "epubcfi(/6/4!/4/2/6)", fraction: 0.4, chapter: ""))
        reader.handle(.relocate(cfi: "epubcfi(/6/4!/4,/2/6,/2/8/1:20)", fraction: 0.4, chapter: ""))
        // the page reloads after a crash and opens there again
        reader.handle(.ready)
        reader.handle(.relocate(cfi: "epubcfi(/6/4!/4/2)", fraction: 0.4, chapter: ""))
        reader.handle(.relocate(cfi: "epubcfi(/6/4!/4,/2/6,/2/8/1:20)", fraction: 0.4, chapter: ""))
        await settle()
        #expect(saves.positions.isEmpty)
        // a page turned after that is still a move
        reader.handle(.relocate(cfi: "epubcfi(/6/6!/4,/2,/2/4/1:3)", fraction: 0.6, chapter: ""))
        await until { !saves.positions.isEmpty }
        #expect(saves.positions.map(\.fraction) == [0.6])
    }

    @Test func readerSwipeCountsAsMove() async throws {
        let saves = Saves()
        let reader = makeReader(saves)
        reader.control = FakeReaderControl()
        await reader.load()
        reader.handle(.relocate(cfi: "epubcfi(/6/2!/4,/2,/6/1:43)", fraction: 0, chapter: ""))
        // no command from the app: foliate turned the page on a swipe
        reader.handle(.relocate(cfi: "epubcfi(/6/4!/4,/2,/6/1:43)", fraction: 0.5, chapter: ""))
        await until { !saves.positions.isEmpty }
        #expect(saves.positions.map(\.fraction) == [0.5])
    }

    @Test func readerCloseFlushes() async throws {
        let saves = Saves()
        let reader = makeReader(saves)
        var closed = false
        reader.onClose = { closed = true }
        reader.control = FakeReaderControl()
        await reader.load()
        reader.handle(.relocate(cfi: "epubcfi(/6/2!/4/2)", fraction: 0, chapter: ""))
        reader.handle(.tap(.right))
        reader.handle(.relocate(cfi: "epubcfi(/6/4!/4/2)", fraction: 0.5, chapter: ""))
        reader.close()
        #expect(closed)
        await reader.saveTask?.value
        #expect(saves.positions.map(\.locator) == ["epubcfi(/6/4!/4/2)"])
        await settle()
        #expect(saves.positions.count == 1)
    }

    @Test func readerShowsNoteAfterTwoFailedSaves() async throws {
        let saves = Saves()
        saves.ok = false
        let reader = makeReader(saves)
        reader.control = FakeReaderControl()
        await reader.load()
        reader.handle(.relocate(cfi: "epubcfi(/6/2!/4/2)", fraction: 0, chapter: ""))
        reader.handle(.tap(.right))
        reader.handle(.relocate(cfi: "epubcfi(/6/4!/4/2)", fraction: 0.5, chapter: ""))
        await until { saves.positions.count == 1 }
        await reader.saveTask?.value
        #expect(reader.saveNote == nil)
        reader.handle(.tap(.left))
        reader.handle(.relocate(cfi: "epubcfi(/6/2!/4/2)", fraction: 0, chapter: ""))
        await until { reader.saveNote != nil }
        #expect(reader.saveNote == L10n.positionNotSaved)
        #expect(reader.chromeVisible)
        saves.ok = true
        reader.step(1)
        reader.handle(.relocate(cfi: "epubcfi(/6/4!/4/2)", fraction: 0.5, chapter: ""))
        await until { reader.saveNote == nil }
        #expect(reader.saveNote == nil)
    }

    /// ui-players-3: reading a saved book offline. Every save reaches the
    /// local queue but cannot be sent: that is not a failure, so no
    /// «Позиция не сохранена» note and the panels still hide.
    @Test func offlineSavesDoNotPinThePanels() async throws {
        let saves = Saves()
        saves.ok = false
        let reader = makeReader(saves, offline: true)
        reader.control = FakeReaderControl()
        await reader.load()
        reader.handle(.relocate(cfi: "epubcfi(/6/2!/4/2)", fraction: 0, chapter: ""))
        for (cfi, fraction) in [("epubcfi(/6/4!/4/2)", 0.5), ("epubcfi(/6/6!/4/2)", 0.7), ("epubcfi(/6/8!/4/2)", 0.9)] {
            reader.handle(.tap(.right))
            reader.handle(.relocate(cfi: cfi, fraction: fraction, chapter: ""))
            let n = saves.positions.count
            await until { saves.positions.count > n }
            await reader.saveTask?.value
        }
        #expect(saves.positions.count == 3)
        #expect(reader.saveNote == nil)
        await until { !reader.chromeVisible }
        #expect(!reader.chromeVisible) // auto-hide still works
        reader.handle(.tap(.center))
        #expect(reader.chromeVisible)
        reader.handle(.tap(.center))
        #expect(!reader.chromeVisible)
    }

    @Test func readerChromeTapsAndAutoHide() async throws {
        let reader = makeReader(Saves())
        reader.control = FakeReaderControl()
        await reader.load()
        reader.handle(.relocate(cfi: "epubcfi(/6/2!/4/2)", fraction: 0, chapter: ""))
        #expect(reader.chromeVisible)
        await until { !reader.chromeVisible }
        #expect(!reader.chromeVisible) // auto-hide
        reader.handle(.tap(.center))
        #expect(reader.chromeVisible)
        reader.handle(.tap(.center))
        #expect(!reader.chromeVisible)
        reader.handle(.tap(.center))
        reader.sheet = .toc
        await settle()
        #expect(reader.chromeVisible) // a sheet keeps the panels up
    }

    @Test func heldScrubberKeepsThePanels() async throws {
        let reader = makeReader(Saves())
        reader.control = FakeReaderControl()
        await reader.load()
        reader.handle(.relocate(cfi: "epubcfi(/6/2!/4/2)", fraction: 0, chapter: ""))
        reader.scrubberHeld = true
        await settle()
        #expect(reader.chromeVisible) // a slow drag never loses the scale
        reader.handle(.tap(.center))
        #expect(reader.chromeVisible)
        reader.scrubberHeld = false
        #expect(reader.chromeVisible) // the timer starts over on let-go
        await until { !reader.chromeVisible }
        #expect(!reader.chromeVisible)
    }

    @Test func readerSearchCollectsBatches() async throws {
        let reader = makeReader(Saves())
        let control = FakeReaderControl()
        reader.control = control
        await reader.load()
        reader.search("книга")
        #expect(reader.searchState == .busy)
        #expect(control.calls.last == .search("книга"))
        let hit = ReaderSearchHit(cfi: "epubcfi(/6/2!/4/4,/1:4,/1:9)", excerpt: .init(pre: "Это ", match: "книга", post: ""))
        reader.handle(.search([hit], done: false))
        reader.handle(.search([hit], done: true))
        #expect(reader.searchState == .done(query: "книга"))
        #expect(reader.searchResults.count == 2)
        reader.pick(hit)
        #expect(control.calls.last == .goTo(hit.cfi))
        #expect(reader.sheet == nil)
    }

    @Test func readerPrefsAreSavedAndSent() async throws {
        let reader = makeReader(Saves())
        let control = FakeReaderControl()
        reader.control = control
        await reader.load()
        reader.prefs = ReaderPrefs(theme: .quiet)
        #expect(control.calls.last == .setPrefs(ReaderPrefs(theme: .quiet)))
        #expect(ReaderPrefs.load(from: reader.services.defaults).theme == .quiet)
    }

    /// «Оригинал» follows the dark appearance (like Books): the page gets
    /// the night rendering, the stored prefs keep «Оригинал».
    @Test func originalFollowsDarkAppearance() async throws {
        let reader = makeReader(Saves())
        let control = FakeReaderControl()
        reader.control = control
        await reader.load()
        #expect(reader.pageTheme == .original)
        reader.systemDark = true
        #expect(reader.pageTheme == .night)
        #expect(control.calls.last == .setPrefs(ReaderPrefs(theme: .night)))
        #expect(ReaderPrefs.load(from: reader.services.defaults).theme == .original)
        // a fixed theme does not change with the appearance
        reader.prefs = ReaderPrefs(theme: .paper)
        #expect(reader.pageTheme == .paper)
        let count = control.calls.count
        reader.systemDark = false
        #expect(control.calls.count == count)
        // «Жирная» in the dark: a bold black page
        reader.prefs = ReaderPrefs(theme: .bold)
        reader.systemDark = true
        #expect(control.calls.last == .setPrefs(ReaderPrefs(theme: .night, bold: true)))
        // the open request carries the rendered prefs
        reader.handle(.ready)
        let open = control.calls.compactMap { call -> ReaderOpenRequest? in
            if case .open(let req) = call { return req }
            return nil
        }.last
        #expect(open?.prefs == ReaderPrefs(theme: .night, bold: true))
    }

    @Test func pageNumbersComeFromRelocate() async throws {
        let reader = makeReader(Saves())
        reader.control = FakeReaderControl()
        await reader.load()
        reader.handle(.ready)
        reader.handle(.relocate(cfi: "epubcfi(/6/2!/4,/2,/6/1:43)", fraction: 0.03, chapter: "Глава первая",
                                info: ReaderPageInfo(page: 12, pages: 340, chapterLeft: 4)))
        #expect(reader.chromeState.pageText == "12 из 340")
        #expect(reader.chromeState.chapterLeftText == "Осталось 4 страницы в главе")
        #expect(abs(reader.scrubberFraction - 11.0 / 339.0) < 1e-9)
        reader.handle(.relocate(cfi: "epubcfi(/6/2!/4,/2,/6/1:43)", fraction: 0.5, chapter: "", info: ReaderPageInfo(page: 1, pages: 1)))
        #expect(reader.scrubberFraction == 0)
        reader.handle(.relocate(cfi: "epubcfi(/6/2!/4,/2,/6/1:43)", fraction: 0.03, chapter: "Глава первая",
                                info: ReaderPageInfo(page: 12, pages: 340)))
        #expect(reader.scrubLabel(0.5) == "170 из 340")
        #expect(reader.scrubLabel(0) == "1 из 340")
    }

    @Test func bookmarksAreKeptPerBook() async throws {
        let notes = Notes()
        let reader = makeReader(Saves(), notes: notes)
        let control = FakeReaderControl()
        reader.control = control
        await reader.load()
        reader.handle(.ready)
        let range = "epubcfi(/6/4!/4,/2/1:0,/6/1:43)"
        reader.handle(.relocate(cfi: range, fraction: 0.25, chapter: "Глава вторая"))
        #expect(!reader.isBookmarked)
        #expect(reader.currentLocator == "epubcfi(/6/4!/4/2/1:0)")
        reader.toggleBookmark()
        #expect(reader.isBookmarked)
        #expect(reader.bookmarks.items.map(\.label) == ["Глава вторая"])
        #expect(control.calls.last == .setBookmarks(["epubcfi(/6/4!/4/2/1:0)"]))
        // kept and sent as an annotation
        await until { notes.written.count == 1 }
        #expect(notes.written.first?.kind == .bookmark && notes.written.first?.locator == "epubcfi(/6/4!/4/2/1:0)")
        #expect(notes.written.first?.label == "Глава вторая")
        // the next page has no mark; foliate names the marks on a page
        reader.handle(.relocate(cfi: "epubcfi(/6/4!/4,/8/1:0,/12/1:3)", fraction: 0.3, chapter: "Глава вторая"))
        #expect(!reader.isBookmarked)
        reader.handle(.relocate(cfi: range, fraction: 0.25, chapter: "Глава вторая",
                                info: ReaderPageInfo(marks: ["epubcfi(/6/4!/4/2/1:0)"])))
        #expect(reader.isBookmarked)
        reader.toggleBookmark()
        #expect(!reader.isBookmarked)
        #expect(reader.bookmarks.items.isEmpty)
        await until { notes.written.count == 2 }
        #expect(notes.written.last?.deleted == true)
        // a reopened book sends its bookmarks with the open
        reader.toggleBookmark()
        control.calls = []
        reader.handle(.ready)
        #expect(control.calls.contains(.setBookmarks(["epubcfi(/6/4!/4/2/1:0)"])))
        // a bookmark in «Содержание» goes there
        reader.go(toBookmark: reader.bookmarks.items[0])
        #expect(control.calls.last == .goTo("epubcfi(/6/4!/4/2/1:0)"))
    }

    /// A change the server refuses stays, marked, and the bottom bar says so.
    @Test func refusedAnnotationIsShown() async throws {
        let notes = Notes()
        notes.refuse = true
        let reader = makeReader(Saves(), notes: notes)
        reader.control = FakeReaderControl()
        await reader.load()
        reader.handle(.ready)
        reader.handle(.relocate(cfi: "epubcfi(/6/4!/4,/2/1:0,/6/1:43)", fraction: 0.25, chapter: "Глава"))
        reader.toggleBookmark()
        await reader.writeTask?.value
        let id = try #require(reader.annotations.first?.id)
        #expect(reader.failedAnnotations == [id])
        #expect(reader.chromeState.note == L10n.annotationNotSaved)
        #expect(reader.isBookmarked) // still shown here
    }

    /// The server's list arriving after a change made on this screen keeps the change.
    @Test func refreshKeepsChangesMadeMeanwhile() async throws {
        let notes = Notes()
        notes.remote = []
        let reader = makeReader(Saves(), notes: notes)
        reader.control = FakeReaderControl()
        await reader.load()
        reader.handle(.ready)
        reader.handle(.relocate(cfi: "epubcfi(/6/4!/4,/2/1:0,/6/1:43)", fraction: 0.25, chapter: "Глава"))
        reader.toggleBookmark()
        await reader.refreshTask?.value
        #expect(reader.bookmarks.items.count == 1)
    }

    /// With VoiceOver on, the shell never hides on its own.
    @Test func voiceOverKeepsChrome() async throws {
        let reader = makeReader(Saves())
        reader.control = FakeReaderControl()
        await reader.load()
        reader.handle(.ready)
        reader.handle(.relocate(cfi: "epubcfi(/6/2!/4,/2,/6/1:43)", fraction: 0, chapter: ""))
        reader.keepsChrome = true
        await settle()
        #expect(reader.chromeVisible)
        reader.hideChrome()
        reader.step(1)
        #expect(reader.chromeVisible)
        reader.keepsChrome = false
        await settle()
        #expect(!reader.chromeVisible)
    }

    /// The book opens with this device's annotations, then the server's
    /// (a highlight made on another device is drawn).
    @Test func annotationsLoadAndSync() async throws {
        let notes = Notes()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        notes.local = [Annotation(kind: .bookmark, locator: "epubcfi(/6/4!/4/2/1:0)", fraction: 0.1, label: "A", createdAt: t0)]
        let other = Annotation(kind: .highlight, locator: "epubcfi(/6/4!/4,/2/1:0,/2/1:9)", fraction: 0.1, excerpt: "Слово",
                               color: .green, createdAt: t0)
        notes.remote = [other]
        let reader = makeReader(Saves(), notes: notes)
        let control = FakeReaderControl()
        reader.control = control
        await reader.load()
        #expect(reader.bookmarks.items.count == 1)
        await until { reader.highlights.count == 1 }
        reader.handle(.ready)
        #expect(control.calls.contains(.setHighlights([ReaderHighlight(id: other.id, locator: other.locator, color: "green", note: false)])))
        #expect(control.calls.contains(.setBookmarks(["epubcfi(/6/4!/4/2/1:0)"])))
    }

    /// Select text → «Выделить» in a colour → a highlight; a tap on it →
    /// «Заметка» turns it into a note; «Убрать выделение» deletes it.
    @Test func highlightsAndNotes() async throws {
        let notes = Notes()
        let reader = makeReader(Saves(), notes: notes)
        let control = FakeReaderControl()
        reader.control = control
        await reader.load()
        reader.handle(.ready)
        reader.handle(.relocate(cfi: "epubcfi(/6/4!/4,/2/1:0,/6/1:43)", fraction: 0.25, chapter: "Глава вторая"))
        let range = "epubcfi(/6/4!/4,/2/1:3,/2/1:9)"
        let rect = ReaderRect(x: 100, y: 300, width: 80, height: 20)
        reader.handle(.selection(ReaderSelection(cfi: range, text: "словом", rect: rect)))
        #expect(reader.textMenu == .selection(ReaderSelection(cfi: range, text: "словом", rect: rect)))
        reader.highlight(.blue)
        #expect(reader.textMenu == nil)
        #expect(reader.highlights.map(\.excerpt) == ["словом"])
        #expect(reader.highlights.first?.label == "Глава вторая")
        #expect(control.calls.contains(.clearSelection))
        let id = try #require(reader.highlights.first?.id)
        #expect(control.calls.last == .setHighlights([ReaderHighlight(id: id, locator: range, color: "blue", note: false)]))
        // the server's row (its revision) replaces the copy
        await reader.writeTask?.value
        #expect(reader.highlights.first?.rev == 1)

        reader.handle(.highlightTap(id: id, locator: range, rect: rect))
        guard case .highlight(let a, _)? = reader.textMenu else {
            Issue.record("no menu for the tapped highlight")
            return
        }
        reader.noteFromMenu()
        #expect(reader.sheet == .note)
        #expect(reader.noteDraft == .annotation(a))
        reader.saveNote("  мысль ", color: .pink)
        #expect(reader.sheet == nil)
        #expect(reader.highlights.first?.kind == .note && reader.highlights.first?.note == "мысль" && reader.highlights.first?.color == "pink")
        #expect(control.calls.last == .setHighlights([ReaderHighlight(id: id, locator: range, color: "pink", note: true)]))
        await reader.writeTask?.value
        // the edit was sent on the revision it was made on
        #expect(notes.written.last?.rev == 1)

        reader.removeAnnotation(try #require(reader.highlights.first))
        #expect(reader.highlights.isEmpty)
        await until { notes.written.count == 3 }
        #expect(notes.written.map(\.kind) == [.highlight, .note, .note])
        #expect(notes.written.last?.deleted == true)

        // a tap elsewhere closes a menu over the text and drops the selection
        reader.handle(.selection(ReaderSelection(cfi: range, text: "словом", rect: rect)))
        reader.handle(.tap(.center))
        #expect(reader.textMenu == nil)
        #expect(control.calls.last == .clearSelection)
    }

    /// The menu keeps the shell up; a tap anywhere closes it first.
    @Test func menuKeepsChromeAndCloses() async throws {
        let reader = makeReader(Saves())
        let control = FakeReaderControl()
        reader.control = control
        await reader.load()
        reader.handle(.ready)
        reader.handle(.relocate(cfi: "epubcfi(/6/2!/4,/2,/6/1:43)", fraction: 0, chapter: ""))
        #expect(reader.chromeVisible)
        reader.menuOpen = true
        #expect(reader.chromeState.menuOpen)
        await settle()
        #expect(reader.chromeVisible)
        reader.handle(.tap(.center))
        #expect(!reader.menuOpen)
        #expect(reader.chromeVisible)
        reader.handle(.tap(.center))
        #expect(!reader.chromeVisible)
        reader.toggleChrome()
        #expect(reader.chromeVisible)
        // Esc closes the menu first, then reports nothing left to close
        reader.menuOpen = true
        #expect(reader.escape())
        #expect(!reader.menuOpen)
        #expect(!reader.escape())
        // a sheet from the menu closes the menu
        reader.menuOpen = true
        reader.sheet = .settings
        #expect(!reader.menuOpen)
        reader.sheet = nil
        // the scrubber jumps to a fraction
        reader.scrub(to: 0.5)
        #expect(control.calls.last == .goToFraction(0.5))
        reader.scrub(to: 3)
        #expect(control.calls.last == .goToFraction(1))
    }

    @Test func readerErrorShowsMessage() async throws {
        let reader = makeReader(Saves())
        await reader.load()
        reader.handle(.error("book: HTTP 500"))
        #expect(reader.status == .failed(L10n.bookBroken))
    }

    @Test func readerUnsupportedFormat() async throws {
        // PDF and comics have their own readers; a format nobody opens is «not here»
        let doc = BookDetail(card: Card(id: 6, kind: "book", title: "DOC"), kind: "book",
                             files: [BookFile(id: 9, format: "DOC", size: 1)], readFileId: 9)
        let reader = makeReader(Saves(), book: doc)
        await reader.load()
        #expect(reader.status == .unsupported(.init(title: L10n.bookNotHere, text: L10n.bookNotHereHint)))
    }

    /// A flush that hangs until released.
    @MainActor final class Gate {
        private var waiting: [CheckedContinuation<Void, Never>] = []
        private var open = false
        func wait() async {
            if open { return }
            await withCheckedContinuation { waiting.append($0) }
        }
        func release() {
            open = true
            waiting.forEach { $0.resume() }
            waiting = []
        }
    }

    @Test(.timeLimit(.minutes(1))) func hungFlushDoesNotDelayTheQueue() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "vault-reader-\(UUID().uuidString)/progress.json")
        let clock = ServerClock(defaults: UserDefaults(suiteName: UUID().uuidString)!, serverId: "s")
        let sync = ProgressSync(file: file, clock: clock)
        let gate = Gate()
        let b = book()
        var services = ReaderServices(
            loadBook: { b },
            record: { pos, at in
                await sync.record(PendingProgress(itemId: 5, userId: 1, at: at, locator: pos.locator, fraction: pos.fraction))
            },
            send: {
                await gate.wait() // the server never answers
                return false
            },
            source: FakeBookSource(),
            defaults: UserDefaults(suiteName: UUID().uuidString)!
        )
        services.debounce = .milliseconds(30)
        let reader = ReaderModel(bookId: 5, services: services)
        reader.control = FakeReaderControl()
        await reader.load()
        func queued() async -> String? { await sync.pending().first?.locator }

        reader.handle(.relocate(cfi: "epubcfi(/6/2!/4/2)", fraction: 0, chapter: ""))
        reader.step(1)
        reader.handle(.relocate(cfi: "epubcfi(/6/4!/4/2)", fraction: 0.3, chapter: ""))
        await until { reader.recordTask != nil }
        await reader.recordTask?.value
        #expect(await queued() == "epubcfi(/6/4!/4/2)")
        // its flush hangs; the next position still reaches the queue
        reader.step(1)
        reader.handle(.relocate(cfi: "epubcfi(/6/6!/4/2)", fraction: 0.6, chapter: ""))
        await eventually { await queued() == "epubcfi(/6/6!/4/2)" }
        #expect(await queued() == "epubcfi(/6/6!/4/2)")
        // and so does the close position, on disk
        reader.step(1)
        reader.handle(.relocate(cfi: "epubcfi(/6/8!/4/2)", fraction: 0.9, chapter: ""))
        reader.close()
        func onDisk() async -> [String?] { await ProgressSync(file: file, clock: clock).pending().map(\.locator) }
        await eventually { await onDisk() == ["epubcfi(/6/8!/4/2)"] }
        #expect(await onDisk() == ["epubcfi(/6/8!/4/2)"])
        gate.release()
        await reader.saveTask?.value
    }

    @Test func reopenGoesToTheLatestPosition() async throws {
        let reader = makeReader(Saves(), book: book(locator: "epubcfi(/6/2!/4/2)"))
        let control = FakeReaderControl()
        reader.control = control
        await reader.load()
        reader.handle(.ready)
        reader.handle(.relocate(cfi: "epubcfi(/6/2!/4/2)", fraction: 0, chapter: ""))
        reader.step(1)
        reader.handle(.relocate(cfi: "epubcfi(/6/4!/4/2)", fraction: 0.5, chapter: ""))
        // the web content process died; the reloaded page says ready again
        reader.handle(.ready)
        let opens = control.calls.compactMap { call -> String?? in
            if case .open(let req) = call { return .some(req.locator) }
            return nil
        }
        #expect(opens == [.some("epubcfi(/6/2!/4/2)"), .some("epubcfi(/6/4!/4/2)")])
    }
}
