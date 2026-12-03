import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class EditTagLabelFlowTests: XCTestCase {
    private struct Call: Equatable {
        let name: String
        let arguments: [Value]

        init(_ name: String, _ arguments: [Value] = []) {
            self.name = name
            self.arguments = arguments
        }
    }

    private final class Calls {
        var values: [Call] = []
    }

    private func screen(reaction: Value, label: String = "", calls: Calls) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let path = root.appendingPathComponent("EditTagLabelUI/Sources/EditTagLabelUI/Loom/chat.savedtagname.loom")
        let source = try String(contentsOf: path, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        for name in ["savedTag.save", "ui.done", "savedTag.showSuccess"] {
            libraries.implementAction(name) { arguments, _ in calls.values.append(Call(name, arguments)) }
        }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["button"], .string("Modal.Done"))
        XCTAssertEqual(document.meta["closeButton"], .bool(true))
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        XCTAssertEqual(document.meta["analytics"], .string("chat.saved_tag_name"))
        return LoomRuntime(document: document, initialState: ["reaction": reaction, "label": .string(label)], libraries: libraries, trust: .app)
    }

    private func field(_ runtime: LoomRuntime) throws -> Element {
        _ = runtime.flush()
        func find(_ element: Element) -> Element? {
            if element.style.id == "label" { return element }
            for child in element.children {
                if let result = find(child) { return result }
            }
            return nil
        }
        let element = try XCTUnwrap(find(runtime.root))
        XCTAssertEqual(element.kind, .textField)
        XCTAssertEqual(element.style.limit, 12)
        XCTAssertEqual(element.style.placeholder, "Chat.Reaction.EditTag.Placeholder")
        return element
    }

    func testDoneSavesTheEditedLabelAndOnlySubmitsOnce() throws {
        let reaction: Value = .record(["builtin": .string("👍")])
        let calls = Calls()
        let runtime = try screen(reaction: reaction, label: "Ideas", calls: calls)
        let input = try field(runtime)
        XCTAssertEqual(input.style.text, "Ideas")
        runtime.writeBinding(input, .string("  To Do  "))
        XCTAssertTrue(calls.values.isEmpty)
        XCTAssertTrue(runtime.handle("primary"))
        runtime.perform(action: try XCTUnwrap(input.style.onTap), on: input)
        XCTAssertEqual(calls.values, [Call("savedTag.save", [reaction, .string("  To Do  ")]), Call("savedTag.showSuccess"), Call("ui.done")])
        XCTAssertEqual(runtime.value(of: "label"), .string("  To Do  "))
        XCTAssertEqual(runtime.value(of: "submitted"), .bool(true))
    }

    func testReturnRemovesClearedLabelAndPreservesCustomReactionId() throws {
        let reaction: Value = .record(["custom": .int(5_435_957_248_314_579_621)])
        let calls = Calls()
        let runtime = try screen(reaction: reaction, label: "Old ✨", calls: calls)
        let input = try field(runtime)
        runtime.writeBinding(input, .string(""))
        XCTAssertTrue(runtime.handle("submit", [.string("other")]))
        XCTAssertTrue(calls.values.isEmpty)
        runtime.perform(action: try XCTUnwrap(input.style.onTap), on: input)
        XCTAssertEqual(calls.values, [Call("savedTag.save", [reaction, .null]), Call("savedTag.showSuccess"), Call("ui.done")])
        XCTAssertEqual(runtime.value(of: "label"), .string(""))
        XCTAssertEqual(runtime.value(of: "reaction"), reaction)
        XCTAssertEqual(runtime.value(of: "submitted"), .bool(true))
    }

    func testCloseDiscardsAnEdit() throws {
        let calls = Calls()
        let runtime = try screen(reaction: .record(["stars": .bool(true)]), calls: calls)
        let input = try field(runtime)
        XCTAssertEqual(input.style.text, "")
        runtime.writeBinding(input, .string("Draft"))
        XCTAssertFalse(runtime.handle("close"))
        XCTAssertTrue(calls.values.isEmpty)
        XCTAssertEqual(runtime.value(of: "label"), .string("Draft"))
        XCTAssertEqual(runtime.value(of: "submitted"), .bool(false))
    }
}
