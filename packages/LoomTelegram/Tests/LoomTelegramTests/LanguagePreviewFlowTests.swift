import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class LanguagePreviewFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/settings.languagepreview.loom"), encoding: .utf8)
    }

    func testApplyFinishesThenAppliesAndTheLinkOpensThePlatform() throws {
        let source = try source()
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        libraries.implementAction("language.apply") { args, _ in calls.append("language.apply:" + args[0].text) }
        libraries.implementAction("language.openPlatform") { args, _ in calls.append("language.openPlatform:" + args[0].text) }
        libraries.implementAction("ui.done") { _, _ in calls.append("ui.done") }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user), "language.apply needs app trust")
        XCTAssertEqual(doc.meta["presentation"]?.asString, "modal")
        XCTAssertEqual(doc.meta["button"]?.asString, "ApplyLanguage.ApplyLanguageAction")
        XCTAssertEqual(doc.meta["analytics"]?.asString, "settings.language.preview")
        XCTAssertEqual(doc.meta["closeButton"]?.isTruthy, true)
        XCTAssertEqual(doc.meta["headerContentInset"], .int(56))

        let runtime = LoomRuntime(document: doc, initialState: ["code": .string("de"), "name": .string("Deutsch"), "official": .bool(true)], libraries: libraries, trust: .app)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls, ["ui.done", "language.apply:de"])

        calls = []
        var linked: Element?
        func visit(_ e: Element) { if linked == nil { if e.style.onLink != nil { linked = e } else { e.children.forEach(visit) } } }
        visit(runtime.root)
        let text = try XCTUnwrap(linked)
        runtime.perform(action: try XCTUnwrap(text.style.onLink), on: text, arguments: [.string("")])
        XCTAssertEqual(calls, ["language.openPlatform:de"])
    }
}
