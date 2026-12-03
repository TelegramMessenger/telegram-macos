import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class PremiumLockFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("PremiumUI/Sources/PremiumUI/Loom/premium.lock.loom"), encoding: .utf8)
    }

    func testLockIsAnInvisibleModalTheUserCannotClose() throws {
        let libraries = LoomTelegramLibraries.registry()
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["presentation"]?.asString, "modal")
        XCTAssertEqual(doc.meta["closable"], .bool(false))
        XCTAssertEqual(doc.meta["modalBackground"]?.asString, "clear")
        XCTAssertNil(doc.meta["button"])
        XCTAssertNil(doc.meta["closeButton"])
        XCTAssertEqual(doc.title, "")

        let runtime = LoomRuntime(document: doc, initialState: [:], libraries: libraries, trust: .app)
        _ = runtime.flush()
        var ids: [String] = []
        runtime.root.forEachDescendant { if !$0.style.id.isEmpty { ids.append($0.style.id) } }
        XCTAssertEqual(ids, [])
        XCTAssertTrue(doc.handlers.isEmpty)
    }
}
