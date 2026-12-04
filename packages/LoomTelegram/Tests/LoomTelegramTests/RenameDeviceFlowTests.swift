import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class RenameDeviceFlowTests: XCTestCase {
    func testSaveRenamesAndFinishesOnlyWithinTheLimit() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("SessionsUI/Sources/SessionsUI/Loom/sessions.renamedevice.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        libraries.implementSource("device.systemName") { _, _, update in
            update(.string("MacBook Pro"))
            return {}
        }
        libraries.implementAction("device.rename") { args, _ in calls.append("rename:" + args[0].text) }
        libraries.implementAction("ui.done") { _, _ in calls.append("done") }
        libraries.implementAction("ui.shake") { args, _ in calls.append("shake:" + args[0].text) }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user), "device.rename needs app trust")
        XCTAssertEqual(doc.meta["presentation"]?.asString, "modal")
        XCTAssertEqual(doc.meta["button"]?.asString, "Modal.Save")
        XCTAssertEqual(doc.meta["returnKey"]?.asString, "primary")

        let runtime = LoomRuntime(document: doc, initialState: ["name": .string("Work MacBook"), "limit": .int(32)], libraries: libraries, trust: .app)
        runtime.activateSources()
        XCTAssertEqual(runtime.value(of: "systemName")?.text, "MacBook Pro")
        var field: Element?
        func visit(_ e: Element) { if field == nil { if e.kind == .textField { field = e } else { e.children.forEach(visit) } } }
        visit(runtime.root)
        let input = try XCTUnwrap(field)

        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls, ["rename:Work MacBook", "done"])

        calls = []
        runtime.perform(action: try XCTUnwrap(input.style.onTap), on: input)
        XCTAssertEqual(calls, ["rename:Work MacBook", "done"], "Return in the field emits submit, which the screen handles like Save")

        calls = []
        runtime.set("name", .string(String(repeating: "a", count: 33)))
        XCTAssertTrue(runtime.handle("primary"))
        runtime.perform(action: try XCTUnwrap(input.style.onTap), on: input)
        XCTAssertEqual(calls, ["shake:name", "shake:name"], "over the limit nothing is saved and the field shakes, as legacy validateInput")

        calls = []
        runtime.set("name", .string(String(repeating: "é", count: 32)))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls, ["rename:" + String(repeating: "é", count: 32), "done"])

        calls = []
        runtime.set("name", .string(""))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls, ["rename:", "done"], "an empty name goes back to the system name")
    }
}
