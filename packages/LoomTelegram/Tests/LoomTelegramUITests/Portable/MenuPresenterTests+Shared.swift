import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
@testable import LoomTools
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

    func entry(_ title: String, enabled: Bool = true, key: String = "", submenu: [LoomMenuEntry] = [], lottie: String = "") -> LoomMenuEntry {
        var fields: [String: Value] = ["title": .string(title)]
        if !enabled { fields["enabled"] = .bool(false) }
        if !key.isEmpty { fields["key"] = .string(key) }
        if !submenu.isEmpty { fields["items"] = .list(submenu.map { $0.data }) }
        if !lottie.isEmpty { fields["lottie"] = .string(lottie) }
        return LoomMenuEntry(title: title, enabled: enabled, key: key, submenu: submenu, data: .record(LoomRecord(fields)))
    }

    var separator: LoomMenuEntry { LoomMenuEntry(title: "", separator: true, data: .record(LoomRecord(["separator": .bool(true)]))) }

    func makeContent(_ items: Value) -> LoomView {
        LoomView(document: MenuPresenterTests.document, initialState: ["items": items])
    }

    func presenter(_ entries: [LoomMenuEntry]) -> LoomMenuPresenter {
        LoomMenuPresenter(entries: entries, style: .init(backdrop: .veil, dark: false, fill: .white), makeContent: makeContent)
    }

    func testPurifyDropsEdgeAndDoubleSeparators() {
        let items = [separator, entry("A"), separator, separator, entry("B"), separator]
        XCTAssertEqual(LoomMenuEntry.purify(items).map { $0.separator ? "-" : $0.title }, ["A", "-", "B"])
    }

    func testKeyboardNavigationSkipsSeparatorsAndStopsAtTheEnds() {
        let items = [entry("A"), separator, entry("B", enabled: false), entry("C")]
        XCTAssertEqual(LoomMenuNavigation.next(items, from: nil), 0)
        XCTAssertEqual(LoomMenuNavigation.next(items, from: 0), 2)
        XCTAssertEqual(LoomMenuNavigation.next(items, from: 3), 3)
        XCTAssertEqual(LoomMenuNavigation.previous(items, from: nil), 3)
        XCTAssertEqual(LoomMenuNavigation.previous(items, from: 2), 0)
        XCTAssertEqual(LoomMenuNavigation.previous(items, from: 0), 0)
    }

    func testTypeToSearchMatchesTitlePrefixesIgnoringCaseAndEmoji() {
        let items = [entry("Reply"), entry("🔥 Report"), entry("Forward")]
        XCTAssertEqual(LoomMenuNavigation.search(items, query: "rep"), 0)
        XCTAssertEqual(LoomMenuNavigation.search(items, query: "repo"), 1)
        XCTAssertEqual(LoomMenuNavigation.search(items, query: "F"), 2)
        XCTAssertNil(LoomMenuNavigation.search(items, query: "x"))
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
        menu.show(event: click(window), from: view)
        let level = try XCTUnwrap(menu.levels.first)
        let content = level.content
        let row = try XCTUnwrap(content.element(id: "menu.1"))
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
        menu.show(event: click(window), from: view)
        let level = try XCTUnwrap(menu.levels.first)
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
        menu.show(event: click(window), from: view)
        let level = try XCTUnwrap(menu.levels.first)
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
        menu.show(event: click(window), from: view)
        let root = try XCTUnwrap(menu.levels.first)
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

    static let iconDocument: Document = try! Document(data: LoomCompiler.compile("state items = []\nstate selected = -1\nstate hovered = -1\nMenu(items: items, selected: selected, hovered: hovered)", prelude: LoomPrelude.telegram).encoded())

    func testNameMarkKeepsItsWidthAndTwoPointGapInTheSingleLineMenu() throws {
        let mark: Value = .record(["source": .string("peerStatus:42"), "width": .double(36), "height": .double(16), "label": .string("Scam")])
        let items: Value = .list([.record(["title": .string("Maya"), "nameMark": mark])])
        let view = LoomView(document: Self.iconDocument, initialState: ["items": items], frame: CGRect(x: 0, y: 0, width: 200, height: 52), trust: .app)
        view.updateNow()
        _ = view.layoutPage(in: view.bounds.size)
        let row = try XCTUnwrap(view.element(id: "menu.0"))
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

    final class IconControl: TestControl {
        let view = TestHostView(frame: .zero)
        var sources: [String] = []
        var tint: ColorRef?, disabled = false
        func update(_ element: Element, theme: LoomTheme, animated: Bool) {
            sources.append(element.style.image)
            tint = element.style.foreground
            disabled = element.style.disabled
        }
    }

    func iconEntry(_ title: String, lottie: String = "", enabled: Bool = true) -> LoomMenuEntry {
        LoomMenuEntry(title: title, enabled: enabled, data: .record(LoomRecord(["title": .string(title), "lottie": .string(lottie), "enabled": .bool(enabled)])))
    }

    func iconPresenter(_ entries: [LoomMenuEntry], controls: @escaping (IconControl) -> Void) -> LoomMenuPresenter {
        LoomMenuPresenter(entries: entries, style: .init(backdrop: .veil, dark: false, fill: .white)) { items in
            LoomView(document: MenuPresenterTests.iconDocument, initialState: ["items": items], media: { _, _ in
                let control = IconControl()
                controls(control)
                return control
            }, trust: .app)
        }
    }

    func menuText(_ content: LoomView, _ row: Int) throws -> Element {
        let element = try XCTUnwrap(content.element(id: "menu.\(row)"))
        return try XCTUnwrap(content.elements(in: element.style.id, where: { $0.kind == .text }, limit: 1).first)
    }

    func textX(_ content: LoomView, _ row: Int) throws -> CGFloat { try content.rect(of: menuText(content, row)).minX }

    func testLottieIconsTakeTheirBlocksIconSpaceAndPlayWhenHovered() throws {
        let (window, view) = host()
        var controls: [IconControl] = []
        let menu = iconPresenter([iconEntry("Copy", lottie: "menu_copy"), iconEntry("Plain"), separator, iconEntry("No icons"), separator, iconEntry("Other"), iconEntry("Off", lottie: "menu_delete", enabled: false)]) { controls.append($0) }
        menu.show(event: click(window), from: view)
        let level = try XCTUnwrap(menu.levels.first)
        level.content.updateNow()
        XCTAssertEqual(controls.count, 2)
        let copy = try XCTUnwrap(controls.first { $0.sources.contains { $0.hasPrefix("lottie:menu_copy") } })
        let delete = try XCTUnwrap(controls.first { $0.sources.contains { $0.hasPrefix("lottie:menu_delete") } })
        XCTAssertFalse(copy.disabled)
        XCTAssertTrue(delete.disabled)
        XCTAssertEqual(copy.sources.last, "lottie:menu_copy:menu")
        XCTAssertEqual(copy.tint, ColorRef(string: "text@0.85"))
        XCTAssertEqual(delete.tint, ColorRef(string: "secondary@0.75"))
        XCTAssertEqual(try textX(level.content, 1), try textX(level.content, 0))
        XCTAssertEqual(try textX(level.content, 5), try textX(level.content, 0))
        XCTAssertEqual(try textX(level.content, 0) - textX(level.content, 3), 24)
        menu.hover(level, 6)
        level.content.updateNow()
        XCTAssertEqual(delete.sources.last, "lottie:menu_delete:menu")
        menu.hover(level, 0)
        level.content.updateNow()
        XCTAssertEqual(level.content.runtime.value(of: "hovered"), .int(0))
        XCTAssertEqual(copy.sources.last, "lottie:menu_copy:menu:hot")
        menu.hover(level, nil)
        level.content.updateNow()
        XCTAssertEqual(copy.sources.last, "lottie:menu_copy:menu")
        menu.close()
    }

    func hoverEntry(_ title: String, hovers: Bool = true, enabled: Bool = true) -> LoomMenuEntry {
        var e = entry(title, enabled: enabled)
        e.hovers = hovers
        return e
    }

    func testTextOnlyHoverKeepsOneRowAndOneIcon() throws {
        let (window, view) = host()
        let item = LoomMenuEntry(title: "Live Captions", data: .record(["title": "Live Captions", "hoverText": "Enabled", "lottie": "menu_voice"]))
        var controls: [IconControl] = []
        let menu = iconPresenter([item]) { controls.append($0) }
        menu.show(event: click(window), from: view)
        defer { menu.close() }
        let level = try XCTUnwrap(menu.levels.first)
        for hovered in [false, true, false] {
            menu.hover(level, hovered ? 0 : nil)
            level.content.updateNow()
            let row = try XCTUnwrap(level.content.element(id: "menu.0"))
            XCTAssertEqual(level.content.rect(of: row).height, 28)
            var labels: [String: CGFloat] = [:]
            let items = level.content.elements(in: "menu.0", where: { $0.kind == .hstack || $0.kind == .text })
            for (stack, label) in zip(items, items.dropFirst()) where stack.kind == .hstack && label.kind == .text {
                labels[label.style.text] = stack.style.opacity
            }
            XCTAssertEqual(labels["Live Captions"], hovered ? 0 : 1)
            XCTAssertEqual(labels["Enabled"], hovered ? 1 : 0)
            XCTAssertEqual(controls.count, 1)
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
        let menu = presenter([entry("Mute"), entry("Sound", submenu: [hoverEntry("Default"), hoverEntry("None"), hoverEntry("Off", enabled: false), entry("Plain")])])
        var hovered: [([Int], String)] = []
        menu.onHover = { hovered.append(($0, $1.title)) }
        menu.show(event: click(window), from: view)
        let root = try XCTUnwrap(menu.levels.first)
        menu.presentSubmenu(from: root, row: 1)
        let sub = try XCTUnwrap(menu.levels.last)
        menu.arm(sub, 0)
        let firstTimer = try XCTUnwrap(sub.hoverTimer)
        XCTAssertTrue(firstTimer.isValid)
        let beforeArm = Date()
        menu.arm(sub, 1)
        let afterArm = Date()
        XCTAssertFalse(firstTimer.isValid)
        let secondTimer = try XCTUnwrap(sub.hoverTimer)
        XCTAssertTrue(secondTimer !== firstTimer)
        XCTAssertTrue(secondTimer.isValid)
        XCTAssertGreaterThanOrEqual(secondTimer.fireDate.timeIntervalSince(beforeArm), LoomMenuPresenter.hoverDelay - 0.01)
        XCTAssertLessThanOrEqual(secondTimer.fireDate.timeIntervalSince(afterArm), LoomMenuPresenter.hoverDelay + 0.01)
        XCTAssertTrue(hovered.isEmpty)
        secondTimer.fire()
        XCTAssertNil(sub.hoverTimer)
        XCTAssertEqual(hovered.map { $0.0 }, [[1, 1]])
        XCTAssertEqual(hovered.map { $0.1 }, ["None"])
        menu.arm(sub, 1)
        XCTAssertNil(sub.hoverTimer)
        XCTAssertEqual(hovered.count, 1)
        for row in [2, 3] {
            menu.arm(sub, row)
            XCTAssertNil(sub.hoverTimer)
        }
        XCTAssertEqual(hovered.count, 1)
        menu.arm(sub, 0)
        let cancelledTimer = try XCTUnwrap(sub.hoverTimer)
        XCTAssertTrue(cancelledTimer.isValid)
        menu.arm(sub, nil)
        XCTAssertNil(sub.hoverTimer)
        XCTAssertFalse(cancelledTimer.isValid)
        XCTAssertEqual(hovered.count, 1)
        menu.arm(sub, 0)
        let closedTimer = try XCTUnwrap(sub.hoverTimer)
        XCTAssertTrue(closedTimer.isValid)
        menu.close()
        XCTAssertNil(sub.hoverTimer)
        XCTAssertFalse(closedTimer.isValid)
        XCTAssertEqual(hovered.count, 1)
    }

    func testHoverIsNotArmedWithoutAHandlerAndPicksDisarm() throws {
        let (window, view) = host()
        let menu = presenter([hoverEntry("Default"), hoverEntry("None")])
        menu.show(event: click(window), from: view)
        let level = try XCTUnwrap(menu.levels.first)
        menu.arm(level, 0)
        XCTAssertNil(level.hoverTimer)
        var hovered = 0
        var picked: [[Int]] = []
        let other = presenter([hoverEntry("Default"), hoverEntry("None")])
        other.onHover = { _, _ in hovered += 1 }
        other.onPick = { picked.append($0) }
        other.show(event: click(window), from: view)
        let otherLevel = try XCTUnwrap(other.levels.first)
        other.arm(otherLevel, 1)
        let timer = try XCTUnwrap(otherLevel.hoverTimer)
        XCTAssertTrue(timer.isValid)
        other.activate(otherLevel, row: 1, byMouse: true)
        XCTAssertNil(otherLevel.hoverTimer)
        XCTAssertFalse(timer.isValid)
        XCTAssertEqual(picked, [[1]])
        XCTAssertEqual(hovered, 0)
        menu.close()
    }

    func testSpansTitlesDrawRichTextAndKeepTheTitleForVoiceOver() throws {
        let (window, view) = host()
        let spans: Value = .list([.record(LoomRecord(["text": .string("🎉"), "emoji": .string("42")])), .record(LoomRecord(["text": .string(" Work"), "color": .string("#112233ff")]))])
        let rich = LoomMenuEntry(title: "🎉 Work", data: .record(LoomRecord(["title": .string("🎉 Work"), "spans": spans, "checked": .bool(true)])))
        let menu = presenter([rich, entry("Plain")])
        menu.show(event: click(window), from: view)
        let level = try XCTUnwrap(menu.levels.first)
        level.content.updateNow()
        XCTAssertEqual(try menuText(level.content, 0).style.spans, spans)
        XCTAssertEqual(try menuText(level.content, 1).style.spans, .null)
        XCTAssertEqual(LoomMenuNavigation.search(level.entries, query: "wo"), 0)
        XCTAssertEqual(level.content.rect(of: try XCTUnwrap(level.content.element(id: "menu.0"))).height, 28)
        menu.close()
    }

    func testWrappedRowsGrowWithTheirLinesAndKeepTheirWidth() throws {
        let (window, view) = host()
        let info = "The language you speak while dictating. Automatic uses this chat's language and your system languages."
        let wrapped = [Value.null, [["text": .string(info), "weight": "bold"]]].map { LoomMenuEntry(title: info, enabled: false, data: .record(["title": .string(info), "enabled": .bool(false), "wrap": .int(240), "spans": $0])) }
        let menu = presenter(wrapped + [entry("Automatic")])
        menu.show(event: click(window), from: view)
        let level = try XCTUnwrap(menu.levels.first)
        level.content.updateNow()
        let heights = try (0...2).map { level.content.rect(of: try XCTUnwrap(level.content.element(id: "menu.\($0)"))).height }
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
