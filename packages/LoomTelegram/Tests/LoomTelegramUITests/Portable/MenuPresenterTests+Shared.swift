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

    static func menuDocument(component: String? = nil) throws -> Document {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("InputDataUI/Sources/InputDataUI/Loom/ui.menu.loom")
        let skin = try component.map { try String(contentsOf: root.deletingLastPathComponent().appendingPathComponent($0), encoding: .utf8) }
        let prelude = try LoomCompiler.PreparedPrelude(LoomPrelude.telegram).appending(skin ?? "")
        return try Document(data: LoomCompiler.compile(String(contentsOf: file, encoding: .utf8), prelude: prelude, modules: LoomScreenBuild.moduleFiles(root: file.deletingLastPathComponent()), sourceID: file.path).encoded())
    }

    func testNameMarkKeepsItsWidthAndTwoPointGapInTheSingleLineMenu() throws {
        let mark: Value = .record(["source": .string("peerStatus:42"), "width": .double(36), "height": .double(16), "label": .string("Scam")])
        let items: Value = .list([.record(["title": .string("Maya"), "nameMark": mark])])
        let view = LoomPlatformView.openPage(document: Self.iconDocument, initialState: ["items": items], frame: CGRect(x: 0, y: 0, width: 200, height: 52), trust: .app)
        view.updateNow()
        view.updateNow()
        let row = try XCTUnwrap(view.element(withId: "menu.0"))
        var title: Element?
        var media: Element?
        row.forEachDescendant { element in
            if element.kind == .text { title = element }
            if element.style.image == "peerStatus:42" { media = element }
        }
        let titleFrame = view.rect(of: try XCTUnwrap(title))
        let markFrame = view.rect(of: try XCTUnwrap(media))
        XCTAssertEqual(markFrame.minX - titleFrame.maxX, 2, accuracy: 0.5)
        XCTAssertEqual(markFrame.size, CGSize(width: 36, height: 16))
        XCTAssertEqual(markFrame.midY, view.rect(of: row).midY, accuracy: 0.5)
    }

    func iconPresenter(_ entries: [LoomMenuEntry]) -> LoomMenuPresenter {
        LoomMenuPresenter(entries: entries, style: .init(backdrop: .veil, dark: false, fill: .white)) { items in
            LoomPlatformView.openPage(document: MenuPresenterTests.iconDocument, initialState: ["items": items], trust: .app)
        }
    }

    private func icon(_ content: any LoomPageView, _ row: Int) throws -> Element {
        let icons = RenderedInspection.elements(in: try XCTUnwrap(content.element(withId: "menu.\(row)")), limit: .max) { $0.kind == .media }
        XCTAssertEqual(icons.count, 1)
        return try XCTUnwrap(icons.first)
    }

    func menuText(_ content: any LoomPageView, _ row: Int) throws -> Element {
        let element = try XCTUnwrap(content.element(withId: "menu.\(row)"))
        return try XCTUnwrap(RenderedInspection.elements(in: element, limit: 1) { $0.kind == .text }.first)
    }

    func textX(_ content: any LoomPageView, _ row: Int) throws -> CGFloat { try XCTUnwrap(content as? any LoomPageView).rect(of: menuText(content, row)).minX }

    func testLottieIconsTakeTheirBlocksIconSpaceAndPlayWhenHovered() throws {
        let (window, view) = host()
        let menu = iconPresenter([entry("Copy", lottie: "menu_copy"), entry("Plain"), separator, entry("No icons"), separator, entry("Other"), entry("Off", enabled: false, lottie: "menu_delete")])
        menu.rootSource = view
        let level = try open(menu, in: window, from: view)
        let copy = try icon(level.content, 0)
        let delete = try icon(level.content, 6)
        XCTAssertFalse(copy.style.disabled)
        XCTAssertTrue(delete.style.disabled)
        XCTAssertEqual(copy.style.image, "frames:menu.menu_copy:once:end=first:tint:rate=60:play=0")
        XCTAssertEqual(copy.style.foreground, ColorRef(string: "text@0.85"))
        XCTAssertEqual(delete.style.foreground, ColorRef(string: "secondary@0.75"))
        XCTAssertEqual(try textX(level.content, 1), try textX(level.content, 0))
        XCTAssertEqual(try textX(level.content, 5), try textX(level.content, 0))
        XCTAssertEqual(try textX(level.content, 0) - textX(level.content, 3), 24)
        hover(menu, level, 6)
        XCTAssertEqual(try icon(level.content, 6).style.image, "frames:menu.menu_delete:once:end=first:tint:rate=60:play=0")
        hover(menu, level, 0)
        XCTAssertEqual(level.content.runtime.value(of: "hovered"), .int(0))
        XCTAssertEqual(try icon(level.content, 0).style.image, "frames:menu.menu_copy:once:end=first:tint:rate=60:play=1")
        menu.update(source: view, entries: [entry("Copy", lottie: "menu_copy"), separator, entry("Alice Smith")])
        level.content.updateNow()
        XCTAssertEqual(try menuText(level.content, 2).style.text, "Alice Smith")
        hover(menu, level, nil)
        let playing = try icon(level.content, 0)
        XCTAssertEqual(playing.style.image, "frames:menu.menu_copy:once:end=first:tint:rate=60:play=1")
        hover(menu, level, 0)
        XCTAssertEqual(try icon(level.content, 0).style.image, playing.style.image)
        hover(menu, level, nil)
        level.content.runtime.perform(action: try XCTUnwrap(playing.style.onChange), on: playing, arguments: [LoomMediaPlaybackEvent.ended(frame: 11)])
        level.content.updateNow()
        hover(menu, level, 0)
        XCTAssertEqual(try icon(level.content, 0).style.image, "frames:menu.menu_copy:once:end=first:tint:rate=60:play=2")
        menu.close()
    }

    func testEveryRowOfTheDesktopSkinIsStaticAndHasTheSameText() throws {
        let items: Value = .list([entry("Copy", lottie: "menu_copy").data, entry("Voice", lottie: "menu_voice").data, entry("Bold", lottie: "menu_bold").data])
        let view = LoomPlatformView.openPage(document: try Self.menuDocument(component: "skins/tdesktop/components/MenuRowFrame.loom"), initialState: ["items": items, "menuIcons": ["templates": ["menu_bold"]]], frame: CGRect(x: 0, y: 0, width: 240, height: 120), trust: .app)
        view.updateNow()
        XCTAssertTrue(RenderedInspection.elements(in: try XCTUnwrap(view.element(withId: "menu.0")), limit: .max, where: { $0.kind == .media }).isEmpty)
        for row in 0..<3 {
            view.runtime.set("hovered", .int(row))
            view.updateNow()
            XCTAssertEqual(view.runtime.value(of: "playing"), .record([:]))
            XCTAssertEqual(try menuText(view, row).style.font, try menuText(view, 0).style.font)
            XCTAssertEqual(try textX(view, row), try textX(view, 0))
        }
        XCTAssertEqual(try icon(view, 1).style.image, "frames:menu.menu_voice:once:end=first:tint:rate=60:play=0")
        XCTAssertEqual(RenderedInspection.elements(in: try XCTUnwrap(view.element(withId: "menu.2")), limit: .max, where: { $0.style.image == "menu_bold" }).count, 1)
    }

    func testAMenuKeepsTheSkinTemplateAndDestructiveTintInLiteMode() throws {
        let (window, view) = host()
        let delete = LoomMenuEntry(title: "Delete", data: .record(["title": "Delete", "lottie": "menu_delete", "destructive": true]))
        let menu = iconPresenter([entry("Copy", lottie: "menu_copy"), delete])
        let level = try open(menu, in: window, from: view), content = try XCTUnwrap(level.content as? any LoomPageView)
        defer { menu.close() }
        content.runtime.set("menuIcons", .record(["templates": ["menu_copy"], "still": true]))
        content.updateNow()
        hover(menu, level, 0)
        XCTAssertTrue(RenderedInspection.elements(in: try XCTUnwrap(content.element(withId: "menu.0")), limit: .max, where: { $0.kind == .media }).isEmpty)
        XCTAssertEqual(RenderedInspection.elements(in: try XCTUnwrap(content.element(withId: "menu.0")), limit: .max, where: { $0.style.image == "menu_copy" }).count, 1)
        hover(menu, level, 1)
        let icon = try icon(level.content, 1)
        XCTAssertEqual(icon.style.image, "frames:menu.menu_delete:once:end=first:tint:rate=60:play=0")
        XCTAssertEqual(icon.style.foreground, ColorRef(string: "red"))
    }

    func testTextOnlyHoverKeepsOneRowAndOneIcon() throws {
        let (window, view) = host()
        let item = LoomMenuEntry(title: "Live Captions", data: .record(["title": "Live Captions", "hoverText": "Enabled", "lottie": "menu_voice"]))
        let menu = iconPresenter([item])
        let level = try open(menu, in: window, from: view), content = try XCTUnwrap(level.content as? any LoomPageView)
        defer { menu.close() }
        for hovered in [false, true, false] {
            hover(menu, level, hovered ? 0 : nil)
            XCTAssertEqual(content.pageRect(id: "menu.0")?.height, 28)
            var labels: [String: CGFloat] = [:]
            let items = RenderedInspection.elements(in: try XCTUnwrap(content.element(withId: "menu.0")), limit: .max, where: { $0.kind == .hstack || $0.kind == .text })
            for (stack, label) in zip(items, items.dropFirst()) where stack.kind == .hstack && label.kind == .text {
                labels[label.style.text] = stack.style.opacity
            }
            XCTAssertEqual(labels["Live Captions"], hovered ? 0 : 1)
            XCTAssertEqual(labels["Enabled"], hovered ? 1 : 0)
            XCTAssertTrue(try icon(level.content, 0).style.image.hasPrefix("frames:menu.menu_voice:"))
        }
    }

    func testReadReceiptHoverReservesRoomForTheIconAndFullTimestamp() throws {
        let timestamp = "today at 19:36 in this time zone"
        let base: [String: Value] = [
            "title": .string("Reader"),
            "reserve": ["texts": [.string(timestamp)], "weight": "medium"]
        ]
        let withTimestamp = base.merging(["hoverText": .string(timestamp), "hoverLottie": .string("menu_seen")]) { _, new in new }
        let nameOnly = makeContent(.list([.record(LoomRecord(base))]))
        let receipt = makeContent(.list([.record(LoomRecord(withTimestamp))]))
        let nameSize = LoomMenuLayout.measure(nameOnly, maxHeight: 600, screenHeight: 900)
        let receiptSize = LoomMenuLayout.measure(receipt, maxHeight: 600, screenHeight: 900)
        XCTAssertGreaterThanOrEqual(receiptSize.width - nameSize.width, 19)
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

    func testReadRowKeepsItsWidthWhileItsStatsLoad() throws {
        func row(title text: String, submenu: Bool, avatars: Int, loading: Bool = false) -> LoomMenuEntry {
            let slot = avatars > 0 ? 17 * avatars + 1 : 0
            var fields: [String: Value] = [
                "title": .string(text), "full": .bool(true), "lottie": .string("menu_reactions"), "arrowSpace": .bool(true),
                "accessory": ["avatars": .list(Array(repeating: "", count: avatars)), "color": "secondary@0.5", "gap": 4],
                "reserve": ["width": .int(96 + 52 - slot)]
            ]
            if loading { fields["loading"] = .string("secondary@0.5") }
            var e = entry(text, submenu: submenu ? [entry("Reader")] : [])
            if submenu { fields["items"] = .list([entry("Reader").data]) }
            e.data = .record(LoomRecord(fields))
            return e
        }
        let states = [
            row(title: "2 Reacted", submenu: false, avatars: 3),
            row(title: "", submenu: false, avatars: 3, loading: true),
            row(title: "1/11 Reacted", submenu: true, avatars: 1),
            row(title: "2 Seen", submenu: true, avatars: 2),
            row(title: "A reader with a name far too long to fit in here", submenu: true, avatars: 1),
            row(title: "Nobody Viewed", submenu: false, avatars: 0)
        ]
        let widths = states.map { LoomMenuLayout.measure(makeContent(.list([$0.data])), maxHeight: 600, screenHeight: 900).width }
        for width in widths { XCTAssertEqual(width, widths[0], accuracy: 0.5, "\(widths)") }
    }
}
