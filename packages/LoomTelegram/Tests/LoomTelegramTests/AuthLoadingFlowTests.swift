import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class AuthLoadingFlowTests: XCTestCase {
    func testEmbeddedSpinnerStaysCenteredAndPassive() throws {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        let url = packages.appendingPathComponent("AuthUI/Sources/AuthUI/Loom/auth.loading.loom")
        let source = try String(contentsOf: url, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        var results: [Value] = []
        libraries.implementAction("ui.done") { args, _ in results.append(args.first ?? .null) }
        let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        let document = try Document(data: compiled.encoded())
        XCTAssertNil(document.meta["presentation"])
        XCTAssertNil(document.meta["analytics"])
        XCTAssertEqual(document.meta["background"], .string("clear"))
        XCTAssertEqual(document.meta["acceptsFocus"], .bool(false))

        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        let container = try XCTUnwrap(runtime.root)
        XCTAssertEqual(container.kind, .zstack)
        XCTAssertEqual(container.layoutChildren.count, 1)
        let spinner = try XCTUnwrap(container.layoutChildren.first)
        XCTAssertEqual(spinner.kind, .spinner)
        XCTAssertEqual(spinner.style.foreground, .token("text"))
        XCTAssertNil(spinner.style.onTap)

        let layout = LayoutEngine(measurer: FixedMeasurer())
        layout.layout(runtime.root, in: CGSize(width: 380, height: 300))
        XCTAssertEqual(spinner.frame, CGRect(x: 170, y: 130, width: 40, height: 40))
        layout.layout(runtime.root, in: CGSize(width: 381, height: 551))
        XCTAssertEqual(spinner.frame, CGRect(x: 171, y: 256, width: 40, height: 40))

        for event in ["appear", "reappear", "primary", "submit", "close", "key"] {
            XCTAssertFalse(runtime.handle(event), event)
        }
        _ = runtime.flush()
        XCTAssertTrue(document.state.isEmpty)
        XCTAssertTrue(document.sources.isEmpty)
        XCTAssertTrue(document.actions.isEmpty)
        XCTAssertEqual(results, [])
    }
}
