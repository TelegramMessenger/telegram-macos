#if os(macOS)
import AppKit
#endif
import InputView
import LoomCompiler
import LoomCore
@testable import LoomUI
import PlatformServices
import XCTest
@testable import InputTextView

final class LoomInputFactoryTests: XCTestCase {
    lazy var window = EditorWindow(size: CGSize(width: 300, height: 400))
    private let form = """
    state title = "ab"
    state about = "one"
    state plain = "cd"
    VStack(spacing: 0) {
        TextField("Name", text: $title).rich(["measurementWidth": "available", "transforms": false]).frame(minHeight: 20, maxHeight: 20).limit(7).id("title").fillWidth()
        TextField("About", text: $about).rich(["measurementWidth": "available", "transforms": false]).frame(minHeight: 20, maxHeight: 160).id("about").fillWidth()
        TextField("Plain", text: $plain).id("plain").fillWidth()
    }
    """

    func show() throws -> any LoomPageView {
        UITestBootstrap.install()
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.hostTextFields()
        let view = LoomPlatformView.openPage(document: try LoomCompiler.compile(form), context: context, frame: CGRect(x: 0, y: 0, width: 300, height: 400), trust: .app)
        window.add(view)
        view.updateNow()
        return view
    }

    func testAPickedEmojiGoesInAtTheCaretOfTheFieldWithThatName() throws {
        let view = try show()
        let input = try XCTUnwrap(LoomRichInputControl.find(in: view, id: "title"))
        XCTAssertNil(LoomRichInputControl.find(in: view, id: "plain"))
        let editor = try XCTUnwrap(ChatInputTextView.owner(of: try XCTUnwrap(input.focusTarget as? any LoomPageView))).textView
        editor.setSelectedRange(NSRange(location: 1, length: 0))
        input.insert(.init(string: "🙂"))
        XCTAssertEqual(view.runtime.value(of: "title"), .string("a🙂b"))
        input.insert(.init(string: "👍"))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "title"), .string("a🙂👍b"))
        XCTAssertEqual(editor.string, "a🙂👍b")
        XCTAssertEqual(view.runtime.value(of: "about"), .string("one"))
        input.insert(.init(string: "🙂"))
        XCTAssertEqual(view.runtime.value(of: "title"), .string("a🙂👍b"))
        editor.setSelectedRange(NSRange(location: 1, length: 4))
        input.insert(.init(string: "🙂"))
        XCTAssertEqual(view.runtime.value(of: "title"), .string("a🙂b"))
    }

    func testARichFieldIsAsTallAsItsText() throws {
        let view = try show()
        let line = try XCTUnwrap(view.element(withId: "about")).frame.height
        view.runtime.set("about", .string(Array(repeating: "line", count: 5).joined(separator: "\n")))
        view.updateNow()
        let lines = try XCTUnwrap(view.element(withId: "about")).frame.height
        XCTAssertGreaterThan(lines, line * 2)
        XCTAssertLessThan(lines, 160)
        view.runtime.set("about", .string(Array(repeating: "line", count: 50).joined(separator: "\n")))
        view.updateNow()
        XCTAssertEqual(view.element(withId: "about")?.frame.height, 160)
    }

    #if os(macOS)
    func testAClickMovesTheCaretBetweenFormattedFieldsOfADirectPage() throws {
        final class KeyWindow: NSWindow {
            override var isKeyWindow: Bool { true }
            override var canBecomeKey: Bool { true }
        }
        UITestBootstrap.install()
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.hostTextFields()
        let app = LoomApplicationPage(id: "test.form", document: try LoomCompiler.compile(form), context: context, initialState: [:], frame: CGRect(x: 0, y: 0, width: 300, height: 400), trust: .app)
        let page = try XCTUnwrap(app.platformView)
        XCTAssertNil(app.view)
        let host = KeyWindow(contentRect: page.frame, styleMask: [.titled], backing: .buffered, defer: false)
        host.isReleasedWhenClosed = false
        defer { host.close() }
        host.contentView?.addSubview(page)
        app.startSources()
        page.updateNow()
        for name in ["title", "about", "plain", "about", "title"] {
            let rect = try XCTUnwrap(page.pageRect(id: name)), point = page.convert(CGPoint(x: rect.maxX - 4, y: rect.midY), to: nil)
            let hit = try XCTUnwrap(host.contentView?.hitTest(point))
            func event(_ kind: NSEvent.EventType) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(with: kind, location: point, modifierFlags: [], timestamp: 1, windowNumber: host.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            }
            hit.mouseDown(with: try event(.leftMouseDown))
            hit.mouseUp(with: try event(.leftMouseUp))
            page.updateNow()
            (host.firstResponder as? NSTextInputClient)?.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
            page.updateNow()
        }
        XCTAssertEqual(["title", "about", "plain"].map { app.value(of: $0)?.asString }, ["abxx", "onexx", "cdx"])
    }
    #endif

    func testAPlainFieldStaysWithTheEngineWhereThePlatformHasNoFieldOfItsOwn() throws {
        let view = try show(), plain = try XCTUnwrap(view.element(withId: "plain"))
        XCTAssertNotNil((view as! LoomView).nativeView(for: try XCTUnwrap(view.element(withId: "title"))))
        XCTAssertEqual((view as! LoomView).nativeView(for: plain) == nil, Platform.inputFields == nil)
        XCTAssertGreaterThan(plain.frame.height, 0)
    }
}
