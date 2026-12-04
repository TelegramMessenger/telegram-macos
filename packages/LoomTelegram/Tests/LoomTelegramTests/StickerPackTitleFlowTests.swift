import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class StickerPackTitleFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("EntertainmentUI/Sources/EntertainmentUI/Loom/stickers.packtitle.loom"), encoding: .utf8)
    }

    func testEmptyNameShakesAndNameIsTrimmed() throws {
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        for name in ["titleBlocked", "titleAccepted", "titleCancelled"] {
            libraries.implementAction("stickerPack." + name) { _, _ in calls.append(name) }
        }
        libraries.implementAction("ui.shake") { args, _ in calls.append("shake " + args[0].text) }
        libraries.implementAction("ui.done") { args, _ in calls.append("done " + (args.first.map { $0 == .null ? "nil" : $0.text } ?? "nil")) }
        XCTAssertThrowsError(try LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .user))
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: doc, initialState: ["name": .string("  "), "renaming": .bool(true)], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        var texts: [String] = []
        func visit(_ e: Element) { if e.kind == .text { texts.append(e.style.text) }; e.children.forEach(visit) }
        visit(runtime.root)
        XCTAssertTrue(texts.contains("StickerPack.PreviewModalController.EditNameText"))
        XCTAssertTrue(runtime.handle("primary"))
        runtime.set("name", .string(" Cats "))
        XCTAssertTrue(runtime.handle("submit", [.string("title")]))
        XCTAssertTrue(runtime.handle("close"))
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(calls, ["titleBlocked", "shake title", "titleAccepted", "done Cats", "titleCancelled", "done nil"])
    }
}
