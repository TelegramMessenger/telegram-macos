import CoreGraphics
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class InstantViewFlowTests: XCTestCase {
    private enum LegacyBehavior {
        static let open = "showInstantPage pushes a different article into the open window, brings it to the front and deminiaturizes it; the article already shown is ignored."
        static let back = "The back button shows only with article history and pops the article stack."
        static let share = "Share sends the loaded article's URL to the share picker in the Instant View window; nothing happens without a loaded URL."
        static let browser = "Open in Safari hands the loaded URL to the external link handler, then pops the stack or closes the window at the root; nothing happens without a loaded URL."
        static let font = "The options menu lists San Francisco and Georgia with the saved font checked and saves the chosen font preference."
        static let keys = "Up and Down scroll the article; Space and Shift-Space scroll down and up, in full screen too, when scrolling by space is on, and close the window otherwise."
        static let escape = "Escape leaves full screen, or closes the window when not in full screen."
        static let close = "Closing the window in full screen leaves full screen first and closes after the transition; closeInstantView closes at once."
        static let stack = "Pushing slides the new article in from the right edge while the previous one moves a third of the width to the left (0.4 s spring); going back reverses it and the page above leaves at the right edge."
        static let browserKeys = "In the browser tab Escape goes back through the article history and closes the tab at the root; Space and Shift-Space always scroll, in full screen too, and never close."
        static let chrome = "The title follows the article, the border shows once the article scrolls, and the progress line shows while the article loads."
    }

    func testOpeningDeduplicatesCurrentArticleAndBackPopsOnlyFromHistory() throws {
        let view = try Reader()
        XCTAssertNil(view.element("back"))
        XCTAssertEqual(view.element("title")?.style.text, "First site")
        view.handle("openPage", [.string("0:1")])
        XCTAssertEqual(view.calls, [])
        view.handle("openPage", [.string("0:2")])
        XCTAssertEqual(view.calls, [.init("push", [.string("0:2")])], LegacyBehavior.open)

        view.update(["id": .string("0:2"), "websiteName": .string("Second site"), "stackDepth": .int(2)])
        XCTAssertEqual(view.element("title")?.style.text, "Second site")
        try view.tap("back")
        XCTAssertEqual(view.calls.last, .init("back"), LegacyBehavior.back)
        view.update(["id": .string("0:1"), "websiteName": .string("First site"), "stackDepth": .int(1)])
        XCTAssertNil(view.element("back"))
        XCTAssertEqual(view.element("title")?.style.text, "First site")
    }

    func testShareUsesLoadedArticleURLWithoutPoppingAndIgnoresMissingURL() throws {
        let view = try Reader()
        try view.tap("share")
        XCTAssertEqual(view.calls, [])
        view.url = "https://example.com/first"
        try view.tap("share")
        XCTAssertEqual(view.calls, [.init("share", [.string("https://example.com/first")])], LegacyBehavior.share)
        XCTAssertEqual(view.runtime.value(of: "closing"), .bool(false))
    }

    func testBrowserHandoffPopsStackOrClosesRootAndIgnoresMissingURL() throws {
        let view = try Reader()
        try view.tap("browser")
        view.runReplies()
        XCTAssertEqual(view.calls, [])

        view.url = "https://example.com/second"
        view.update(["id": .string("0:2"), "stackDepth": .int(2)])
        try view.tap("browser")
        view.runReplies()
        XCTAssertEqual(view.calls, [.init("browser", [.string("https://example.com/second")]), .init("back")])

        view.calls.removeAll()
        view.url = "https://example.com/first"
        view.update(["id": .string("0:1"), "stackDepth": .int(1)])
        try view.tap("browser")
        view.runReplies()
        XCTAssertEqual(view.calls, [.init("browser", [.string("https://example.com/first")]), .init("done")], LegacyBehavior.browser)
    }

    func testBrowserReplyCannotPopANewerArticle() throws {
        let view = try Reader()
        view.url = "https://example.com/first"
        try view.tap("browser")
        view.update(["id": .string("0:2"), "stackDepth": .int(2)])
        view.runReplies()
        XCTAssertEqual(view.calls, [.init("browser", [.string("https://example.com/first")])])
    }

    func testOptionsReflectPersistedFontAndBothChoicesWriteTheirExactValue() throws {
        let view = try Reader()
        try view.tap("options")
        XCTAssertEqual(view.menuEvent, "fontPicked")
        XCTAssertEqual(view.menu.map(\.title), ["San Francisco", "Georgia"])
        XCTAssertEqual(view.menu.map(\.reply), [.string("sanFrancisco"), .string("georgia")])
        XCTAssertEqual(view.menu.map(\.checked), [true, false])
        view.choose("georgia")
        XCTAssertEqual(view.calls, [.init("setSerif", [.bool(true)])])
        XCTAssertEqual(view.runtime.value(of: "serif"), .bool(true))

        try view.tap("options")
        XCTAssertEqual(view.menu.map(\.checked), [false, true])
        view.choose("sanFrancisco")
        view.choose("invalid")
        XCTAssertEqual(view.calls, [.init("setSerif", [.bool(true)]), .init("setSerif", [.bool(false)])], LegacyBehavior.font)
        XCTAssertEqual(view.runtime.value(of: "serif"), .bool(false))
    }

    func testArrowsAndSpaceFollowWindowModeAndScrollingPreference() throws {
        let view = try Reader()
        for key in ["up", "down", "space", "shiftSpace", "left"] {
            view.handle("key", [.string(key)])
        }
        XCTAssertEqual(view.calls, [
            .init("scroll", [.string("up")]), .init("scroll", [.string("down")]),
            .init("scroll", [.string("down")]), .init("scroll", [.string("up")]), .init("pass")
        ])

        view.calls.removeAll()
        view.update(["fullScreen": .bool(true)])
        for key in ["up", "down", "space", "shiftSpace"] {
            view.handle("key", [.string(key)])
        }
        XCTAssertEqual(view.calls, [
            .init("scroll", [.string("up")]), .init("scroll", [.string("down")]),
            .init("scroll", [.string("down")]), .init("scroll", [.string("up")])
        ], LegacyBehavior.keys)

        view.calls.removeAll()
        view.update(["spaceScroll": .bool(false)])
        view.handle("key", [.string("space")])
        XCTAssertEqual(view.calls, [.init("exitFullScreen")])
        view.update(["fullScreen": .bool(false)])
        view.handle("key", [.string("shiftSpace")])
        view.handle("key", [.string("space")])
        XCTAssertEqual(view.calls, [.init("exitFullScreen"), .init("done"), .init("done")], LegacyBehavior.keys)
    }

    func testEscapeLeavesFullScreenAndThenClosesTheWindow() throws {
        let view = try Reader()
        view.update(["fullScreen": .bool(true)])
        view.handle("key", [.string("escape")])
        XCTAssertEqual(view.calls, [.init("exitFullScreen")])
        XCTAssertEqual(view.runtime.value(of: "closing"), .bool(false))
        view.update(["fullScreen": .bool(false)])
        XCTAssertEqual(view.calls, [.init("exitFullScreen")])
        view.handle("key", [.string("escape")])
        XCTAssertEqual(view.calls, [.init("exitFullScreen"), .init("done")], LegacyBehavior.escape)
    }

    func testWindowCloseWaitsForFullScreenExitAndExternalDismissClosesImmediately() throws {
        let windowed = try Reader()
        windowed.handle("closeWindow")
        XCTAssertEqual(windowed.calls, [.init("done")])

        let fullScreen = try Reader()
        fullScreen.update(["fullScreen": .bool(true)])
        fullScreen.handle("closeWindow")
        fullScreen.handle("closeWindow")
        fullScreen.handle("openPage", [.string("0:2")])
        fullScreen.update(["progress": .double(0.5)])
        XCTAssertEqual(fullScreen.calls, [.init("exitFullScreen")])
        XCTAssertEqual(fullScreen.runtime.value(of: "closing"), .bool(true))
        fullScreen.update(["fullScreen": .bool(false)])
        XCTAssertEqual(fullScreen.calls, [.init("exitFullScreen"), .init("done")])

        let external = try Reader()
        external.update(["fullScreen": .bool(true)])
        external.handle("dismiss")
        XCTAssertEqual(external.calls, [.init("done")], LegacyBehavior.close)
    }

    func testPagesSlideFromTheRightAndTheBehindPageMovesAThirdLeft() throws {
        let view = try Reader()
        view.runtime.set("width", .int(900))
        _ = view.runtime.flush()
        let layout = LayoutEngine(measurer: FixedMeasurer())
        view.setPages([("p1", 1), ("p2", 2)])
        layout.layout(view.runtime.root, in: CGSize(width: 900, height: 600))
        XCTAssertEqual(view.element("page-p1")?.style.offsetX, -240, LegacyBehavior.stack)
        XCTAssertEqual(view.element("page-p2")?.style.offsetX, 720)
        view.setPages([("p1", 1), ("p2", 0)])
        XCTAssertEqual(view.element("page-p2")?.style.offsetX, 0)
        XCTAssertEqual(view.element("pages")?.style.offsetX, 90)
        XCTAssertEqual(view.element("pages")?.style.offsetY, 50)
        XCTAssertNotNil(view.element("gutterLeading"))
        XCTAssertNotNil(view.element("gutterTrailing"))
        view.setPages([("p1", 0)])
        XCTAssertNil(view.element("page-p2"))
    }

    func testBrowserModeHasNoChromeAndKeysFollowTheBrowserTab() throws {
        let view = try Reader()
        view.runtime.set("windowed", .bool(false))
        _ = view.runtime.flush()
        XCTAssertNil(view.element("title"))
        XCTAssertNil(view.element("back"))
        XCTAssertNil(view.element("gutterLeading"))
        XCTAssertEqual(view.element("pages")?.style.offsetX, 0)
        XCTAssertEqual(view.element("pages")?.style.offsetY, 0)
        view.update(["stackDepth": .int(2)])
        view.handle("key", [.string("escape")])
        XCTAssertEqual(view.calls, [.init("back")])
        view.calls.removeAll()
        view.update(["stackDepth": .int(1)])
        view.handle("key", [.string("escape")])
        XCTAssertEqual(view.calls, [.init("done")])
        view.calls.removeAll()
        view.update(["spaceScroll": .bool(true), "fullScreen": .bool(false)])
        view.handle("key", [.string("space")])
        view.handle("key", [.string("shiftSpace")])
        XCTAssertEqual(view.calls, [.init("scroll", [.string("down")]), .init("scroll", [.string("up")])], LegacyBehavior.browserKeys)
        view.calls.removeAll()
        view.update(["fullScreen": .bool(true)])
        view.handle("key", [.string("space")])
        view.handle("key", [.string("shiftSpace")])
        XCTAssertEqual(view.calls, [.init("scroll", [.string("down")]), .init("scroll", [.string("up")])], LegacyBehavior.browserKeys)
    }

    func testScrollBorderAndProgressFollowSourceAndSourcesTearDown() throws {
        let view = try Reader()
        XCTAssertEqual(view.element("border")?.style.opacity, 0)
        XCTAssertNil(view.element("progress"))
        view.update(["scrolled": .bool(true), "progress": .double(0.4)])
        XCTAssertEqual(view.element("border")?.style.opacity, 1)
        XCTAssertNotNil(view.element("progress"))
        view.update(["progress": .int(1)])
        XCTAssertNil(view.element("progress"))
        view.update(["progress": .double(0.07)])
        XCTAssertNotNil(view.element("progress"))
        view.update(["scrolled": .bool(false), "progress": .int(0)])
        XCTAssertEqual(view.element("border")?.style.opacity, 0, LegacyBehavior.chrome)
        XCTAssertNil(view.element("progress"))
        view.runtime.stopSources()
        XCTAssertEqual(view.cancellations, ["reader", "pages", "serif"])
    }

    func testHeaderUsesLegacyButtonPositionsAndProgressBand() throws {
        let view = try Reader()
        let layout = LayoutEngine(measurer: FixedMeasurer())
        view.update(["stackDepth": .int(2), "progress": .double(0.4)])
        for width in [500, 720, 901] {
            view.runtime.set("width", .int(width))
            _ = view.runtime.flush()
            layout.layout(view.runtime.root, in: CGSize(width: width, height: 50))
            for (id, x) in [("back", 86), ("browser", width - 129), ("share", width - 89), ("options", width - 49)] {
                let box = frameInHeader(try XCTUnwrap(view.element(id)))
                XCTAssertEqual(box, CGRect(x: x, y: 10, width: 30, height: 30), id)
            }
            let indicator = try XCTUnwrap(view.element("progress"))
            XCTAssertEqual(frameInHeader(indicator).minY, 48)
            let marker = try XCTUnwrap(indicator.children.last)
            XCTAssertEqual(marker.frame.width, CGFloat(width) * 0.4, accuracy: 0.5)
        }
    }

    func testFindBarSearchesTheArticleBelowTheHeaderAndKeepsTypingKeysInTheField() throws {
        let view = try Reader()
        XCTAssertNil(view.element("findBar"))
        XCTAssertEqual(view.element("pages")?.style.offsetY, 50)

        view.handle("key", [.string("search")])
        XCTAssertEqual(view.calls, [.init("focus", [.string("findField"), .bool(true)])])
        XCTAssertNotNil(view.element("findBar"))
        XCTAssertEqual(view.element("findBar")?.style.offsetY, 50)
        XCTAssertEqual(view.element("pages")?.style.offsetY, 94)
        view.calls.removeAll()

        let field = try XCTUnwrap(view.element("findField"))
        view.runtime.set("findQuery", .string("loom"))
        view.runtime.perform(action: try XCTUnwrap(field.style.onChange), on: field, arguments: [.string("loom")])
        _ = view.runtime.flush()
        view.handle("findFocus", [.bool(true)])
        for key in ["space", "shiftSpace", "up", "down", "findReturn", "findShiftReturn", "findNext", "findPrevious"] {
            view.handle("key", [.string(key)])
        }
        XCTAssertEqual(view.calls, [
            .init("find", [.string("loom")]),
            .init("pass"), .init("pass"), .init("pass"), .init("pass"),
            .init("findNext", [.bool(false)]), .init("findNext", [.bool(true)]),
            .init("findNext", [.bool(false)]), .init("findNext", [.bool(true)])
        ])
        view.calls.removeAll()

        view.found("complete", index: 1, count: 3)
        XCTAssertEqual(view.element("findSummary")?.style.text, "Chat.SearchCount")
        view.found("complete", count: 0)
        XCTAssertEqual(view.element("findSummary")?.style.text, "PageFind.NoResults")
        view.found("incomplete")
        XCTAssertEqual(view.element("findSummary")?.style.text, "PageFind.Unavailable")

        view.handle("key", [.string("escape")])
        XCTAssertEqual(view.calls, [.init("closeFind")])
        XCTAssertNil(view.element("findBar"))
        XCTAssertEqual(view.element("pages")?.style.offsetY, 50)
        XCTAssertEqual(view.runtime.value(of: "closing"), .bool(false))
        view.calls.removeAll()

        view.handle("key", [.string("findNext")])
        XCTAssertNotNil(view.element("findBar"))
        view.calls.removeAll()
        view.update(["id": .string("0:2"), "stackDepth": .int(2)])
        XCTAssertEqual(view.calls, [.init("closeFind")])
        XCTAssertNil(view.element("findBar"))
    }

    private func frameInHeader(_ element: Element) -> CGRect {
        var origin = CGPoint.zero
        var ancestor: Element? = element
        while let current = ancestor {
            origin.x += current.frame.minX + current.style.offsetX
            origin.y += current.frame.minY + current.style.offsetY
            ancestor = current.layoutParent
        }
        return CGRect(origin: origin, size: element.frame.size)
    }

    private struct Call: Equatable {
        let name: String
        let args: [Value]

        init(_ name: String, _ args: [Value] = []) {
            self.name = name
            self.args = args
        }
    }

    private final class Reader {
        private(set) var runtime: LoomRuntime!
        var calls: [Call] = []
        var url: String?
        var menu: [LoomMenuItem] = []
        var menuEvent = ""
        var cancellations: [String] = []
        private var reader: [String: Value] = [
            "id": .string("0:1"), "websiteName": .string("First site"), "stackDepth": .int(1),
            "scrolled": .bool(false), "progress": .int(0), "fullScreen": .bool(false), "spaceScroll": .bool(true)
        ]
        private var updateReader: ((Value) -> Void)?
        private var updatePages: ((Value) -> Void)?
        private var updateSerif: ((Value) -> Void)?
        private var updateFound: ((Value) -> Void)?

        init() throws {
            let libraries = LoomTelegramLibraries.registry()
            libraries.implementSource("instantView.reader") { [weak self] _, _, update in
                if let self {
                    self.updateReader = update
                    update(.record(self.reader))
                }
                return { [weak self] in self?.cancellations.append("reader") }
            }
            libraries.implementSource("instantView.pages") { [weak self] _, _, update in
                self?.updatePages = update
                update(.list([.record(["key": .string("p1"), "side": .int(0)])]))
                return { [weak self] in self?.cancellations.append("pages") }
            }
            libraries.implementSource("instantView.serif") { [weak self] _, _, update in
                self?.updateSerif = update
                update(.bool(false))
                return { [weak self] in self?.cancellations.append("serif") }
            }
            libraries.implementSource("instantView.findResult") { [weak self] _, _, update in
                self?.updateFound = update
                update(.record(["status": .string("idle"), "index": .null, "count": .int(0)]))
                return {}
            }
            for (capability, name) in [
                ("instantView.push", "push"), ("instantView.back", "back"),
                ("instantView.scroll", "scroll"), ("instantView.exitFullScreen", "exitFullScreen"),
                ("instantView.find", "find"), ("instantView.findNext", "findNext"), ("instantView.closeFind", "closeFind"),
                ("ui.focus", "focus"), ("ui.done", "done"), ("ui.pass", "pass")
            ] {
                libraries.implementAction(capability) { [weak self] args, _ in self?.calls.append(.init(name, args)) }
            }
            libraries.implementAction("instantView.setSerif") { [weak self] args, _ in
                self?.calls.append(.init("setSerif", args))
                if let value = args.first { self?.updateSerif?(value) }
            }
            libraries.implementAction("instantView.share") { [weak self] _, _ in
                guard let self, let url = self.url else { return }
                self.calls.append(.init("share", [.string(url)]))
            }
            libraries.implementAction("instantView.openInBrowser") { [weak self] args, call in
                guard let self, let url = self.url else { return }
                self.calls.append(.init("browser", [.string(url)]))
                call.send(args[0].text, [self.reader["id"] ?? .null])
            }
            libraries.implementAction("ui.menu") { [weak self] args, _ in
                self?.menuEvent = args[0].text
                self?.menu = LoomMenuItem.parse(args[1])
            }

            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent("InstantPageUI/Sources/InstantPageUI/Loom/instantPage.instantView.loom"), encoding: .utf8)
            let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            self.runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
        }

        func element(_ id: String) -> Element? {
            func find(_ element: Element) -> Element? {
                if element.style.id == id { return element }
                return element.children.lazy.compactMap { find($0) }.first
            }
            return find(runtime.root)
        }

        func tap(_ id: String) throws {
            let target = try XCTUnwrap(element(id), id)
            runtime.perform(action: try XCTUnwrap(target.style.onTap), on: target)
            _ = runtime.flush()
        }

        func handle(_ event: String, _ args: [Value] = []) {
            XCTAssertTrue(runtime.handle(event, args))
            _ = runtime.flush()
        }

        func update(_ values: [String: Value]) {
            reader.merge(values) { _, next in next }
            updateReader?(.record(reader))
            _ = runtime.flush()
        }

        func found(_ status: String, index: Int? = nil, count: Int = 0) {
            updateFound?(.record(["status": .string(status), "index": index.map { .int($0) } ?? .null, "count": .int(count)]))
            _ = runtime.flush()
        }

        func setPages(_ pages: [(String, Int)]) {
            updatePages?(.list(pages.map { .record(["key": .string($0.0), "side": .int($0.1)]) }))
            _ = runtime.flush()
        }

        func choose(_ id: String) {
            handle(menuEvent, [.string(id)])
        }

        func runReplies() {
            let drained = XCTestExpectation(description: "Loom action replies")
            DispatchQueue.main.async { drained.fulfill() }
            XCTAssertEqual(XCTWaiter.wait(for: [drained], timeout: 1), .completed)
            _ = runtime.flush()
        }
    }
}
