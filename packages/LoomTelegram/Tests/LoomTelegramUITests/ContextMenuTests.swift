import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
@testable import LoomTools
import LoomTelegram

final class ContextMenuTests: XCTestCase {
    func makeView() throws -> (LoomView, NSWindow) { try makeWindowedView(uiFixture("context-menu-rows")) }

    func row(_ view: LoomView, _ id: String) throws -> Element {
        try XCTUnwrap(view.element(id: id), id)
    }

    func event(_ type: NSEvent.EventType, _ view: LoomView, _ e: Element, flags: NSEvent.ModifierFlags = []) -> NSEvent {
        let rect = view.rect(of: e)
        XCTAssertFalse(rect.isEmpty)
        let windowPoint = view.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
        return NSEvent.mouseEvent(with: type, location: windowPoint, modifierFlags: flags, timestamp: 0, windowNumber: view.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    func testRightClickOnRowEmitsMenuWithTheEvent() throws {
        let (view, window) = try makeView()
        var events: [(String, [Value], NSEvent?)] = []
        view.onEmit = { [weak view] name, args in events.append((name, args, view?.menuEvent)) }
        let link = try row(view, "link")
        view.rightMouseDown(with: event(.rightMouseDown, view, link))
        XCTAssertEqual(events.map { $0.0 }, ["menu"])
        XCTAssertEqual(events.first?.1, [.string("link")])
        XCTAssertEqual(events.first?.2?.type, .rightMouseDown)
        XCTAssertNil(view.menuEvent)
        view.rightMouseDown(with: event(.rightMouseDown, view, try row(view, "switch")))
        XCTAssertEqual(events.last?.1, [.string("switch")])
        XCTAssertEqual(view.value(of: "on"), .bool(false))
        _ = window
    }

    func testControlClickOpensTheMenuAndNeverActivates() throws {
        let (view, window) = try makeView()
        var names: [String] = []
        view.onEmit = { name, _ in names.append(name) }
        let link = try row(view, "link")
        view.mouseDown(with: event(.leftMouseDown, view, link, flags: .control))
        view.mouseUp(with: event(.leftMouseUp, view, link, flags: .control))
        XCTAssertEqual(names, ["menu"])
        view.mouseDown(with: event(.leftMouseDown, view, link))
        view.mouseUp(with: event(.leftMouseUp, view, link))
        XCTAssertEqual(names, ["menu", "open"])
        _ = window
    }

    func testRightClickOutsideRowsEmitsNothing() throws {
        let (view, window) = try makeView()
        var names: [String] = []
        view.onEmit = { name, _ in names.append(name) }
        view.rightMouseDown(with: event(.rightMouseDown, view, try text(view, prefix: "Footer")))
        XCTAssertEqual(names, [])
        _ = window
    }

    func testAccessibilityShowMenuOnlyWhereThereIsAMenu() throws {
        let (view, window) = try makeView()
        var events: [(String, [Value], NSEvent?)] = []
        view.onEmit = { [weak view] name, args in events.append((name, args, view?.menuEvent)) }
        let elements = (view.accessibilityChildren() ?? []).compactMap { $0 as? LoomAccessibilityElement }
        let item = try row(view, "link")
        let link = try XCTUnwrap(elements.first { $0.element === item })
        XCTAssertTrue(link.isAccessibilitySelectorAllowed(#selector(NSAccessibilityElement.accessibilityPerformShowMenu)))
        XCTAssertTrue(link.accessibilityPerformShowMenu())
        XCTAssertEqual(events.first?.0, "menu")
        XCTAssertEqual(events.first?.1, [.string("link")])
        XCTAssertEqual(events.first?.2?.type, .rightMouseDown)
        let footer = try XCTUnwrap(elements.first { $0.element?.style.text == "Footer" })
        XCTAssertFalse(footer.isAccessibilitySelectorAllowed(#selector(NSAccessibilityElement.accessibilityPerformShowMenu)))
        _ = window
    }

    func testMenuAlignsIconlessItemsWithImageIconItems() throws {
        let menuSource = """
        state items = [
            ["title": "With Image", "image": "icon.menuSelected"],
            ["title": "Plain Item"]
        ]
        Menu(items: items)
        """
        let view = try drawnTestView(menuSource, 240, 100)
        func labelX(_ title: String) -> CGFloat? {
            view.elements(where: { $0.kind == .text && $0.style.text == title }, limit: 1).first.map { view.rect(of: $0).minX }
        }
        let withImageX = labelX("With Image")
        let plainItemX = labelX("Plain Item")
        XCTAssertNotNil(withImageX)
        XCTAssertNotNil(plainItemX)
        XCTAssertEqual(withImageX ?? -1, plainItemX ?? -2, accuracy: 0.5)
    }

    func testFrameInRootMatchesTheLayerFrame() throws {
        let (view, window) = try makeView()
        let page = try XCTUnwrap(view.rustPage)
        for id in ["link", "switch"] {
            let item = try XCTUnwrap(page.lendRow([.string(id)]), id)
            let held = try XCTUnwrap(page.heldLayer(of: item, starts: true), id)
            defer { page.releaseRow(item) }
            let layer = try XCTUnwrap(view.attachmentLayer(id: id), id)
            XCTAssertTrue(layer === held)
            XCTAssertEqual(view.pageRect(id: id), layer.convert(layer.bounds, to: view.layer))
        }
        _ = window
    }

    func testOnMenuRoundTripsAndKeepsElementSize() throws {
        let doc = try LoomCompiler.compile("VStack { Text(\"a\").onMenu { emit(\"menu\", 1) } }")
        XCTAssertEqual(try Document(data: doc.encoded()), doc)
        let rt = LoomRustSession(document: doc)
        _ = rt.flush()
        var text: Element?
        rt.root.forEachDescendant { if $0.kind == .text { text = $0 } }
        XCTAssertNotNil(text?.style.onMenu)
        XCTAssertNil(text?.style.onTap)
        XCTAssertLessThanOrEqual(class_getInstanceSize(Element.self), 600)
    }
}
