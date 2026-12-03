import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class ReportReasonFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("ReportUI/Sources/ReportUI/Loom/report.reason.loom"), encoding: .utf8)
    }

    func testReasonsSelectAndClose() throws {
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        libraries.implementAction("report.select") { args, _ in calls.append("select " + args[0].text) }
        libraries.implementAction("ui.done") { _, _ in calls.append("done") }
        XCTAssertThrowsError(try LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .user))
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.title, "PeerInfo.Report")
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["button"], .string("ReportReason.Report"))
        XCTAssertEqual(doc.meta["analytics"], .string("report.reason"))
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        var rows: [Element] = []
        func visit(_ e: Element) { if !e.style.id.isEmpty { rows.append(e) }; e.children.forEach(visit) }
        visit(runtime.root)
        XCTAssertEqual(rows.map { $0.style.id }, ["spam", "fake", "violence", "porno", "childAbuse", "copyright", "personalDetails", "illegalDrugs", "custom"])
        for id in ["fake", "custom"] {
            let row = try XCTUnwrap(rows.first { $0.style.id == id })
            runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        }
        XCTAssertTrue(runtime.handle("primary"))
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(calls, ["select fake", "done", "select custom", "done", "select spam", "done"])
    }
}
