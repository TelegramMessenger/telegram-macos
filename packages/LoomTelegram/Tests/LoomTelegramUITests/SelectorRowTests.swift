import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
@testable import LoomTools
import LoomTelegram

final class SelectorRowTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private func makeView(_ source: String) throws -> LoomView {
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func element(_ view: LoomView, _ match: (Element) -> Bool) -> Element? {
        var found: Element?
        view.runtime.root.forEachDescendant { if found == nil, match($0) { found = $0 } }
        return found
    }

    private func mouse(_ type: NSEvent.EventType, at e: Element, in view: LoomView, clicks: Int = 1) -> NSEvent {
        let r = view.rect(of: e)
        let p = view.convert(NSPoint(x: r.midX, y: r.midY), to: nil)
        return NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0, windowNumber: view.window!.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
    }

    func testSelectorRowFiresOnMouseDownOnce() throws {
        let view = try makeView("""
        Screen { Card { SelectorRow(title: "From", value: "Everyone", id: "from") } }
        """)
        var events: [String] = []
        view.onEmit = { name, args in events.append(name + ":" + (args.first?.text ?? "")) }
        let row = try XCTUnwrap(element(view) { $0.style.tapOnPress })
        view.mouseDown(with: mouse(.leftMouseDown, at: row, in: view))
        XCTAssertEqual(events, ["select:from"])
        XCTAssertTrue(view.activeElement === row)
        view.mouseUp(with: mouse(.leftMouseUp, at: row, in: view))
        XCTAssertEqual(events, ["select:from"])
    }

    func testPressClearsOnMouseMoveWhenTheMenuSwallowedMouseUp() throws {
        let view = try makeView("""
        Screen { Card { SelectorRow(title: "From", value: "Everyone", id: "from") } }
        """)
        let row = try XCTUnwrap(element(view) { $0.style.tapOnPress })
        let layer = try XCTUnwrap(row.renderObject as? CALayer)
        let idle = layer.backgroundColor
        view.mouseDown(with: mouse(.leftMouseDown, at: row, in: view))
        XCTAssertNotEqual(layer.backgroundColor, idle)
        let button = LoomView.primaryButtonDown
        defer { LoomView.primaryButtonDown = button }
        LoomView.primaryButtonDown = { true }
        view.mouseMoved(with: mouse(.mouseMoved, at: row, in: view))
        XCTAssertNotEqual(layer.backgroundColor, idle)
        LoomView.primaryButtonDown = { false }
        view.mouseMoved(with: mouse(.mouseMoved, at: row, in: view))
        XCTAssertEqual(layer.backgroundColor, idle)
    }

    func testRightClickOpensTheSameMenu() throws {
        let view = try makeView("""
        Screen { Card { SelectorRow(title: "From", value: "Everyone", id: "from"); RowSeparator(); SelectorRow(title: "Off", value: "V", id: "off", enabled: false) } }
        """)
        var events: [String] = []
        view.onEmit = { name, args in events.append(name + ":" + (args.first?.text ?? "")) }
        var rows: [Element] = []
        view.runtime.root.forEachDescendant { if $0.style.tapOnPress { rows.append($0) } }
        XCTAssertEqual(rows.count, 2)
        view.rightMouseDown(with: mouse(.rightMouseDown, at: rows[0], in: view))
        view.rightMouseDown(with: mouse(.rightMouseDown, at: rows[1], in: view))
        XCTAssertEqual(events, ["menu:from"])
    }

    func testDisabledSelectorEmitsDisabled() throws {
        let view = try makeView("""
        Screen { Card { SelectorRow(title: "From", value: "Everyone", id: "from", enabled: false) } }
        """)
        var events: [String] = []
        view.onEmit = { name, args in events.append(name + ":" + (args.first?.text ?? "")) }
        let row = try XCTUnwrap(element(view) { $0.style.tapOnPress })
        view.mouseDown(with: mouse(.leftMouseDown, at: row, in: view))
        view.mouseUp(with: mouse(.leftMouseUp, at: row, in: view))
        XCTAssertEqual(events, ["disabled:from"])
    }

    func testOrdinaryRowStillFiresOnMouseUp() throws {
        let view = try makeView("""
        Screen { Card { LinkRow(title: "Sound", id: "sound", value: "Note") } }
        """)
        var events: [String] = []
        view.onEmit = { name, args in events.append(name + ":" + (args.first?.text ?? "")) }
        let row = try XCTUnwrap(element(view) { $0.style.onTap != nil })
        XCTAssertFalse(row.style.tapOnPress)
        view.mouseDown(with: mouse(.leftMouseDown, at: row, in: view))
        XCTAssertEqual(events, [])
        view.mouseUp(with: mouse(.leftMouseUp, at: row, in: view))
        XCTAssertEqual(events, ["open:sound"])
    }

    func testArrowFollowsTheArrowParameter() throws {
        let shown = try makeView("Screen { Card { SelectorRow(title: \"T\", value: \"V\", id: \"a\") } }")
        XCTAssertNotNil(element(shown) { $0.kind == .image && $0.style.image == "next" })
        let hidden = try makeView("Screen { Card { SelectorRow(title: \"T\", value: \"V\", id: \"a\", arrow: false) } }")
        XCTAssertNil(element(hidden) { $0.kind == .image && $0.style.image == "next" })
    }

    func testRectOfMatchesHitTestingUnderScrollInsets() throws {
        let view = try makeView("""
        Screen { SectionGap(); Card { LinkRow(title: "A", id: "a"); RowSeparator(); SelectorRow(title: "B", value: "V", id: "b") } }
        """)
        view.setScrollInsets(top: 50, bottom: 10)
        let row = try XCTUnwrap(element(view) { $0.style.tapOnPress })
        let r = view.rect(of: row)
        XCTAssertEqual(r.height, 40)
        XCTAssertEqual(r.minX, 20)
        XCTAssertEqual(r.minY, 50 + 20 + 41)
        XCTAssertNotNil(view.hit(view.runtime.root, CGPoint(x: r.midX, y: r.midY), { $0 === row }))
    }

    func testTableRowPointerActivationUsesLiveLayoutAtRelease() throws {
        let view = try makeView("""
        meta tableRowPointerActivation = true
        state opensOnPress = false
        Screen { Card { LinkRow(title: "Contact", id: "contact").tapOnPress(opensOnPress) } }
        """)
        let row = try XCTUnwrap(view.element(withId: "contact"))
        var opens = 0
        view.onEmit = { name, _ in if name == "open" { opens += 1 } }

        view.mouseDown(with: mouse(.leftMouseDown, at: row, in: view))
        view.runtime.set("opensOnPress", .bool(true))
        view.updateNow()
        view.mouseUp(with: mouse(.leftMouseUp, at: row, in: view))
        XCTAssertEqual(opens, 0)

        view.mouseDown(with: mouse(.leftMouseDown, at: row, in: view))
        XCTAssertEqual(opens, 1)
        view.runtime.set("opensOnPress", .bool(false))
        view.updateNow()
        view.mouseUp(with: mouse(.leftMouseUp, at: row, in: view))
        XCTAssertEqual(opens, 2)
    }

    func testTableRowPointerActivationIgnoresLaterClicksInTheSequence() throws {
        for press in [false, true] {
            let view = try makeView("""
            meta tableRowPointerActivation = true
            Screen { Card { LinkRow(title: "Contact", id: "contact").tapOnPress(\(press)) } }
            """)
            let row = try XCTUnwrap(view.element(withId: "contact"))
            var opens = 0
            view.onEmit = { name, _ in if name == "open" { opens += 1 } }

            view.mouseDown(with: mouse(.leftMouseDown, at: row, in: view))
            view.mouseUp(with: mouse(.leftMouseUp, at: row, in: view))
            view.mouseDown(with: mouse(.leftMouseDown, at: row, in: view, clicks: 2))
            view.mouseUp(with: mouse(.leftMouseUp, at: row, in: view, clicks: 2))
            XCTAssertEqual(opens, 1)
        }
    }

    func testTapOnPressSurvivesTheBinaryRoundTrip() throws {
        let doc = try LoomCompiler.compile("Text(\"x\").tapOnPress().onTap { emit(\"a\") }")
        XCTAssertTrue(doc.nodes.contains { $0.props.contains { $0.key == .tapOnPress } })
        let decoded = try Document(data: doc.encoded())
        XCTAssertEqual(decoded, doc)
        let runtime = LoomRuntime(document: decoded)
        var flagged = false
        runtime.root.forEachDescendant { if $0.style.tapOnPress { flagged = true } }
        XCTAssertTrue(flagged || runtime.root.style.tapOnPress)
    }
}
