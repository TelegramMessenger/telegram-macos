@testable import InputDataUI
import LoomTools
import XCTest

final class LoomFocusStateTests: XCTestCase {
    private let fields = """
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
        """

    private func screen(_ source: String, in window: Window? = nil) throws -> LoomScreenController {
        UITestBootstrap.install()
        LoomCompilation.useInProcessCompiler()
        let screen = try LoomScreenController(.screen(id: "test.focus", bundled: source), environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) })
        if let window { screen.loadViewIfNeeded(NSRect(x: 0, y: 0, width: 300, height: 200)); window.contentView?.addSubview(screen.view) }
        return screen
    }

    func testAClosedSearchGivesTheKeyboardUp() throws {
        let window = UITestBootstrap.window(300, 200, titled: true)
        defer { window.close() }
        let page = try screen("meta search = \"searching\"\nstate searching = false\nSpacer()", in: window)
        for shown in [true, false] {
            page.set("searching", .bool(shown)); page.platformView?.updateNow()
            let input = try XCTUnwrap(page.searchBand?.searchInput)
            XCTAssertEqual(window.firstResponder === input, shown)
        }
    }

    func testAClosedPanelGivesTheKeyboardBackToTheFieldThatHadIt() throws {
        let window = UITestBootstrap.window(300, 200, titled: true)
        defer { LoomPopovers.closeAll(in: window); window.close() }
        let owner = try screen(fields, in: window)
        defer { withExtendedLifetime(owner) {} }
        let loom = try XCTUnwrap(owner.platformView)
        XCTAssertTrue(loom.focusField(id: "second", selectAll: false))
        let field = try XCTUnwrap(window.focusTarget)
        for dropped in [false, true] {
            let panel = try screen(fields), popover = try XCTUnwrap(LoomPopovers.show(panel, in: loom, element: "first", isStatic: true))
            XCTAssertTrue(try XCTUnwrap(panel.platformView).focusField(id: "first", selectAll: false) && (!dropped || window.makeFirstResponder(nil)))
            popover.close(animated: false); XCTAssertEqual(loom.focusedFieldId, "second")
            XCTAssertTrue(window.focusTarget === field, "focus dropped in the panel: \(dropped)")
        }
    }

    func testAClickBesideTheFieldsKeepsTheKeyboardInTheLastField() throws {
        for nested in [false, true] {
            let window = UITestBootstrap.window(300, 200, titled: true)
            defer { window.close() }
            let page = try screen(fields.replacingOccurrences(of: "TextField(\"Second\"", with: "if first == \"\" { TextField(\"Second\"") + "\n}", in: nested ? nil : window)
            let screen = nested ? try self.screen("title \"Page\"\nVStack {}", in: window) : page
            if nested { page.loadViewIfNeeded(NSRect(x: 0, y: 0, width: 300, height: 200)); screen.platformView?.addSubview(page.view) }
            screen.viewWillAppear(false)
            screen.viewDidAppear(false)
            let loom = try XCTUnwrap(page.platformView)
            loom.updateNow()
            func typingField() -> String? { XCTAssertTrue(window.makeFirstResponder(loom) && window.makeFirstResponder(screen.firstResponder())); return loom.focusedFieldId }
            XCTAssertEqual(typingField(), nested ? nil : "first")
            XCTAssertTrue(loom.focusField(id: "second", selectAll: false))
            window.sendEvent(UITestBootstrap.event(.mouseDown, in: window))
            XCTAssertEqual(typingField(), "second")
            page.set("first", .string("x"))
            wait { loom.element(withId: "second") == nil && loom.focusedFieldId != "second" }
            XCTAssertEqual(typingField(), nested ? nil : "first")
        }
    }

    func testFocusStateFollowsTheFocusedFieldWhileTheScreenIsVisible() throws {
        let window = UITestBootstrap.window(300, 200, titled: true)
        defer { window.close() }
        let screen = try screen(fields, in: window)
        screen.viewWillAppear(false)
        screen.viewDidAppear(false)
        let loom = try XCTUnwrap(screen.platformView)
        loom.updateNow()
        func focused(_ change: () -> Void) -> String? {
            change()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            return loom.runtime.value(of: "focused")?.asString
        }
        for field in ["first", "second"] { XCTAssertEqual(focused { XCTAssertTrue(loom.focusField(id: field, selectAll: false)) }, field) }
        XCTAssertEqual(focused { window.makeFirstResponder(nil) }, "")
        _ = focused { _ = loom.focusField(id: "first", selectAll: false) }
        screen.viewWillDisappear(false)
        XCTAssertEqual(loom.runtime.value(of: "focused"), .string(""))
        XCTAssertEqual(focused { _ = loom.focusField(id: "second", selectAll: false) }, "")
    }

    func testReturnBelongsToAFocusedEditorBeforeThePage() throws {
        let window = UITestBootstrap.window(300, 200, titled: true)
        defer { window.close() }
        let screen = try screen("""
        title "Return"
        meta returnKey = "submit"
        state sent = 0
        on submit() { sent += 1 }
        TimePicker(time: ["hours": 9, "minutes": 5]).id("time")
        """, in: window)
        let page = try XCTUnwrap(screen.platformView)
        let editor = try XCTUnwrap(Platform.textEditors).makeEditor(size: CGSize(width: 200, height: 30), attributes: [:], rules: .none), field = try XCTUnwrap(editor.surface as? any LoomPageView)
        page.addSubview(field)

        window.makeFirstResponder(field)
        XCTAssertEqual(screen.returnKeyAction(), .invokeNext)
        XCTAssertEqual(page.runtime.value(of: "sent"), .int(0))
        editor.isEditable = false
        XCTAssertEqual(screen.returnKeyAction(), .invoked)
        XCTAssertEqual(page.runtime.value(of: "sent"), .int(1))
        editor.isEditable = true
        XCTAssertTrue(window.makeFirstResponder(nil) && screen.returnKeyAction() == .invoked)
        XCTAssertTrue(page.focusField(id: "time", selectAll: false) && screen.returnKeyAction() == .invoked)
        XCTAssertEqual(page.runtime.value(of: "sent"), .int(3))
    }

    func testAPanelThatTakesNoFocusLeavesTheKeyboardInTheField() throws {
        let window = UITestBootstrap.window(300, 200, titled: true, key: true)
        defer { LoomPopovers.closeAll(in: window); window.close() }
        let owner = try screen(fields, in: window)
        defer { withExtendedLifetime(owner) {} }
        let loom = try XCTUnwrap(owner.platformView), panel = try screen("title \"Panel\"\nmeta autoFocus = false\nText(\"Panel\")")
        XCTAssertTrue(loom.focusField(id: "first", selectAll: false))
        let field = try XCTUnwrap(window.focusTarget)
        XCTAssertNotNil(LoomPopovers.show(panel, in: loom, element: "first", isStatic: true))
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        UITestBootstrap.press(.Space, " ", in: window)
        XCTAssertTrue(window.focusTarget === field)
    }

    #if !os(macOS)
    func testAProtectedViewStaysOutOfCaptures() {
        let view = LoomHostView(frame: .zero)
        for enabled in [true, false] { Hosts.current.protectFromCapture(view, enabled); XCTAssertEqual(view.preventsCapture, enabled) }
    }
    #endif
}
