import XCTest
@testable import LoomCore
import LoomCompiler
import LoomTelegram

final class CrashRecoveryFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "a changed status (another symbol or title) cross-fades over 0.2 s: the keyed card is replaced by the new one inside the glass card (CrashRecoveryView.update), a status with the same key updates in place and the first status appears at once",
        "the footer keeps the height of one 12 pt line of the website title whether or not it shows the website and reset buttons, so the window height does not jump: the document measures it with an invisible copy of the title",
    ]

    private func makeRuntime() throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("CrashRecoveryUI/Sources/CrashRecoveryUI/Loom/recovery.window.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: doc, environment: DefaultEnvironment(strings: [:]), initialState: [
            "websiteTitle": .string("Download from website"),
            "resetTitle": .string("Reset"),
        ], libraries: libraries, trust: .app)
        _ = runtime.flush()
        return runtime
    }

    private func card(_ key: String, title: String, progress: Value = .null) -> Value {
        .record(["key": .string(key), "symbol": .string(""), "spinning": .bool(true), "title": .string(title), "detail": .string("Detail"), "progress": progress])
    }

    private func find(_ runtime: LoomRuntime, _ id: String) -> Element? {
        var found: Element?
        func visit(_ e: Element) { if found == nil { if e.style.id == id { found = e } else { e.children.forEach(visit) } } }
        visit(runtime.root)
        return found
    }

    private func texts(_ element: Element) -> [String] {
        var out: [String] = []
        func visit(_ e: Element) { if !e.style.text.isEmpty { out.append(e.style.text) }; e.children.forEach(visit) }
        visit(element)
        return out
    }

    func testAChangedStatusReplacesTheKeyedCard() throws {
        let runtime = try makeRuntime()
        runtime.set("card", card("a|One", title: "One"))
        _ = runtime.flush()
        let holder = try XCTUnwrap(find(runtime, "card"))
        XCTAssertEqual(texts(holder), ["One", "Detail"])
        runtime.set("card", card("b|Two", title: "Two"))
        _ = runtime.flush()
        XCTAssertEqual(texts(try XCTUnwrap(find(runtime, "card"))), ["Two", "Detail"])
        runtime.set("card", card("b|Two", title: "Two"))
        _ = runtime.flush()
        XCTAssertEqual(texts(try XCTUnwrap(find(runtime, "card"))), ["Two", "Detail"])
    }

    func testTheStatusCardFadesThroughATransitionAndHasNoAnimationOfItsOwn() throws {
        let runtime = try makeRuntime()
        runtime.set("card", card("a|One", title: "One"))
        _ = runtime.flush()
        let holder = try XCTUnwrap(find(runtime, "card"))
        var cards: [Element] = []
        func collect(_ e: Element) {
            if e.kind == .zstack && !texts(e).isEmpty { cards.append(e) } else { e.children.forEach(collect) }
        }
        holder.children.forEach(collect)
        XCTAssertEqual(cards.count, 1)
        XCTAssertEqual(cards.first?.style.animation, 0)
        XCTAssertEqual(cards.first?.style.transition, "fade")
    }

    func testTheFooterIsMeasuredByAnInvisibleCopyOfTheWebsiteTitle() throws {
        let runtime = try makeRuntime()
        let measure = try XCTUnwrap(find(runtime, "footerMeasure"))
        XCTAssertEqual(measure.style.text, "Download from website")
        XCTAssertEqual(measure.style.opacity, 0)
        XCTAssertEqual(measure.style.accessibilityRole, "none")
        XCTAssertNil(find(runtime, "website"))
        XCTAssertNil(find(runtime, "reset"))
        runtime.set("showsWebsite", .bool(true))
        runtime.set("showsReset", .bool(true))
        _ = runtime.flush()
        XCTAssertNotNil(find(runtime, "website"))
        XCTAssertNotNil(find(runtime, "reset"))
        XCTAssertNotNil(find(runtime, "footerMeasure"))
    }
}
