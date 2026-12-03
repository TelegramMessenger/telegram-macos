import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class ProxyEditorKeyboardFlowTests: XCTestCase {
    func testTabCyclesThroughVisibleProxyFieldsAndPassesOtherKeys() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("ProxyUI/Sources/ProxyUI/Loom/proxy.edit.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        var focused: [String] = []
        var passed = 0
        libraries.implementAction("ui.focus") { args, _ in focused.append(args[0].text) }
        libraries.implementAction("ui.pass") { _, _ in passed += 1 }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        let fieldOrders = [
            ("socks5", ["host", "port", "username", "password"]),
            ("mtp", ["host", "port", "secret"]),
            ("web", ["host", "secret"]),
        ]

        for (kind, order) in fieldOrders {
            runtime.set("kind", .string(kind))
            XCTAssertTrue(runtime.handle("key", [.string("tab")]))
            for field in order {
                XCTAssertTrue(runtime.handle("fieldKey", [.string("tab"), .string(field), .bool(false)]))
            }
            XCTAssertEqual(focused, order + ["host"], kind)
            XCTAssertEqual(passed, 0, kind)
            focused.removeAll()
        }

        XCTAssertTrue(runtime.handle("fieldKey", [.string("return"), .string("host"), .bool(true)]))
        XCTAssertTrue(runtime.handle("key", [.string("left")]))
        XCTAssertTrue(focused.isEmpty)
        XCTAssertEqual(passed, 2)
    }
}
