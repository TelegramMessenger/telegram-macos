import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
@testable import LoomTools
import LoomTelegram

final class ContextMenuTests: XCTestCase {
    let source = """
    state on = false
    Screen {
        Card { LinkRow(title: "Link", id: "link", value: "v"); RowSeparator(); SwitchRow(title: "Switch", on: on, id: "switch") }
        Footer(text: "Footer")
    }
    """

    func makeView() throws -> (LoomView, NSWindow) {
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        view.updateNow()
        return (view, window)
    }

    func row(_ view: LoomView, _ title: String) -> Element {
        var found: Element?
        view.runtime.root.forEachDescendant { e in
            if found == nil, e.style.onTap != nil, e.kind == .hstack || e.kind == .zstack {
                var hasTitle = false
                e.forEachDescendant { if $0.kind == .text, $0.style.text == title { hasTitle = true } }
                if hasTitle { found = e }
            }
        }
        return found!
    }

    func event(_ type: NSEvent.EventType, _ view: LoomView, _ e: Element, flags: NSEvent.ModifierFlags = []) -> NSEvent {
        let rect = view.renderer.layerFrameInRoot(e)!
        let windowPoint = view.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
        return NSEvent.mouseEvent(with: type, location: windowPoint, modifierFlags: flags, timestamp: 0, windowNumber: view.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    func testRightClickOnRowEmitsMenuWithTheEvent() throws {
        let (view, window) = try makeView()
        var events: [(String, [Value], NSEvent?)] = []
        view.onEmit = { [weak view] name, args in events.append((name, args, view?.menuEvent)) }
        let link = row(view, "Link")
        view.rightMouseDown(with: event(.rightMouseDown, view, link))
        XCTAssertEqual(events.map { $0.0 }, ["menu"])
        XCTAssertEqual(events.first?.1, [.string("link")])
        XCTAssertEqual(events.first?.2?.type, .rightMouseDown)
        XCTAssertNil(view.menuEvent)
        view.rightMouseDown(with: event(.rightMouseDown, view, row(view, "Switch")))
        XCTAssertEqual(events.last?.1, [.string("switch")])
        XCTAssertEqual(view.runtime.value(of: "on"), .bool(false))
        _ = window
    }

    func testControlClickOpensTheMenuAndNeverActivates() throws {
        let (view, window) = try makeView()
        var names: [String] = []
        view.onEmit = { name, _ in names.append(name) }
        let link = row(view, "Link")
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
        var footer: Element?
        view.runtime.root.forEachDescendant { if $0.kind == .text, $0.style.text == "Footer" { footer = $0 } }
        view.rightMouseDown(with: event(.rightMouseDown, view, footer!))
        XCTAssertEqual(names, [])
        _ = window
    }

    func testAccessibilityShowMenuOnlyWhereThereIsAMenu() throws {
        let (view, window) = try makeView()
        var events: [(String, [Value], NSEvent?)] = []
        view.onEmit = { [weak view] name, args in events.append((name, args, view?.menuEvent)) }
        let elements = (view.accessibilityChildren() ?? []).compactMap { $0 as? LoomAccessibilityElement }
        let link = try XCTUnwrap(elements.first { $0.element === row(view, "Link") })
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
        let doc = try Document(data: LoomCompiler.compile(menuSource, prelude: LoomPrelude.telegram).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 240, height: 100))
        view.updateNow()
        var withImageX: CGFloat?
        var plainItemX: CGFloat?
        view.runtime.root.forEachDescendant { e in
            if e.kind == .text, e.style.text == "With Image" {
                withImageX = view.renderer.layerFrameInRoot(e)?.minX
            } else if e.kind == .text, e.style.text == "Plain Item" {
                plainItemX = view.renderer.layerFrameInRoot(e)?.minX
            }
        }
        XCTAssertNotNil(withImageX)
        XCTAssertNotNil(plainItemX)
        XCTAssertEqual(withImageX ?? -1, plainItemX ?? -2, accuracy: 0.5)
    }

    func testFrameInRootMatchesTheLayerFrame() throws {
        let (view, window) = try makeView()
        for title in ["Link", "Switch"] {
            let e = row(view, title)
            XCTAssertEqual(view.frameInRoot(e), view.renderer.layerFrameInRoot(e))
        }
        _ = window
    }

    func testOnMenuRoundTripsAndKeepsElementSize() throws {
        let doc = try LoomCompiler.compile("VStack { Text(\"a\").onMenu { emit(\"menu\", 1) } }")
        XCTAssertEqual(try Document(data: doc.encoded()), doc)
        let rt = LoomRuntime(document: doc)
        _ = rt.flush()
        var text: Element?
        rt.root.forEachDescendant { if $0.kind == .text { text = $0 } }
        XCTAssertNotNil(text?.style.onMenu)
        XCTAssertNil(text?.style.onTap)
        XCTAssertLessThanOrEqual(class_getInstanceSize(Element.self), 600)
    }
}
