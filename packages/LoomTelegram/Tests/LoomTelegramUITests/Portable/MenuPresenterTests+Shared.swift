import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class HostEvent: LoomInputEvent {
    let eventKind: LoomEventKind, eventWindow: LoomHostWindow?, eventModifiers: LoomModifierFlags
    let eventPhase: LoomEventPhase = [], eventMomentum: LoomEventPhase = []
    let rawScrollDelta: (x: Double, y: Double, count: Int) = (0, 0, 0)
    let timestamp = 0.0, locationInWindow: CGPoint, eventNumber: Int, clickCount = 1
    let deltaX: CGFloat = 0, deltaY: CGFloat = 0, scrollingDeltaX: CGFloat = 0, scrollingDeltaY: CGFloat = 0
    let hasPreciseScrollingDeltas = false, isDirectionInvertedFromDevice = false, isARepeat = false
    let magnification: CGFloat = 0, rotation: Float = 0
    let keyCode: UInt16, characters: String?
    var charactersIgnoringModifiers: String? { characters }

    init(_ kind: LoomEventKind, in window: TestWindow, at point: CGPoint = .zero, number: Int = 0, key: UInt16 = 0, characters: String? = nil, modifiers: LoomModifierFlags = []) {
        (eventKind, eventWindow, locationInWindow, eventNumber) = (kind, window, point, number)
        (keyCode, self.characters, eventModifiers) = (key, characters, modifiers)
    }
}

final class MenuPresenterTests: XCTestCase {
    static let document: Document = try! Document(data: LoomCompiler.compile("state items = []\nstate selected = -1\nMenu(items: items, selected: selected)", prelude: LoomPrelude.telegram).encoded())

    func entry(_ title: String, enabled: Bool = true, key: String = "", submenu: [LoomMenuEntry] = [], lottie: String = "", hovers: Bool = false) -> LoomMenuEntry {
        var fields: [String: Value] = ["title": .string(title)]
        if !enabled { fields["enabled"] = .bool(false) }
        if !key.isEmpty { fields["key"] = .string(key) }
        if !submenu.isEmpty { fields["items"] = .list(submenu.map { $0.data }) }
        if !lottie.isEmpty { fields["lottie"] = .string(lottie) }
        return LoomMenuEntry(title: title, enabled: enabled, key: key, submenu: submenu, data: .record(LoomRecord(fields)), hovers: hovers)
    }

    var separator: LoomMenuEntry { LoomMenuEntry(title: "", separator: true, data: .record(LoomRecord(["separator": .bool(true)]))) }

    func makeContent(_ items: Value) -> any LoomPageView {
        LoomPlatformView.openPage(document: MenuPresenterTests.document, initialState: ["items": items])
    }

    func presenter(_ entries: [LoomMenuEntry]) -> LoomMenuPresenter {
        LoomMenuPresenter(entries: entries, style: .init(backdrop: .veil, dark: false, fill: .white), makeContent: makeContent)
    }

    func open(_ menu: LoomMenuPresenter, in window: TestWindow, from view: TestHostView) throws -> LoomMenuPresenter.Level {
        menu.show(event: click(window), from: view)
        let level = try XCTUnwrap(menu.levels.first)
        level.content.updateNow()
        return level
    }

    func hover(_ menu: LoomMenuPresenter, _ level: LoomMenuPresenter.Level, _ row: Int?) {
        let target = row.flatMap { level.target($0)?.rect }.map { rect in
            let local = CGPoint(x: rect.midX, y: rect.midY)
            let point = level.content.convert(local, to: nil)
            return level.window.convertToScreen(CGRect(origin: point, size: .zero)).origin
        } ?? CGPoint(x: level.frame.minX - 1, y: level.frame.midY)
        menu.pointerMoved(in: level, at: target)
        level.content.updateNow()
    }

    func testPurifyDropsEdgeAndDoubleSeparators() {
        let items = [separator, entry("A"), separator, separator, entry("B"), separator]
        XCTAssertEqual(LoomMenuEntry.purify(items).map { $0.separator ? "-" : $0.title }, ["A", "-", "B"])
    }

    func testTypeToSearchMatchesTitlePrefixesIgnoringCaseAndEmoji() throws {
        let (window, view) = host()
        defer { closeTestWindow(window) }
        let cases: [(UInt16, String, Int?)] = [(15, "rep", 0), (15, "repo", 1), (3, "F", 2), (7, "x", nil)]
        for (code, query, expected) in cases {
            let menu = presenter([entry("Reply"), entry("🔥 Report"), entry("Forward")])
            defer { menu.close() }
            let level = try open(menu, in: window, from: view)
            XCTAssertTrue(menu.handleKeyDown(key(code, query, window: window)), query)
            XCTAssertEqual(level.selected, expected, query)
        }
    }

    func testShowSizesThePanelFromTheWidestRow() throws {
        let (window, view) = host()
        let menu = presenter([entry("Hi"), entry("Yo")])
        menu.show(event: click(window), from: view)
        XCTAssertEqual(menu.levels.count, 1)
        let panel = try XCTUnwrap(menu.levels.first?.surface.panel)
        XCTAssertEqual(panel.frame.width, LoomMenuLayout.minWidth)
        XCTAssertEqual(panel.frame.height, 28 * 2 + 10)
        XCTAssertEqual(menu.levels.first?.frame.size, CGSize(width: 140, height: 106))
        menu.close()
    }

    func testClickingARowPicksItAndCloses() throws {
        let (window, view) = host()
        let menu = presenter([entry("Reply"), entry("Copy"), entry("Off", enabled: false)])
        var picked: [[Int]] = []
        var closed = 0
        menu.onPick = { picked.append($0) }
        menu.onClose = { closed += 1 }
        let level = try open(menu, in: window, from: view)
        let content = try XCTUnwrap(level.content as? any LoomPageView)
        let row = try XCTUnwrap(content.element(withId: "menu.1"))
        let rect = content.rect(of: row)
        sendClick(content, CGPoint(x: rect.midX, y: rect.midY))
        XCTAssertEqual(picked, [[1]])
        XCTAssertEqual(closed, 1)
        XCTAssertTrue(menu.isClosed)
        menu.activate(level, row: 2, byMouse: true)
        XCTAssertEqual(picked.count, 1)
    }

    func testNativeKeyboardRoutingLeavesEventsForTheirOwnWindows() throws {
        let (window, view) = host()
        let (otherWindow, _) = host()
        defer {
            closeTestWindow(window)
            closeTestWindow(otherWindow)
        }
        let menu = presenter([entry("Reply"), entry("Copy", key: "⌘C")])
        menu.usesWindowKeyboardRouting = true
        var picked: [[Int]] = []
        menu.onPick = { picked.append($0) }
        let level = try open(menu, in: window, from: view)
        XCTAssertNotNil(menu.handle(key(125, window: window)))
        XCTAssertNotNil(menu.handle(key(53, "\u{1b}", window: otherWindow)))
        XCTAssertNil(level.selected)
        XCTAssertFalse(menu.isClosed)
        XCTAssertTrue(menu.handleKeyDown(key(125, window: window)))
        XCTAssertEqual(level.selected, 0)
        menu.invokeKeyEquivalent("⌘C")
        pump(until: { !picked.isEmpty && menu.isClosed })
        XCTAssertEqual(picked, [[1]])
        XCTAssertTrue(menu.isClosed)
    }

    func testShortcutSidePanelReceivesBothPartsOfItsClick() {
        let (window, view) = host()
        let (sideWindow, _) = host()
        defer {
            closeTestWindow(window)
            closeTestWindow(sideWindow)
        }
        let menu = presenter([entry("Reply")])
        menu.blocksParentInput = true
        menu.sidePanelWindow = sideWindow
        menu.show(event: click(window), from: view)
        XCTAssertNotNil(menu.handle(click(sideWindow, .leftMouseDown)))
        XCTAssertNotNil(menu.handle(click(sideWindow, .leftMouseUp)))
        XCTAssertFalse(menu.isClosed)
        menu.close()
    }

    func testParentInputShieldConsumesOpeningReleaseAndOutsideClickPairs() throws {
        let (window, view) = host()
        defer { closeTestWindow(window) }
        let clicks: [(TestMouse, TestMouse, TestModifiers)] = [
            (.leftMouseDown, .leftMouseUp, []),
            (.leftMouseDown, .leftMouseUp, .control),
            (.rightMouseDown, .rightMouseUp, []),
        ]
        for (down, up, modifiers) in clicks {
            let menu = presenter([entry("Copy Link")])
            menu.blocksParentInput = true
            menu.show(event: click(window), from: view)

            XCTAssertNil(menu.handle(click(window, up, at: CGPoint(x: 420, y: 40), modifiers: modifiers)))
            XCTAssertFalse(menu.isClosed)
            XCTAssertNil(menu.handle(click(window, down, at: CGPoint(x: 420, y: 40), modifiers: modifiers)))
            XCTAssertFalse(menu.isClosed)
            XCTAssertNil(menu.handle(click(window, up, at: CGPoint(x: 420, y: 40), modifiers: modifiers)))
            XCTAssertTrue(menu.isClosed)
        }
    }

    func testKeysMoveTheSelectionSearchAndActivate() throws {
        let (window, view) = host()
        let menu = presenter([entry("Reply"), separator, entry("Forward"), entry("Save", key: "⌘S")])
        var picked: [[Int]] = []
        menu.onPick = { picked.append($0) }
        let level = try open(menu, in: window, from: view)
        XCTAssertNil(menu.handle(key(125, window: window)))
        XCTAssertEqual(level.selected, 0)
        XCTAssertEqual(level.content.runtime.value(of: "selected"), .int(0))
        _ = menu.handle(key(125, window: window))
        XCTAssertEqual(level.selected, 2)
        _ = menu.handle(key(126, window: window))
        XCTAssertEqual(level.selected, 0)
        _ = menu.handle(key(3, "f", window: window))
        XCTAssertEqual(level.selected, 2)
        _ = menu.handle(key(36, "\r", window: window))
        XCTAssertEqual(picked, [[2]])
        XCTAssertTrue(menu.isClosed)
    }

    func testKeyEquivalentAndEscape() throws {
        let (window, view) = host()
        let menu = presenter([entry("Reply"), entry("Save", key: "⌘S")])
        var picked: [[Int]] = []
        menu.onPick = { picked.append($0) }
        menu.show(event: click(window), from: view)
        XCTAssertNil(menu.handle(key(1, "s", flags: .command, window: window)))
        pump(until: { !picked.isEmpty && menu.isClosed })
        XCTAssertEqual(picked, [[1]])
        let other = presenter([entry("Reply")])
        other.show(event: click(window), from: view)
        XCTAssertNil(other.handle(key(53, "\u{1b}", window: window)))
        XCTAssertTrue(other.isClosed)
    }

    func testOutsideClickClosesOnTheSecondMouseUp() {
        let (window, view) = host()
        let menu = presenter([entry("Reply")])
        menu.show(event: click(window), from: view)
        XCTAssertNotNil(menu.handle(click(window, .rightMouseUp)))
        XCTAssertFalse(menu.isClosed)
        XCTAssertNotNil(menu.handle(click(window, .leftMouseDown)))
        let up = click(window, .leftMouseUp)
        XCTAssertTrue(menu.handle(up) === up)
        XCTAssertTrue(menu.isClosed)
    }

    func testSubmenuPicksReportThePath() throws {
        let (window, view) = host()
        let menu = presenter([entry("Reply"), entry("More", submenu: [entry("One"), entry("Two")])])
        var picked: [[Int]] = []
        menu.onPick = { picked.append($0) }
        let root = try open(menu, in: window, from: view)
        _ = menu.handle(key(125, window: window))
        _ = menu.handle(key(125, window: window))
        _ = menu.handle(key(36, "\r", window: window))
        XCTAssertEqual(menu.levels.count, 2)
        XCTAssertEqual(root.selected, 1)
        XCTAssertEqual(menu.levels.last?.selected, 0)
        _ = menu.handle(key(125, window: window))
        _ = menu.handle(key(36, "\r", window: window))
        XCTAssertEqual(picked, [[1, 1]])
    }

    static let iconDocument = try! menuDocument()

    private static func menuDocument() throws -> Document {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("InputDataUI/Sources/InputDataUI/Loom/ui.menu.loom")
        return try Document(data: LoomCompiler.compile(String(contentsOf: file, encoding: .utf8), prelude: LoomPrelude.telegram, modules: LoomScreenBuild.moduleFiles(root: file.deletingLastPathComponent()), sourceID: file.path).encoded())
    }

    func menuText(_ content: any LoomPageView, _ row: Int) throws -> Element {
        let element = try XCTUnwrap(content.element(withId: "menu.\(row)"))
        return try XCTUnwrap(RenderedInspection.elements(in: element, limit: 1) { $0.kind == .text }.first)
    }

    func testHoverFiresOnceThePointerRestsOnARowWithItsPath() throws {
        let (window, view) = host()
        let menu = presenter([entry("Mute"), entry("Sound", submenu: [
            entry("Default", hovers: true), entry("None", hovers: true), entry("Off", enabled: false, hovers: true), entry("Plain")
        ])])
        var hovered: [([Int], String, Date)] = []
        let rested = expectation(description: "The pointer rested on None")
        menu.onHover = { path, item in
            hovered.append((path, item.title, Date()))
            rested.fulfill()
        }
        let root = try open(menu, in: window, from: view)
        menu.presentSubmenu(from: root, row: 1)
        let sub = try XCTUnwrap(menu.levels.last)
        sub.content.updateNow()
        hover(menu, sub, 0)
        XCTAssertEqual(sub.hovered, 0)
        let moved = Date()
        hover(menu, sub, 1)
        menu.wakeUp()
        XCTAssertTrue(hovered.isEmpty)
        wait(for: [rested], timeout: 2)
        XCTAssertEqual(hovered.map { $0.0 }, [[1, 1]])
        XCTAssertEqual(hovered.map { $0.1 }, ["None"])
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(hovered.first).2.timeIntervalSince(moved), 0.49)
        for row in [1, 2, 3] {
            hover(menu, sub, row)
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.55))
            XCTAssertEqual(hovered.count, 1)
        }
        hover(menu, sub, 0)
        hover(menu, sub, nil)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.55))
        XCTAssertEqual(hovered.count, 1)
        hover(menu, sub, 0)
        menu.close()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.55))
        XCTAssertEqual(hovered.count, 1)
    }

    func testHoverIsNotArmedWithoutAHandlerAndPicksDisarm() throws {
        let (window, view) = host()
        let menu = presenter([entry("Default", hovers: true), entry("None", hovers: true)])
        let level = try open(menu, in: window, from: view)
        hover(menu, level, 0)
        XCTAssertEqual(level.hovered, 0)
        var hovered = 0
        menu.onHover = { _, _ in hovered += 1 }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.55))
        XCTAssertEqual(hovered, 0)
        var picked: [[Int]] = []
        menu.onPick = { picked.append($0) }
        hover(menu, level, 1)
        XCTAssertEqual(level.hovered, 1)
        menu.activate(level, row: 1, byMouse: true)
        XCTAssertEqual(picked, [[1]])
        XCTAssertTrue(menu.isClosed)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.55))
        XCTAssertEqual(hovered, 0)
    }

    func testSpansTitlesDrawRichTextAndKeepTheTitleForVoiceOver() throws {
        let (window, view) = host()
        let spans: Value = .list([.record(LoomRecord(["text": .string("🎉"), "emoji": .string("42")])), .record(LoomRecord(["text": .string(" Work"), "color": .string("#112233ff")]))])
        let rich = LoomMenuEntry(title: "🎉 Work", data: .record(LoomRecord(["title": .string("🎉 Work"), "spans": spans, "checked": .bool(true)])))
        let menu = presenter([rich, entry("Plain")])
        let level = try open(menu, in: window, from: view)
        XCTAssertEqual(try menuText(level.content, 0).style.spans, spans)
        XCTAssertEqual(try menuText(level.content, 1).style.spans, .null)
        XCTAssertTrue(menu.handleKeyDown(key(13, "wo", window: window)))
        XCTAssertEqual(level.selected, 0)
        XCTAssertEqual(level.content.pageRect(id: "menu.0")?.height, 28)
        menu.close()
    }

    func testWrappedRowsGrowWithTheirLinesAndKeepTheirWidth() throws {
        let (window, view) = host()
        let info = "The language you speak while dictating. Automatic uses this chat's language and your system languages."
        let wrapped = [Value.null, [["text": .string(info), "weight": "bold"]]].map { LoomMenuEntry(title: info, enabled: false, data: .record(["title": .string(info), "enabled": .bool(false), "wrap": .int(240), "spans": $0])) }
        let menu = presenter(wrapped + [entry("Automatic")])
        let level = try open(menu, in: window, from: view)
        let heights = try (0...2).map { try XCTUnwrap(level.content.pageRect(id: "menu.\($0)")).height }
        XCTAssertGreaterThan(min(heights[0], heights[1]), 28 * 2)
        XCTAssertEqual(heights[2], 28)
        XCTAssertLessThanOrEqual(level.surface.panel.frame.width, 240)
        XCTAssertGreaterThan(level.surface.panel.frame.width, 200)
        menu.close()
    }
}
