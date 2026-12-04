import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomTelegram
@testable import LoomUI

final class FakeRichInput: LoomNativeTextInput {
    static var created = 0
    let field = NSTextField()
    var onSubmit: ((String) -> Void)?
    var view: NSView { field }
    var responder: NSResponder? { field }
    let changed: (Value) -> Void
    var rich: Value = .null

    init(_ changed: @escaping (Value) -> Void) {
        self.changed = changed
        FakeRichInput.created += 1
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        rich = element.style.rich
        if field.stringValue != element.style.text { field.stringValue = element.style.text }
    }

    func shake() {}
}

final class RichInputRowTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        LoomCompilation.useInProcessCompiler()
    }

    static let source = """
    state text = "Hello world"
    state entities = [["type": "bold", "offset": 0, "length": 5]]
    state log = []
    on input(id, raw, list) { entities = list; log += [id + ":" + raw + ":" + str(count(list))] }
    on submit(id) { log += ["submit:" + id] }
    VStack {
        RichInputRow(text: $text, id: "fact", entities: entities, placeholder: "Placeholder", limit: 1024, counter: true, linkHosts: ["t.me"])
        InputRow(text: $text, id: "plain")
    }
    """

    static func context(_ made: @escaping (FakeRichInput) -> Void) -> LoomUIContext {
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.nativeControls = [.textField]
        context.makeNativeControl = { element, changed in
            guard element.kind == .textField else { return nil }
            let input = FakeRichInput(changed)
            made(input)
            return input
        }
        return context
    }

    func testRichFieldCarriesEntitiesAndReportsTheirEdits() throws {
        var inputs: [FakeRichInput] = []
        let doc = try LoomCompiler.compile(Self.source, prelude: LoomPrelude.telegram)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = LoomView(document: doc, context: Self.context { inputs.append($0) }, frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        window.contentView = view
        view.updateNow()

        let rich = try XCTUnwrap(view.element(id: "fact"))
        XCTAssertEqual(rich.kind, .textField)
        XCTAssertEqual(rich.style.limit, 1024)
        guard case let .record(options) = rich.style.rich else { return XCTFail("no rich options") }
        XCTAssertEqual(options["counter"], .bool(true))
        XCTAssertEqual(options["transforms"], .bool(true))
        XCTAssertEqual(options["play"], .string("loop"))
        XCTAssertEqual(options["linkHosts"], .list([.string("t.me")]))
        XCTAssertEqual(options["entities"], .list([.record(["type": .string("bold"), "offset": .int(0), "length": .int(5)])]))
        XCTAssertEqual(view.element(id: "plain")?.style.rich, .null)

        XCTAssertTrue(view.focusField(id: "fact"))
        let input = try XCTUnwrap(inputs.first { $0.rich != .null })
        XCTAssertEqual(input.rich, rich.style.rich)
        let italic: Value = .list([.record(["type": .string("italic"), "offset": .int(6), "length": .int(5)]), .record(["type": .string("bold"), "offset": .int(0), "length": .int(5)])])
        input.changed(.record(["text": .string("Hello there"), "entities": italic]))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "text"), .string("Hello there"))
        XCTAssertEqual(view.runtime.value(of: "entities"), italic)
        XCTAssertEqual(view.runtime.value(of: "log"), .list([.string("fact:Hello there:2")]))
        guard case let .record(updated) = view.element(id: "fact")?.style.rich else { return XCTFail("no rich options") }
        XCTAssertEqual(updated["entities"], italic)
        XCTAssertEqual(input.field.stringValue, "Hello there")

        input.onSubmit?("Hello there")
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "log"), .list([.string("fact:Hello there:2"), .string("submit:fact")]))
    }

    func testRichAndPlainRowsLayOutWithTheirLegacyInsets() throws {
        let doc = try LoomCompiler.compile(Self.source, prelude: LoomPrelude.telegram)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        var context = Self.context { _ in }
        context.measureNativeControl = { _, width in CGSize(width: width, height: 16) }
        let view = LoomView(document: doc, context: context, frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        window.contentView = view
        view.updateNow()
        let rich = try XCTUnwrap(view.element(id: "fact"))
        XCTAssertEqual(rich.frame, CGRect(x: 14, y: 12, width: 400 - 14 - 18, height: 16))
        XCTAssertEqual(rich.parent?.frame.height, 40)
    }

    func testReactionRowCarriesItsModeAndReachesTheTrailingEdge() throws {
        let source = """
        state text = "👍"
        state level = nil
        on input(id, raw, list) { text = raw }
        VStack {
            ReactionInputRow(text: $text, id: "emojies", placeholder: "Add", level: level, builtin: ["10", "90"])
        }
        """
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 340, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        var inputs: [FakeRichInput] = []
        var context = Self.context { inputs.append($0) }
        context.measureNativeControl = { _, width in CGSize(width: width, height: 22) }
        let view = LoomView(document: doc, context: context, frame: NSRect(x: 0, y: 0, width: 340, height: 300))
        window.contentView = view
        view.updateNow()
        let field = try XCTUnwrap(view.element(id: "emojies"))
        XCTAssertEqual(field.frame, CGRect(x: 14, y: 12, width: 340 - 14, height: 22))
        XCTAssertEqual(field.parent?.frame.height, 46)
        guard case let .record(options) = field.style.rich else { return XCTFail("no rich options") }
        XCTAssertEqual(options["reactions"], .bool(true))
        XCTAssertEqual(options["transforms"], .bool(false))
        XCTAssertEqual(options["level"], .null)
        XCTAssertEqual(options["builtin"], .list([.string("10"), .string("90")]))

        XCTAssertTrue(view.focusField(id: "emojies"))
        let input = try XCTUnwrap(inputs.first { $0.rich != .null })
        input.changed(.record(["text": .string("👍🥳"), "entities": .list([])]))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "text"), .string("👍🥳"))
        view.runtime.set("level", .int(2))
        view.updateNow()
        guard case let .record(levelled) = view.element(id: "emojies")?.style.rich else { return XCTFail("no rich options") }
        XCTAssertEqual(levelled["level"], .int(2))
        XCTAssertEqual(input.rich, view.element(id: "emojies")?.style.rich)
    }
}
