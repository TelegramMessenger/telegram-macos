import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomTelegram
@testable import LoomUI

final class FieldKeysAndPasteTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        LoomCompilation.useInProcessCompiler()
    }

    static let source = """
    import ui
    state title = ""
    state titleEntities = []
    state task = ""
    state log = []
    on fieldKey(name, id, send) {
        if name == "delete" && id == "task.1" && task == "" {
            log += ["delete:" + id]
        } else if name == "return" && !send {
            log += ["return:" + id]
        } else {
            log += ["pass:" + name + ":" + id + ":" + str(send)]
            ui.pass()
        }
    }
    on key(name) {
        log += ["key:" + name]
        ui.pass()
    }
    on paste(id, text) {
        if id == "task.1" && task == "" {
            log += ["paste:" + id + ":" + text]
        } else {
            ui.pass()
        }
    }
    VStack {
        RichInputRow(text: $title, id: "title", entities: titleEntities)
        TextField("Task", text: $task).id("task.1")
        Text("x").id("label")
    }
    """

    private var window: NSWindow?

    override func tearDown() {
        window?.close()
        window = nil
        super.tearDown()
    }

    private func makeView(_ source: String = FieldKeysAndPasteTests.source, native: Bool = true) throws -> LoomView {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("ui.pass") { _, call in (call.origin as? LoomView)?.passEvent() }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let view: LoomView
        if native {
            view = LoomView(document: doc, context: RichInputRowTests.context { _ in }, frame: NSRect(x: 0, y: 0, width: 400, height: 300), trust: .app)
        } else {
            view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 300), trust: .app)
        }
        view.runtime.libraries = libraries
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        self.window = window
        view.updateNow()
        return view
    }

    private func log(_ view: LoomView) -> [String] {
        (view.runtime.value(of: "log")?.asList ?? []).map { $0.text }
    }

    func testFocusedFieldIdFollowsTheFirstResponder() throws {
        for native in [true, false] {
            let view = try makeView(native: native)
            XCTAssertNil(view.focusedFieldId)
            XCTAssertTrue(view.focusField(id: "title"))
            XCTAssertEqual(view.focusedFieldId, "title")
            XCTAssertTrue(view.focusField(id: "task.1"))
            XCTAssertEqual(view.focusedFieldId, "task.1")
            window?.makeFirstResponder(nil)
            XCTAssertNil(view.focusedFieldId)
        }
    }

    func testFieldKeyGetsTheFocusedFieldAndTheSendFlag() throws {
        let view = try makeView()
        XCTAssertFalse(view.fieldKey("delete", send: false))
        XCTAssertEqual(log(view), [])

        XCTAssertTrue(view.focusField(id: "task.1"))
        XCTAssertTrue(view.fieldKey("delete", send: false))
        XCTAssertTrue(view.fieldKey("return", send: false))
        XCTAssertFalse(view.fieldKey("return", send: true))
        XCTAssertEqual(log(view), ["delete:task.1", "return:task.1", "pass:return:task.1:true"])

        view.runtime.set("task", .string("x"))
        view.updateNow()
        XCTAssertFalse(view.fieldKey("delete", send: false))
        XCTAssertTrue(view.focusField(id: "title"))
        XCTAssertFalse(view.fieldKey("delete", send: false))
        XCTAssertTrue(view.fieldKey("return", send: false))
        XCTAssertEqual(Array(log(view).suffix(3)), ["pass:delete:task.1:false", "pass:delete:title:false", "return:title"])
    }

    func testPassedFieldKeyLeavesKeyToTheScreenHandler() throws {
        let view = try makeView()
        XCTAssertTrue(view.focusField(id: "title"))
        XCTAssertFalse(view.fieldKey("delete", send: false))
        XCTAssertFalse(view.handleTaking("key", [.string("delete")]))
        XCTAssertEqual(log(view), ["pass:delete:title:false", "key:delete"])
        XCTAssertFalse(view.handleTaking("missing"))
    }

    func testOneParameterKeyHandlerIsUnchanged() throws {
        let view = try makeView("""
        import ui
        state a = ""
        state log = []
        on key(name) { if name == "delete" { log += [name] } else { ui.pass() } }
        TextField("A", text: $a).id("a")
        """)
        XCTAssertTrue(view.focusField(id: "a"))
        XCTAssertFalse(view.fieldKey("delete", send: false))
        XCTAssertFalse(view.paste("text"))
        XCTAssertTrue(view.handleTaking("key", [.string("delete"), .string("a"), .bool(false)]))
        XCTAssertFalse(view.handleTaking("key", [.string("return")]))
        XCTAssertEqual(log(view), ["delete"])
    }

    func testPasteRunsBeforeTheFieldAndPassesWhenTheScreenDeclines() throws {
        let view = try makeView()
        XCTAssertFalse(view.paste("one\ntwo"))
        XCTAssertTrue(view.focusField(id: "task.1"))
        XCTAssertTrue(view.paste("one\ntwo"))
        XCTAssertEqual(log(view), ["paste:task.1:one\ntwo"])
        XCTAssertTrue(view.focusField(id: "title"))
        XCTAssertFalse(view.paste("three"))
        XCTAssertEqual(log(view), ["paste:task.1:one\ntwo"])
    }

    func testViewWithFieldEventsIsReleased() throws {
        weak var weakView: LoomView?
        try autoreleasepool {
            let view = try makeView()
            XCTAssertTrue(view.focusField(id: "task.1"))
            _ = view.fieldKey("delete", send: false)
            _ = view.paste("x")
            weakView = view
            window?.makeFirstResponder(nil)
            window?.contentView = nil
            window?.close()
            window = nil
        }
        let deadline = Date().addingTimeInterval(2)
        while weakView != nil && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertNil(weakView, "LoomView leaked")
    }
}
