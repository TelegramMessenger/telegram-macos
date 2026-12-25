import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
@testable import LoomTools
import LoomTelegram

extension SelectorRowTests {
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
}
