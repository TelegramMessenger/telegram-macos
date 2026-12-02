import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class StarGiftLearnAboutFlowTests: XCTestCase {
    func testHeroFeaturesAndAllDismissalPaths() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("StarsUI/Sources/StarsUI/Loom/stars.giftsabout.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        var results: [Value] = []
        libraries.implementAction("ui.done") { args, _ in results.append(args.first ?? .null) }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["analytics"], .string("gifts.about"))
        XCTAssertEqual(document.meta["button"], .string("Monetization.Intro.Understood"))
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        XCTAssertNil(document.meta["closeButton"])
        XCTAssertNil(document.meta["title"])

        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        _ = runtime.flush()
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 340, height: 700))
        let hero = try XCTUnwrap(element(id: "promo", in: runtime.root))
        XCTAssertEqual(hero.style.image, "giftPromo:hero")
        XCTAssertEqual(hero.frame.size, CGSize(width: 340, height: 350))
        let dismiss = try XCTUnwrap(element(id: "dismiss", in: runtime.root))

        for id in ["unique", "transferable", "tradable"] {
            let row = try XCTUnwrap(element(id: id, in: runtime.root))
            XCTAssertNil(row.style.onTap)
        }
        let tradable = try XCTUnwrap(element(id: "tradable", in: runtime.root))
        XCTAssertTrue(tradable.children.flatMap(\.children).contains { $0.style.text == "Gift.Upgrade.Tradable.Description" })

        runtime.perform(action: try XCTUnwrap(dismiss.style.onTap), on: dismiss)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(results, [.null, .null])
    }

    private func element(id: String, in root: Element) -> Element? {
        if root.style.id == id { return root }
        for child in root.children {
            if let element = element(id: id, in: child) { return element }
        }
        return nil
    }
}
