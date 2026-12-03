import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class WalletStickerChromeFlowTests: XCTestCase {
    private func runtime(_ id: String) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("WalletUI/Sources/WalletUI/Loom/\(id).loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let rt = LoomRuntime(document: doc, initialState: [:], libraries: libraries, trust: .app)
        rt.activateSources()
        _ = rt.flush()
        return rt
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        _ = runtime.flush()
        var found: Element?
        func visit(_ e: Element) {
            if e.style.id == id { found = e }
            e.children.forEach(visit)
        }
        visit(runtime.root)
        return found
    }

    private func chip(shown: Bool, hot: Bool) -> Value {
        .record([
            "shown": .bool(shown), "hot": .bool(hot), "full": .double(120), "textW": .double(54), "textH": .double(18), "textY": .double(15),
            "label": .string("Remove"), "iconIdle": .string("idle"), "iconHot": .string("hot"),
        ])
    }

    func testTrashIsHiddenUntilShownAndKeepsTheFullWidthBox() throws {
        let rt = try runtime("wallet.sticker-trash")
        XCTAssertEqual(element(rt, "trash")?.style.opacity, 0)
        rt.set("chip", chip(shown: true, hot: false))
        XCTAssertEqual(element(rt, "trash")?.style.opacity, 1)
        XCTAssertEqual(element(rt, "trash")?.style.width, 120)
        XCTAssertEqual(element(rt, "trash")?.style.height, 48)
        XCTAssertEqual(element(rt, "trash")?.style.accessibilityRole, "none")
    }

    func testTrashSpeaksItsLabelOnlyWhileHot() throws {
        let rt = try runtime("wallet.sticker-trash")
        rt.set("chip", chip(shown: true, hot: true))
        XCTAssertEqual(element(rt, "trash")?.style.accessibilityRole, "text")
        XCTAssertEqual(element(rt, "trash")?.style.accessibilityLabel, "Remove")
        rt.set("chip", chip(shown: true, hot: false))
        XCTAssertEqual(element(rt, "trash")?.style.accessibilityRole, "none")
    }

    func testTipArrowFollowsTheTargetAndStaysInsideTheBubble() throws {
        let rt = try runtime("wallet.sticker-tip")
        func tip(arrowX: Double) -> Value {
            .record(["w": .double(200), "h": .double(60), "textW": .double(176), "textH": .double(36), "arrowX": .double(arrowX), "label": .string("Drag it")])
        }
        rt.set("tip", tip(arrowX: 100))
        XCTAssertEqual(element(rt, "tipArrow")?.style.margin?.leading, 94)
        XCTAssertEqual(element(rt, "tipArrow")?.style.margin?.top, 54)
        rt.set("tip", tip(arrowX: 2))
        XCTAssertEqual(element(rt, "tipArrow")?.style.margin?.leading, 10)
        rt.set("tip", tip(arrowX: 500))
        XCTAssertEqual(element(rt, "tipArrow")?.style.margin?.leading, 178)
        XCTAssertEqual(element(rt, "tipBody")?.style.height, 54)
        XCTAssertEqual(element(rt, "tip")?.style.accessibilityLabel, "Drag it")
    }
}
