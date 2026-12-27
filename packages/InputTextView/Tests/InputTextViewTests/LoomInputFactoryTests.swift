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

    func show() throws -> LoomView {
        UITestBootstrap.install()
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.hostTextFields()
        let view = LoomView(document: try LoomCompiler.compile(form), context: context, frame: CGRect(x: 0, y: 0, width: 300, height: 400), trust: .app)
        window.add(view)
        view.updateNow()
        return view
    }

    func testAPickedEmojiGoesInAtTheCaretOfTheFieldWithThatName() throws {
        let view = try show()
        let input = try XCTUnwrap(LoomRichInputControl.find(in: view, id: "title"))
        XCTAssertNil(LoomRichInputControl.find(in: view, id: "plain"))
        let editor = try XCTUnwrap(ChatInputTextView.owner(of: try XCTUnwrap(input.focusTarget as? LoomView))).textView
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
        let line = try XCTUnwrap(view.element(id: "about")).frame.height
        view.runtime.set("about", .string(Array(repeating: "line", count: 5).joined(separator: "\n")))
        view.updateNow()
        let lines = try XCTUnwrap(view.element(id: "about")).frame.height
        XCTAssertGreaterThan(lines, line * 2)
        XCTAssertLessThan(lines, 160)
        view.runtime.set("about", .string(Array(repeating: "line", count: 50).joined(separator: "\n")))
        view.updateNow()
        XCTAssertEqual(view.element(id: "about")?.frame.height, 160)
    }

    func testAPlainFieldStaysWithTheEngineWhereThePlatformHasNoFieldOfItsOwn() throws {
        let view = try show(), plain = try XCTUnwrap(view.element(id: "plain"))
        XCTAssertNotNil(view.nativeView(for: try XCTUnwrap(view.element(id: "title"))))
        XCTAssertEqual(view.nativeView(for: plain) == nil, Platform.inputFields == nil)
        XCTAssertGreaterThan(plain.frame.height, 0)
    }
}
