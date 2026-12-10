import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class FactCheckFlowTests: XCTestCase {
    private struct Call: Equatable {
        let name: String
        let arguments: [Value]

        init(_ name: String, _ arguments: [Value] = []) {
            self.name = name
            self.arguments = arguments
        }
    }

    private func screen(original: String = "", entities: Value = .list([]), limit: Int? = nil, linkHost: String? = "t.me", record: @escaping (Call) -> Void) throws -> (LoomRuntime, Element) {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.fact_check.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        for name in ["factCheck.save", "factCheck.remove", "ui.toast", "ui.shake", "ui.done"] {
            libraries.implementAction(name) { arguments, _ in record(Call(name, arguments)) }
        }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.title, "FactCheck.Title")
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["button"], .string("Modal.Done"))
        XCTAssertEqual(document.meta["closeButton"], .bool(true))
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        XCTAssertEqual(document.meta["analytics"], .string("chat.fact_check"))
        XCTAssertEqual(document.meta["buttonState"], .string("button"))
        let runtime = LoomRuntime(document: document, initialState: [
            "originalText": .string(original),
            "originalEntities": entities,
            "text": .string(original),
            "entities": entities,
            "configuration": .record(["linkHost": linkHost.map(Value.string) ?? .null, "lengthLimit": limit.map(Value.int) ?? .null]),
        ], libraries: libraries, trust: .app)
        _ = runtime.flush()

        func editor(_ element: Element) -> Element? {
            if element.style.id == "factCheck" { return element }
            return element.children.lazy.compactMap(editor).first
        }

        let field = try XCTUnwrap(editor(runtime.root))
        XCTAssertEqual(field.kind, .textField)
        XCTAssertEqual(field.style.placeholder, "FactCheck.Placeholder")
        XCTAssertEqual(field.style.text, original)
        guard case let .record(options) = field.style.rich else { XCTFail("the editor is not rich"); return (runtime, field) }
        XCTAssertEqual(options["entities"], entities)
        XCTAssertEqual(options["linkHosts"], .list([.string(linkHost ?? "")]))
        XCTAssertEqual(options["counter"], .bool((limit ?? 1024) > 5))
        XCTAssertEqual(field.style.limit, limit ?? 1024)
        return (runtime, field)
    }

    private let bold: Value = .list([.record(["type": .string("bold"), "offset": .int(0), "length": .int(3)])])

    private func edit(_ runtime: LoomRuntime, _ field: Element, _ text: String, _ entities: Value = .list([])) {
        runtime.writeBinding(field, .string(text), newValue: .record(["text": .string(text), "entities": entities]))
    }

    func testMissingLinkHostAndExplicitZeroLimit() throws {
        _ = try screen(limit: 0, linkHost: nil) { _ in }
    }

    func testEnterSavesAnEditedFactCheckOnce() throws {
        var calls: [Call] = []
        let (runtime, field) = try screen(original: "Old correction", entities: bold) { calls.append($0) }
        edit(runtime, field, "Updated correction\nSecond line", bold)
        _ = runtime.flush()
        runtime.perform(action: try XCTUnwrap(field.style.onTap), on: field)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls, [
            Call("factCheck.save", [.string("Updated correction\nSecond line"), bold]),
            Call("ui.toast", [.string("FactCheck.Save.Updated")]),
            Call("ui.done"),
        ])
        XCTAssertEqual(runtime.value(of: "text"), .string("Updated correction\nSecond line"))
        XCTAssertEqual(runtime.value(of: "submitted"), .bool(true))
    }

    func testClearingAnExistingFactCheckRemovesIt() throws {
        var calls: [Call] = []
        let (runtime, field) = try screen(original: "Old correction") { calls.append($0) }
        edit(runtime, field, "")
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls, [
            Call("factCheck.remove"),
            Call("ui.toast", [.string("FactCheck.Save.Delete")]),
            Call("ui.done"),
        ])
        XCTAssertEqual(runtime.value(of: "text"), .string(""))
        XCTAssertEqual(runtime.value(of: "submitted"), .bool(true))
    }

    func testUnchangedTextAndRevertedEditsNeverSubmit() throws {
        for original in ["", "Old correction"] {
            var calls: [Call] = []
            let (runtime, field) = try screen(original: original) { calls.append($0) }
            XCTAssertTrue(runtime.handle("primary"))
            edit(runtime, field, "Draft")
            edit(runtime, field, original)
            runtime.perform(action: try XCTUnwrap(field.style.onTap), on: field)
            XCTAssertEqual(calls, Array(repeating: Call("ui.shake", [.string("factCheck")]), count: 2))
            XCTAssertEqual(runtime.value(of: "text"), .string(original))
            XCTAssertEqual(runtime.value(of: "submitted"), .bool(false))
        }
    }

    func testUTF16LimitAppliesBeforeCreatingAFactCheck() throws {
        var calls: [Call] = []
        let (runtime, field) = try screen(limit: 6) { calls.append($0) }
        edit(runtime, field, "🙂🙂🙂a")
        _ = runtime.flush()
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls, [Call("ui.shake", [.string("factCheck")])])
        XCTAssertEqual(runtime.value(of: "submitted"), .bool(false))
        edit(runtime, field, "🙂🙂🙂")
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls, [
            Call("ui.shake", [.string("factCheck")]),
            Call("factCheck.save", [.string("🙂🙂🙂"), .list([])]),
            Call("ui.toast", [.string("FactCheck.Save.Updated")]),
            Call("ui.done"),
        ])
        XCTAssertEqual(runtime.value(of: "text"), .string("🙂🙂🙂"))
        XCTAssertEqual(runtime.value(of: "submitted"), .bool(true))
    }

    private func button(_ title: String, _ enabled: Bool, _ destructive: Bool) -> Value {
        .record(["title": .string(title), "enabled": .bool(enabled), "destructive": .bool(destructive)])
    }

    func testPrimaryButtonIsDisabledUntilChangedAndRedRemoveWhenCleared() throws {
        let (runtime, field) = try screen(original: "Old correction") { _ in }
        XCTAssertEqual(runtime.value(of: "button"), button("Modal.Done", false, false))
        edit(runtime, field, "Old correction!")
        XCTAssertEqual(runtime.value(of: "button"), button("Modal.Done", true, false))
        edit(runtime, field, "")
        XCTAssertEqual(runtime.value(of: "button"), button("Modal.Remove", true, true))
        edit(runtime, field, "Old correction")
        XCTAssertEqual(runtime.value(of: "button"), button("Modal.Done", false, false))
        edit(runtime, field, "Old correction", bold)
        XCTAssertEqual(runtime.value(of: "button"), button("Modal.Done", true, false))
        edit(runtime, field, "Old correction")
        XCTAssertEqual(runtime.value(of: "button"), button("Modal.Done", false, false))

        let (fresh, freshField) = try screen() { _ in }
        edit(fresh, freshField, "New")
        XCTAssertEqual(fresh.value(of: "button"), button("Modal.Done", true, false))
        edit(fresh, freshField, "")
        XCTAssertEqual(fresh.value(of: "button"), button("Modal.Done", false, false))
    }

    func testFormattingAloneIsAnEditAndSavesTheNewEntities() throws {
        var calls: [Call] = []
        let (runtime, field) = try screen(original: "Old correction") { calls.append($0) }
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls, [Call("ui.shake", [.string("factCheck")])])
        edit(runtime, field, "Old correction", bold)
        XCTAssertEqual(runtime.value(of: "entities"), bold)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls, [
            Call("ui.shake", [.string("factCheck")]),
            Call("factCheck.save", [.string("Old correction"), bold]),
            Call("ui.toast", [.string("FactCheck.Save.Updated")]),
            Call("ui.done"),
        ])
    }

    func testAPlainStringEditKeepsTheEntities() throws {
        let (runtime, field) = try screen(original: "Old correction", entities: bold) { _ in }
        runtime.writeBinding(field, .string("Old correction"))
        XCTAssertEqual(runtime.value(of: "entities"), bold)
        XCTAssertEqual(runtime.value(of: "button"), button("Modal.Done", false, false))
    }
}
