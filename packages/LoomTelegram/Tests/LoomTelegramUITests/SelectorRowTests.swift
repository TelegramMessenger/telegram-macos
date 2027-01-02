import XCTest
@testable import LoomCore
@testable import LoomUI
@testable import LoomTools
import LoomTelegram

final class SelectorRowTests: WindowTestCase {
    func testSelectorRowFiresOnMouseDownOnce() throws {
        let view = try mountTestView(testView("""
        Screen { Card { SelectorRow(title: "From", value: "Everyone", id: "from") } }
        """), windows: &windows)
        var events: [String] = []
        view.onEmit = { name, args in events.append(name + ":" + (args.first?.text ?? "")) }
        let row = try XCTUnwrap(element(view) { $0.style.tapOnPress })
        view.mouseDown(with: mouse(.leftMouseDown, at: row, in: view))
        XCTAssertEqual(events, ["select:from"])
        XCTAssertTrue(view.activeElementRect == view.rect(of: row))
        view.mouseUp(with: mouse(.leftMouseUp, at: row, in: view))
        XCTAssertEqual(events, ["select:from"])
    }

    func testPressClearsOnMouseMoveWhenTheMenuSwallowedMouseUp() throws {
        let view = try mountTestView(testView("""
        Screen { Card { SelectorRow(title: "From", value: "Everyone", id: "from") } }
        """), windows: &windows)
        let row = try XCTUnwrap(element(view) { $0.style.tapOnPress })
        func fill() -> CGColor? { displayLayers(view, row).compactMap(\.backgroundColor).first }
        let idle = fill()
        view.mouseDown(with: mouse(.leftMouseDown, at: row, in: view))
        XCTAssertNotEqual(fill(), idle)
        let button = LoomMacPageView.primaryButtonDown
        defer { LoomMacPageView.primaryButtonDown = button }
        LoomMacPageView.primaryButtonDown = { true }
        view.mouseMoved(with: mouse(.mouseMoved, at: row, in: view))
        XCTAssertNotEqual(fill(), idle)
        LoomMacPageView.primaryButtonDown = { false }
        view.mouseMoved(with: mouse(.mouseMoved, at: row, in: view))
        XCTAssertEqual(fill(), idle)
    }

    func testRightClickOpensTheSameMenu() throws {
        let view = try mountTestView(testView("""
        Screen { Card { SelectorRow(title: "From", value: "Everyone", id: "from"); RowSeparator(); SelectorRow(title: "Off", value: "V", id: "off", enabled: false) } }
        """), windows: &windows)
        var events: [String] = []
        view.onEmit = { name, args in events.append(name + ":" + (args.first?.text ?? "")) }
        let rows = view.elements(where: { $0.style.tapOnPress })
        XCTAssertEqual(rows.count, 2)
        view.rightMouseDown(with: mouse(.rightMouseDown, at: rows[0], in: view))
        view.rightMouseDown(with: mouse(.rightMouseDown, at: rows[1], in: view))
        XCTAssertEqual(events, ["menu:from"])
    }

    func testDisabledSelectorEmitsDisabled() throws {
        let view = try mountTestView(testView("""
        Screen { Card { SelectorRow(title: "From", value: "Everyone", id: "from", enabled: false) } }
        """), windows: &windows)
        var events: [String] = []
        view.onEmit = { name, args in events.append(name + ":" + (args.first?.text ?? "")) }
        let row = try XCTUnwrap(element(view) { $0.style.tapOnPress })
        view.mouseDown(with: mouse(.leftMouseDown, at: row, in: view))
        view.mouseUp(with: mouse(.leftMouseUp, at: row, in: view))
        XCTAssertEqual(events, ["disabled:from"])
    }

    func testOrdinaryRowStillFiresOnMouseUp() throws {
        let view = try mountTestView(testView("""
        Screen { Card { LinkRow(title: "Sound", id: "sound", value: "Note") } }
        """), windows: &windows)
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
        let view = try mountTestView(testView("""
        meta tableRowPointerActivation = true
        state opensOnPress = false
        Screen { Card { LinkRow(title: "Contact", id: "contact").tapOnPress(opensOnPress) } }
        """), windows: &windows)
        let row = try XCTUnwrap(view.element(withId: "contact"))
        var opens = 0
        view.onEmit = { name, _ in if name == "open" { opens += 1 } }

        view.mouseDown(with: mouse(.leftMouseDown, at: row, in: view))
        view.setAndUpdate("opensOnPress", .bool(true))
        view.mouseUp(with: mouse(.leftMouseUp, at: row, in: view))
        XCTAssertEqual(opens, 0)

        view.mouseDown(with: mouse(.leftMouseDown, at: row, in: view))
        XCTAssertEqual(opens, 1)
        view.setAndUpdate("opensOnPress", .bool(false))
        view.mouseUp(with: mouse(.leftMouseUp, at: row, in: view))
        XCTAssertEqual(opens, 2)
    }

    func testTableRowPointerActivationIgnoresLaterClicksInTheSequence() throws {
        for press in [false, true] {
            let view = try mountTestView(testView("""
            meta tableRowPointerActivation = true
            Screen { Card { LinkRow(title: "Contact", id: "contact").tapOnPress(\(press)) } }
            """), windows: &windows)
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
