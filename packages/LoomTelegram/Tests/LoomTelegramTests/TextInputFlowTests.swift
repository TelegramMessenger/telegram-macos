import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class TextInputFlowTests: XCTestCase {
    private func runtime(_ state: [String: Value], results: @escaping (Value) -> Void, shakes: @escaping (String) -> Void) throws -> (LoomRuntime, Element) {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("InputDataUI/Sources/InputDataUI/Loom/input.text.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("ui.done") { args, _ in results(args.first ?? .null) }
        libraries.implementAction("ui.shake") { args, _ in shakes(args[0].text) }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["width"], .int(300))
        XCTAssertEqual(doc.meta["analytics"], .string("app.text_input"))
        let runtime = LoomRuntime(document: doc, initialState: state, libraries: libraries, trust: .app)
        var field: Element?
        func visit(_ e: Element) { if field == nil { if e.kind == .textField { field = e } else { e.children.forEach(visit) } } }
        visit(runtime.root)
        return (runtime, try XCTUnwrap(field))
    }

    func testReturnAndOKHandTheTextBackOnce() throws {
        var results: [Value] = []
        var shakes: [String] = []
        let (runtime, field) = try runtime(["text": .string("Family"), "placeholder": .string("Link name"), "limit": .int(32)], results: { results.append($0) }, shakes: { shakes.append($0) })
        XCTAssertEqual(field.style.placeholder, "Link name")
        runtime.set("text", .string("Family and friends"))
        runtime.perform(action: try XCTUnwrap(field.style.onTap), on: field)
        XCTAssertTrue(runtime.handle("primary"))
        runtime.perform(action: try XCTUnwrap(field.style.onTap), on: field)
        XCTAssertEqual(results, [.string("Family and friends")], "a second Return or OK while the modal closes does not call back again")
        XCTAssertEqual(shakes, [])
    }

    func testEmptyTextIsAValidResult() throws {
        var results: [Value] = []
        let (runtime, _) = try runtime(["limit": .int(32)], results: { results.append($0) }, shakes: { _ in })
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(results, [.string("")])
    }

    func testTextOverTheLimitShakesInsteadOfFinishing() throws {
        var results: [Value] = []
        var shakes: [String] = []
        let (runtime, field) = try runtime(["text": .string(String(repeating: "a", count: 33)), "limit": .int(32)], results: { results.append($0) }, shakes: { shakes.append($0) })
        runtime.perform(action: try XCTUnwrap(field.style.onTap), on: field)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(shakes, ["text", "text"])
        XCTAssertEqual(results, [])
        runtime.set("text", .string(String(repeating: "a", count: 32)))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(results, [.string(String(repeating: "a", count: 32))])
    }

    func testCounterFollowsTheLegacyLimitRule() throws {
        func counterShown(limit: Int, text: String) throws -> Bool {
            let (runtime, _) = try self.runtime(["text": .string(text), "limit": .int(limit)], results: { _ in }, shakes: { _ in })
            _ = runtime.flush()
            var texts: [String] = []
            func collect(_ e: Element) { if e.kind == .text { texts.append(e.style.text) }; e.children.forEach(collect) }
            collect(runtime.root)
            return texts.contains(String(limit - text.utf16.count))
        }
        XCTAssertTrue(try counterShown(limit: 32, text: String(repeating: "a", count: 20)))
        XCTAssertFalse(try counterShown(limit: 32, text: String(repeating: "a", count: 19)))
        XCTAssertFalse(try counterShown(limit: 12, text: String(repeating: "a", count: 10)))
    }
}
