import InputDataUI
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

    func testFocusStateFollowsTheFocusedFieldWhileTheScreenIsVisible() throws {
        let window = UITestBootstrap.window(300, 200, titled: true)
        defer { window.close() }
        let screen = try makeScreen()
        screen.loadViewIfNeeded(NSRect(x: 0, y: 0, width: 300, height: 200))
        window.contentView?.addSubview(screen.view)
        screen.viewWillAppear(false)
        screen.viewDidAppear(false)
        let loom = try XCTUnwrap(screen.loomView)
        loom.updateNow()
        func focused(_ change: () -> Void) -> String? {
            change()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            return loom.runtime.value(of: "focused")?.asString
        }
        for field in ["first", "second"] { XCTAssertEqual(focused { XCTAssertTrue(loom.focusField(id: field)) }, field) }
        XCTAssertEqual(focused { window.makeFirstResponder(nil) }, "")
        _ = focused { _ = loom.focusField(id: "first") }
        screen.viewWillDisappear(false)
        XCTAssertEqual(loom.runtime.value(of: "focused"), .string(""))
        XCTAssertEqual(focused { _ = loom.focusField(id: "second") }, "")
    }

    func testReturnBelongsToAFocusedEditorBeforeThePage() throws {
        final class Rules: PlatformTextLineRules {
            func adjustLine(_ rect: inout CGRect, at index: Int, in text: NSAttributedString) {}
            func spacing(at index: Int, before: Bool, in text: NSAttributedString) -> CGFloat { 0 }
        }
        UITestBootstrap.install()
        let window = UITestBootstrap.window(300, 200, titled: true)
        defer { window.close() }
        let document = try LoomCompiler.compile("""
        title "Return"
        meta returnKey = "submit"
        state sent = 0
        on submit() { sent += 1 }
        TimePicker(time: ["hours": 9, "minutes": 5]).id("time")
        """, trust: .app)
        let screen = try LoomScreenController(.binary(document.encoded()), environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) })
        screen.loadViewIfNeeded(NSRect(x: 0, y: 0, width: 300, height: 200))
        window.contentView?.addSubview(screen.view)
        let page = try XCTUnwrap(screen.loomView), rules = Rules()
        let editor = try XCTUnwrap(Platform.textEditors).makeEditor(size: CGSize(width: 200, height: 30), attributes: [:], rules: rules), field = try XCTUnwrap(editor.surface as? LoomView)
        page.addSubview(field)

        window.makeFirstResponder(field)
        XCTAssertEqual(screen.returnKeyAction(), .invokeNext)
        XCTAssertEqual(page.runtime.value(of: "sent"), .int(0))
        editor.isEditable = false
        XCTAssertEqual(screen.returnKeyAction(), .invoked)
        XCTAssertEqual(page.runtime.value(of: "sent"), .int(1))
        editor.isEditable = true
        XCTAssertTrue(window.makeFirstResponder(nil) && screen.returnKeyAction() == .invoked)
        XCTAssertTrue(page.focusField(id: "time") && screen.returnKeyAction() == .invoked)
        XCTAssertEqual(page.runtime.value(of: "sent"), .int(3))
    }

    #if !os(macOS)
    func testAProtectedViewStaysOutOfCaptures() {
        let view = LoomHostView(frame: .zero)
        for enabled in [true, false] { Hosts.current.protectFromCapture(view, enabled); XCTAssertEqual(view.preventsCapture, enabled) }
    }
    #endif
}
