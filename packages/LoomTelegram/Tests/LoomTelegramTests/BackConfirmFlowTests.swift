import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class BackConfirmFlowTests: XCTestCase {
    private func runtime(_ calls: @escaping (String, [Value]) -> Void) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let sourceURL = root.appendingPathComponent("InputDataUI/Tests/InputDataUITests/Fixtures/back.confirm.loom")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        for name in ["ui.confirm", "navigate.back"] {
            libraries.implementAction(name) { args, _ in calls(name, args) }
        }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        XCTAssertEqual(document.encoded(), try LoomScreenBuild.binary(at: sourceURL.deletingPathExtension().appendingPathExtension("loomb"), profile: .telegram), "the InputDataUI host test loads this fixture's .loomb")
        XCTAssertTrue(document.handlers.contains { $0.name == "back" })
        let runtime = try LoomRuntime(document: Document(data: document.encoded()), libraries: libraries, trust: .app)
        _ = runtime.flush()
        return runtime
    }

    func testBackAsksFirstWhenThereAreChangesAndLeavesOnlyAfterTheConfirmation() throws {
        var calls: [String] = []
        let runtime = try runtime { name, args in calls.append(([name] + args.map { $0.text }).joined(separator: " ")) }
        XCTAssertTrue(runtime.handle("back"))
        XCTAssertEqual(calls, ["ui.confirm discard Discard changes? Unsaved changes will be lost."])
        XCTAssertTrue(runtime.handle("discard"))
        XCTAssertEqual(calls.last, "navigate.back")
    }

    func testBackLeavesAtOnceWithoutChanges() throws {
        var calls: [String] = []
        let runtime = try runtime { name, _ in calls.append(name) }
        runtime.set("changed", .bool(false))
        _ = runtime.flush()
        XCTAssertTrue(runtime.handle("back"))
        XCTAssertEqual(calls, ["navigate.back"])
    }
}
