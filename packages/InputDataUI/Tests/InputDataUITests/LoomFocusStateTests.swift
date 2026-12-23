import AppKit
import InputDataUI
import LoomAppKit
import LoomCompiler
import LoomCore
import LoomUI
import XCTest

final class LoomFocusStateTests: XCTestCase {
    private func makeScreen() throws -> LoomScreenController {
        UITestBootstrap.install()
        let document = try LoomCompiler.compile("""
        title "Focus"
        meta focusState = "focused"
        meta pressFocusState = "pressed"
        state focused = ""
        state pressed = ""
        state first = ""
        state second = ""
        VStack {
            TextField("First", text: $first).id("first").frame(height: 30)
            TextField("Second", text: $second).id("second").frame(height: 30)
        }
        """, trust: .app)
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        return try LoomScreenController(.binary(document.encoded()), environment: environment)
    }

    private func turn() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }

    func testFocusStateFollowsTheFocusedFieldWhileTheScreenIsVisible() throws {
        let window = Window(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: .titled, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let screen = try makeScreen()
        screen.loadViewIfNeeded(NSRect(x: 0, y: 0, width: 300, height: 200))
        window.contentView?.addSubview(screen.view)
        screen.viewWillAppear(false)
        screen.viewDidAppear(false)
        let loom = try XCTUnwrap(screen.loomView)
        loom.updateNow()
        for field in ["first", "second"] {
            XCTAssertTrue(loom.focusField(id: field))
            turn()
            XCTAssertEqual(loom.runtime.value(of: "focused"), .string(field))
        }
        window.makeFirstResponder(nil)
        turn()
        XCTAssertEqual(loom.runtime.value(of: "focused"), .string(""))
        _ = loom.focusField(id: "first")
        turn()
        screen.viewWillDisappear(false)
        XCTAssertEqual(loom.runtime.value(of: "focused"), .string(""))
        _ = loom.focusField(id: "second")
        turn()
        XCTAssertEqual(loom.runtime.value(of: "focused"), .string(""))
    }
}
