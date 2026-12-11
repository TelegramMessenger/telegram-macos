import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class SuggestPostFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("ChannelSettingsUI/Sources/ChannelSettingsUI/Loom/channel.suggestpost.loom"), encoding: .utf8)
    }

    func testToggleSlideAndSave() throws {
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        libraries.implementSource("suggestPost.state") { _, _, update in
            update(.record(["ready": .bool(true), "linkedMonoforumId": .null, "stars": .null, "maximumStars": .int(10000), "commissionPermille": .int(850)]))
            return {}
        }
        libraries.implement("suggestPost.usd") { args in .string("usd\(args[0].asDouble ?? -1)") }
        libraries.implementAction("suggestPost.save") { args, _ in calls.append("save \(args[0].isTruthy) \(args[1].asInt ?? -1)") }
        libraries.implementAction("ui.done") { _, _ in calls.append("done") }
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.title, "ChannelMessages.Title")
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        func ids() -> [String: Element] {
            var out: [String: Element] = [:]
            func visit(_ e: Element) { if !e.style.id.isEmpty { out[e.style.id] = e }; e.children.forEach(visit) }
            visit(runtime.root)
            return out
        }
        func slider() -> Element? {
            var result: Element?
            runtime.root.forEachDescendant { if $0.kind == .slider { result = $0 } }
            return result
        }
        XCTAssertNil(slider())
        let toggle = try XCTUnwrap(ids()["toggle"])
        runtime.perform(action: try XCTUnwrap(toggle.style.onTap), on: toggle)
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "data").flatMap { if case let .record(r) = $0 { return r["enabled"]?.isTruthy } else { return nil } }, true)
        XCTAssertEqual(try XCTUnwrap(slider()).style.value, 0.05, accuracy: 0.00001)
        XCTAssertTrue(runtime.handle("update", ["price", .double(0.25)]))
        _ = runtime.flush()
        XCTAssertTrue(runtime.handle("done"))
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(calls, ["save true 2500", "done"])
    }
}
