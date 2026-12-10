import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class StarUsePromoFlowTests: XCTestCase {
    private func source() throws -> String {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        return try String(contentsOf: packages.appendingPathComponent("StarsUI/Sources/StarsUI/Loom/stars.promo.loom"), encoding: .utf8)
    }

    private func originInScreen(_ element: Element) -> CGPoint {
        var point = element.frame.origin
        var parent = element.layoutParent
        while let ancestor = parent {
            point.x += ancestor.frame.minX
            point.y += ancestor.frame.minY
            parent = ancestor.layoutParent
        }
        return point
    }

    func testExamplesLinkOpensTheAppCatalogAndPrimaryCloses() throws {
        let source = try source()
        let libraries = LoomTelegramLibraries.registry()
        let markdown = "Use Stars in mini apps. [See Examples >](examples)"
        let spans: Value = .list([
            .string("Use Stars in mini apps. "),
            .record(["text": .string("See Examples >"), "weight": .string("regular"), "link": .string("examples")]),
        ])
        var calls: [String] = []
        var results: [[Value]] = []
        libraries.implement("stars.promoAppParts") { arguments in
            XCTAssertEqual(arguments, [.string(markdown)])
            return .list([
                .record(["text": .string("Use Stars in mini apps. ")]),
                .record(["text": .string("See Examples >"), "target": .string("examples")]),
            ])
        }
        libraries.implementAction("stars.openAppExamples") { arguments, _ in
            XCTAssertTrue(arguments.isEmpty)
            calls.append("examples")
        }
        libraries.implementAction("ui.done") { arguments, _ in
            calls.append("done")
            results.append(arguments)
        }

        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user))
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["button"], .string("Fragment.AdsInfo.OK"))
        XCTAssertNil(document.meta["closeButton"])
        XCTAssertEqual(document.meta["width"], .int(370))
        XCTAssertEqual(document.meta["analytics"], .string("stars.about"))

        let environment = DefaultEnvironment(strings: ["Stars.Promo.Option2.Info": markdown])
        let runtime = LoomRuntime(document: document, environment: environment, libraries: libraries, trust: .app)
        _ = runtime.flush()
        var rows: [Element] = []
        var examples: Element?
        runtime.root.forEachDescendant { element in
            if element.style.id == "examples" {
                examples = element
            } else if !element.style.id.isEmpty {
                rows.append(element)
            }
        }
        XCTAssertEqual(rows.map { $0.style.id }, ["gifts", "miniApps", "paidContent", "reactions"])
        XCTAssertTrue(rows.allSatisfy { $0.style.onTap == nil })
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 370, height: 640))
        for row in rows {
            var icon: Element?
            var title: Element?
            row.forEachDescendant { element in
                if element.kind == .image { icon = element }
                if element.kind == .text, title == nil { title = element }
            }
            let top = originInScreen(row).y
            XCTAssertEqual(originInScreen(try XCTUnwrap(icon)), CGPoint(x: 20, y: top))
            XCTAssertEqual(originInScreen(try XCTUnwrap(title)), CGPoint(x: 60, y: top))
        }
        let link = try XCTUnwrap(examples)
        XCTAssertEqual(link.style.spans, spans)
        let target = try XCTUnwrap(LoomSpans.parse(link.style.spans).links.first?.target)
        XCTAssertTrue(calls.isEmpty)

        runtime.perform(action: try XCTUnwrap(link.style.onLink), on: link, arguments: [.string(target)])
        XCTAssertEqual(calls, ["examples"])
        XCTAssertTrue(results.isEmpty)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls, ["examples", "done"])
        XCTAssertEqual(results, [[]])
        XCTAssertTrue(document.state.isEmpty)
    }
}
